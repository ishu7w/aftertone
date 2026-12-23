import AppKit
import Metal
import QuartzCore
import SwiftUI

// Soft light in the colors of the album cover, drifting slowly over the dark.
struct CoverGlow: NSViewRepresentable {
    let artwork: NSImage?
    let playing: Bool
    var lowPower = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> CoverGlowView { CoverGlowView() }

    func updateNSView(_ view: CoverGlowView, context: Context) {
        // The light drifts so slowly that more frames would look the same.
        view.frameRate = lowPower ? 12 : 20
        view.show(artwork)
        view.flow(playing && !reduceMotion)
    }
}

// Everything the view needs from the graphics chip, prepared once.
private final class GlowPainter: @unchecked Sendable {
    // Preparing takes about half a second, so it happens away from the interface.
    static let shared = Task.detached(priority: .userInitiated) { GlowPainter() }
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    private let covers = NSMapTable<NSImage, AnyObject>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: glowShader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "corner")
        descriptor.fragmentFunction = library.makeFunction(name: "glow")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    @MainActor
    func known(_ image: NSImage) -> MTLTexture? { covers.object(forKey: image) as? MTLTexture }

    // Only a tiny, blurred copy of the cover is needed. The light has no sharp edges.
    @MainActor
    func texture(_ image: NSImage) async -> MTLTexture? {
        let side = 32
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let bytes = await Task.detached(priority: .userInitiated, operation: { Self.soft(source, side: side) }).value else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: bytes, bytesPerRow: side * 4)
        covers.setObject(texture, forKey: image)
        return texture
    }

    static func soft(_ source: CGImage, side: Int) -> [UInt8]? {
        // Halving in steps keeps small bright details, which one big step would skip.
        var picture = source
        for size in [256, 128, 64, side] {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            // Covers that are not square keep their shape and lose their longer sides.
            let scale = CGFloat(size) / CGFloat(min(picture.width, picture.height))
            let fit = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
            context.setFillColor(.black)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            context.draw(picture, in: CGRect(x: (CGFloat(size) - fit.width) / 2, y: (CGFloat(size) - fit.height) / 2, width: fit.width, height: fit.height))
            guard let next = context.makeImage() else { return nil }
            picture = next
            if size == side, let data = context.data {
                let last = [UInt8](UnsafeRawBufferPointer(start: data, count: side * side * 4))
                return lifted(blur(blur(blur(last, side), side), side))
            }
        }
        return nil
    }

    // Very dark covers still give a little light in their own colors.
    private static func lifted(_ pixels: [UInt8]) -> [UInt8] {
        let peaks = stride(from: 0, to: pixels.count, by: 4).map { max(pixels[$0], pixels[$0 + 1], pixels[$0 + 2]) }.sorted()
        let bright = Double(peaks[peaks.count * 9 / 10])
        guard bright > 0, bright < 165 else { return pixels }
        let gain = min(5, 165 / bright)
        return pixels.enumerated().map { $0.offset % 4 == 3 ? $0.element : UInt8(min(255, Double($0.element) * gain)) }
    }

    // Averages each pixel with its neighbors. Three rounds look like a true blur.
    private static func blur(_ pixels: [UInt8], _ side: Int) -> [UInt8] {
        var result = pixels
        for y in 0..<side {
            for x in 0..<side {
                for part in 0..<3 {
                    var sum = 0
                    for down in -1...1 {
                        let row = min(side - 1, max(0, y + down)) * side
                        for across in -1...1 { sum += Int(pixels[(row + min(side - 1, max(0, x + across))) * 4 + part]) }
                    }
                    result[(y * side + x) * 4 + part] = UInt8(sum / 9)
                }
            }
        }
        return result
    }
}

final class CoverGlowView: NSView {
    // True when this Mac can draw the light, or has no graphics chip to try it on.
    static func works() async -> Bool { await GlowPainter.shared.value != nil || MTLCreateSystemDefaultDevice() == nil }

    private struct Scene {
        var size: SIMD2<Float>
        var time: Float
        var mix: Float
    }

    var frameRate: Float = 20 { didSet { if frameRate != oldValue { ticker?.pace(frameRate) } } }
    private var painter: GlowPainter?
    private var ready = false
    private var wanted: NSImage?
    private let surface = CAMetalLayer()
    private var artwork: NSImage?
    private var cover: MTLTexture?
    private var last: MTLTexture?
    private var flowing = false
    private var ticker: DisplayTicker?
    private var coverObserver: NSObjectProtocol?
    // Each view starts at the same good-looking moment.
    private var time = 40.0
    private var speed = 0.0
    private var change = 1.0
    private var before = 0.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        surface.pixelFormat = .bgra8Unorm
        surface.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        surface.isOpaque = true
        surface.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        layer?.addSublayer(surface)
        setAccessibilityElement(false)
        Task { [weak self] in
            let painter = await GlowPainter.shared.value
            guard let self else { return }
            self.painter = painter
            surface.device = painter?.device
            ready = true
            show(wanted)
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit { if let coverObserver { NotificationCenter.default.removeObserver(coverObserver) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ image: NSImage?) {
        // Keep the last cover while the next one loads.
        guard let image else { return }
        // Also when the first cover is back before the second one was ready.
        wanted = image
        guard ready, image !== artwork else { return }
        if painter == nil { return use(nil, for: image) }
        if let known = painter?.known(image) { return use(known, for: image) }
        Task { [weak self] in
            let next = await self?.painter?.texture(image)
            // Another cover may be wanted by now.
            guard let self, wanted === image, artwork !== image else { return }
            use(next, for: image)
        }
    }

    private func use(_ next: MTLTexture?, for image: NSImage) {
        guard let next else {
            // Without a graphics chip to draw the light, the cover itself is still there.
            surface.isHidden = true
            layer?.contentsGravity = .resizeAspectFill
            layer?.masksToBounds = true
            layer?.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            layer?.opacity = 0.5
            return
        }
        artwork = image
        last = cover ?? next
        change = cover == nil ? 1 : 0
        cover = next
        settle()
        draw()
    }

    func flow(_ flowing: Bool) {
        guard self.flowing != flowing else { return }
        self.flowing = flowing
        settle()
    }

    override func layout() {
        super.layout()
        surface.frame = bounds
        // Light this soft needs few pixels, which keeps the work small.
        let scale = min(1, 640 / max(1, max(bounds.width, bounds.height)))
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        guard surface.drawableSize != size else { return }
        surface.drawableSize = size
        draw()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let coverObserver { NotificationCenter.default.removeObserver(coverObserver) }
        coverObserver = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.settle()
                    // The song may have changed while other windows were in front.
                    self?.draw()
                }
            }
        }
        ticker?.stop()
        ticker = nil
        settle()
        draw()
    }

    // Runs only while something moves and somebody can see it.
    private func settle() {
        let visible = window?.occlusionState.contains(.visible) == true
        if visible, cover != nil, flowing || speed > 0.01 || change < 1 {
            guard ticker == nil else { return }
            before = 0
            let ticker = DisplayTicker(view: self) { [weak self] now in self?.tick(now) }
            ticker.pace(frameRate)
            self.ticker = ticker
        } else {
            ticker?.stop()
            ticker = nil
        }
    }

    private func tick(_ now: Double) {
        let step = before == 0 ? 0 : min(0.1, now - before)
        before = now
        // The light slows down and comes to rest instead of stopping dead.
        speed += ((flowing ? 1 : 0) - speed) * min(1, step * 2.4)
        time += step * speed
        change = min(1, change + step / 1.1)
        if change == 1 { last = cover }
        draw()
        if !flowing, speed <= 0.01, change == 1 { settle() }
    }

    private func draw() {
        guard let painter, let cover, window != nil, surface.drawableSize.width > 1, let drawable = surface.nextDrawable(),
              let commands = painter.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size = SIMD2(Float(surface.drawableSize.width), Float(surface.drawableSize.height))
        var scene = Scene(size: size, time: Float(time), mix: Float(change))
        encoder.setRenderPipelineState(painter.pipeline)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentTexture(cover, index: 0)
        encoder.setFragmentTexture(last ?? cover, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}

// Written as text because Command Line Tools cannot compile Metal files. The system compiles it once and keeps it.
private let glowShader = """
#include <metal_stdlib>
using namespace metal;

struct Scene { float2 size; float time; float mix; };

vertex float4 corner(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0.0, 1.0);
}

// Reads the tiny cover without showing its pixels.
static float3 look(texture2d<float> cover, texture2d<float> before, float change, float2 uv) {
    constexpr sampler soft(filter::linear, address::mirrored_repeat);
    float2 at = uv * 32.0 + 0.5, whole = floor(at), part = at - whole;
    uv = (whole + part * part * part * (part * (part * 6.0 - 15.0) + 10.0) - 0.5) / 32.0;
    float3 now = cover.sample(soft, uv).rgb;
    return change < 1.0 ? mix(before.sample(soft, uv).rgb, now, smoothstep(0.0, 1.0, change)) : now;
}

static float2 turn(float2 p, float angle) {
    float s = sin(angle), c = cos(angle);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

fragment float4 glow(float4 at [[position]], constant Scene &scene [[buffer(0)]],
                     texture2d<float> cover [[texture(0)]], texture2d<float> before [[texture(1)]]) {
    float t = scene.time;
    float2 middle = scene.size * 0.5;
    float unit = min(middle.x, middle.y);
    float2 p = (at.xy - middle) / unit;
    float2 room = middle / unit;

    // Slow bends turn round spots into long, uneven clouds.
    float2 q = p;
    q += 0.30 * float2(sin(q.y * 1.35 + t * 0.061), cos(q.x * 1.10 - t * 0.053));
    q += 0.17 * float2(sin(q.y * 2.60 - t * 0.083 + 1.7), cos(q.x * 2.30 + t * 0.071 + 0.6));

    // A dim copy of the whole cover lies under everything.
    float3 color = look(cover, before, scene.mix, 0.5 + 0.30 * turn(q / room.x, t * 0.021)) * 0.15;

    // Each light shows one part of the cover. Its path, size and turn never line up with the others.
    const float4 path[6] = { float4(0.78, 0.55, 0.067, 0.2), float4(0.72, 0.66, -0.053, 2.4), float4(0.60, 0.80, 0.081, 4.1),
                             float4(0.85, 0.42, -0.073, 5.5), float4(0.40, 0.72, 0.059, 1.3), float4(0.55, 0.35, -0.091, 3.4) };
    const float4 form[6] = { float4(0.80, 0.52, 0.30, 0.30), float4(0.95, 0.58, 0.70, 0.66), float4(0.66, 0.46, 0.72, 0.28),
                             float4(0.72, 0.90, 0.28, 0.72), float4(0.58, 0.70, 0.50, 0.50), float4(0.50, 0.42, 0.50, 0.80) };
    for (int i = 0; i < 6; i++) {
        float angle = path[i].w + t * path[i].z;
        float2 spot = room * path[i].xy * float2(cos(angle), sin(angle * 1.31 + path[i].w));
        float2 away = turn(q - spot, path[i].w + t * path[i].z * 0.6);
        float2 shape = away / form[i].xy;
        float light = exp(-dot(shape, shape) * 1.15) * (0.80 + 0.20 * sin(t * 0.17 + path[i].w * 3.0));
        float3 seen = look(cover, before, scene.mix, form[i].zw + away * 0.10 + 0.05 * float2(sin(t * 0.047 + float(i)), cos(t * 0.039 + float(i))));
        // Bright and colorful parts of the cover shine most. Dark parts stay dark.
        float most = max(seen.r, max(seen.g, seen.b)), least = min(seen.r, min(seen.g, seen.b));
        float power = 0.38 + 0.42 * most + 0.55 * (most - least);
        color = 1.0 - (1.0 - color) * (1.0 - saturate(seen * light * power));
    }

    // Dimmed yellow turns muddy, so colors gain depth as they lose light.
    float most = max(0.001, max(color.r, max(color.g, color.b)));
    color = pow(color / most, 1.55) * most;
    // Pure red and blue look brighter than they measure, so the strongest channel counts too.
    float seen = max(dot(color, float3(0.2126, 0.7152, 0.0722)), 0.48 * most);
    // Bright covers keep dark places between the lights, and stay dark enough for white words.
    float held = 0.29 * smoothstep(0.0, 0.88, most);
    color *= held / max(0.001, seen);
    color *= 1.0 - 0.34 * smoothstep(0.75, 1.9, length(p / float2(room.x / 1.35, 1.0)));

    // Fine noise hides the steps between dark shades.
    float grain = fract(52.9829189 * fract(dot(at.xy, float2(0.06711056, 0.00583715)))) - 0.5;
    return float4(saturate(color + grain / 200.0), 1.0);
}
"""
