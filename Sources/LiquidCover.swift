import AppKit
import Metal
import QuartzCore
import SwiftUI

// The album cover behind slowly moving liquid glass.
struct LiquidCover: NSViewRepresentable {
    let artwork: NSImage?
    let playing: Bool
    var lowPower = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> LiquidView { LiquidView() }

    func updateNSView(_ view: LiquidView, context: Context) {
        view.frameRate = lowPower ? 15 : 30
        view.show(artwork)
        view.flow(playing && !reduceMotion)
    }
}

// Everything the view needs from the graphics chip, prepared once.
private final class LiquidGlass: @unchecked Sendable {
    // Preparing takes about half a second, so it happens away from the interface.
    static let shared = Task.detached(priority: .userInitiated) { LiquidGlass() }
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    private let covers = NSMapTable<NSImage, AnyObject>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: liquidShader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "corner")
        descriptor.fragmentFunction = library.makeFunction(name: "liquid")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    // Smaller copies of the cover are stored with it. They become the frosted parts of the glass.
    @MainActor
    func texture(_ image: NSImage) -> MTLTexture? {
        if let known = covers.object(forKey: image) as? MTLTexture { return known }
        let side = 1024
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            // Covers that are not square keep their shape and lose their longer sides.
            let scale = CGFloat(side) / CGFloat(min(source.width, source.height))
            let size = CGSize(width: CGFloat(source.width) * scale, height: CGFloat(source.height) * scale)
            context.draw(source, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        guard drawn, let texture = device.makeTexture(descriptor: descriptor), let commands = queue.makeCommandBuffer(),
              let copy = commands.makeBlitCommandEncoder() else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: bytes, bytesPerRow: side * 4)
        copy.generateMipmaps(for: texture)
        copy.endEncoding()
        commands.commit()
        covers.setObject(texture, forKey: image)
        return texture
    }
}

final class LiquidView: NSView {
    // True when this Mac can draw the glass, or has no graphics chip to try it on.
    static func works() async -> Bool { await LiquidGlass.shared.value != nil || MTLCreateSystemDefaultDevice() == nil }

    private struct Scene {
        var size: SIMD2<Float>
        var time: Float
        var mix: Float
        var drops: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    }

    var frameRate: Float = 30 { didSet { if frameRate != oldValue { ticker?.pace(frameRate) } } }
    private var glass: LiquidGlass?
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
            let glass = await LiquidGlass.shared.value
            guard let self else { return }
            self.glass = glass
            surface.device = glass?.device
            ready = true
            show(wanted)
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit { if let coverObserver { NotificationCenter.default.removeObserver(coverObserver) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ image: NSImage?) {
        // Keep the last cover while the next one loads.
        guard let image, image !== artwork else { return }
        wanted = image
        guard ready else { return }
        guard let next = glass?.texture(image) else {
            // Without a graphics chip to draw the glass, the cover itself is still there.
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
        // Glass is soft, so one sample per point is enough and keeps the work small.
        let scale = min(1, 1600 / max(1, max(bounds.width, bounds.height)))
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
        // The liquid slows down and comes to rest instead of stopping dead.
        speed += ((flowing ? 1 : 0) - speed) * min(1, step * 2.4)
        time += step * speed
        change = min(1, change + step / 1.1)
        if change == 1 { last = cover }
        draw()
        if !flowing, speed <= 0.01, change == 1 { settle() }
    }

    private func draw() {
        guard let glass, let cover, window != nil, surface.drawableSize.width > 1, let drawable = surface.nextDrawable(),
              let commands = glass.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size = SIMD2(Float(surface.drawableSize.width), Float(surface.drawableSize.height))
        var scene = Scene(size: size, time: Float(time), mix: Float(change), drops: liquidDrops(size, time))
        encoder.setRenderPipelineState(glass.pipeline)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentTexture(cover, index: 0)
        encoder.setFragmentTexture(last ?? cover, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}

// Where each drop is, and how large. Drops circle the words instead of crossing them.
// Their speeds differ, so they meet, merge and part again.
func liquidDrops(_ size: SIMD2<Float>, _ time: Double) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
    let room = size / min(size.x, size.y)
    func drop(_ radius: Double, _ lap: Double, _ start: Double, _ wander: Double) -> SIMD4<Float> {
        let angle = time * 2 * .pi / lap + start
        let reach = 0.80 + 0.07 * sin(time * 2 * .pi / wander + start * 3)
        return SIMD4(room.x * Float(cos(angle) * reach), room.y * Float(sin(angle) * reach),
                     Float(radius * (1 + 0.06 * sin(time * 0.33 + start))), 0)
    }
    return (drop(0.33, 190, 2.3, 41), drop(0.25, -260, 5.6, 53), drop(0.19, 140, 4.0, 37), drop(0.14, 230, 0.9, 47), drop(0.09, -170, 3.1, 31))
}

// Written as text because Command Line Tools cannot compile Metal files. The system compiles it once and keeps it.
private let liquidShader = """
#include <metal_stdlib>
using namespace metal;

struct Scene { float2 size; float time; float mix; float4 drops[5]; };

vertex float4 corner(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0.0, 1.0);
}

// Slow swells across the whole surface: height, then the slope in both directions.
static float3 swell(float2 p, float t) {
    float3 sum = 0.0;
    const float3 waves[5] = { float3(2.1, 1.3, 0.30), float3(-1.4, 2.6, 0.24), float3(3.3, -1.9, 0.15), float3(1.1, 4.3, 0.10), float3(-4.6, -2.7, 0.07) };
    const float speeds[5] = { 0.23, 0.19, 0.31, 0.27, 0.37 };
    // Each wave rides on the one before it, which makes the pattern look liquid instead of regular.
    float2 q = p;
    for (int i = 0; i < 5; i++) {
        float angle = dot(q, waves[i].xy) + t * speeds[i] + float(i) * 1.9;
        float push = cos(angle) * waves[i].z;
        sum.x += sin(angle) * waves[i].z;
        sum.yz += push * waves[i].xy;
        q += push * normalize(waves[i].xy) * 0.42;
    }
    return sum;
}

// Distance to the edge of the glass and its direction. Drops that come close flow into each other.
static float3 drops(float2 p, constant float4 *list) {
    float3 all = float3(10.0, 0.0, 0.0);
    for (int i = 0; i < 5; i++) {
        float2 away = p - list[i].xy;
        float reach = max(0.0001, length(away));
        float3 one = float3(reach - list[i].z, away / reach);
        const float k = 0.34;
        float h = saturate(0.5 + 0.5 * (all.x - one.x) / k);
        all = float3(mix(all.x, one.x, h) - k * h * (1.0 - h), mix(all.yz, one.yz, h));
    }
    return all;
}

static float3 look(texture2d<float> cover, texture2d<float> before, float change, float2 uv, float soft) {
    constexpr sampler smooth_(filter::linear, mip_filter::linear, address::mirrored_repeat);
    float3 now = cover.sample(smooth_, uv, level(soft)).rgb;
    return change < 1.0 ? mix(before.sample(smooth_, uv, level(soft)).rgb, now, smoothstep(0.0, 1.0, change)) : now;
}

fragment float4 liquid(float4 at [[position]], constant Scene &scene [[buffer(0)]],
                       texture2d<float> cover [[texture(0)]], texture2d<float> before [[texture(1)]]) {
    float t = scene.time;
    float2 middle = scene.size * 0.5;
    float unit = min(middle.x, middle.y);
    float2 p = (at.xy - middle) / unit;
    float2 room = middle / unit;
    // The cover fills the screen and drifts a little.
    float fill = max(room.x, room.y) * 1.08;
    float2 drift = 0.035 * float2(sin(t * 0.09), cos(t * 0.07));

    float3 wave = swell(p, t);
    float3 glass = drops(p + wave.yz * 0.030, scene.drops);
    float d = glass.x;
    float2 edge = glass.yz / max(0.05, length(glass.yz));
    float pixel = 1.2 / unit;
    float inside = smoothstep(pixel, -pixel, d);

    // Flat in the middle and round at the rim, like a real drop. Light bends most where it is round.
    float width = 0.17;
    float rim = saturate(1.0 + d / width);
    float bend = 1.0 - sqrt(max(0.0, 1.0 - rim * rim));

    float2 open = p + wave.yz * 0.105;
    float2 lens = p * 0.88 + wave.yz * 0.040 - edge * bend * 0.26;

    // Outside, the cover lies under moving liquid.
    float2 uv = (open / fill + drift) * 0.5 + 0.5;
    // The middle is frosted and darker, because that is where the words are.
    float words = 1.0 - smoothstep(0.35, 1.05, length(p / float2(room.x * 0.86, 0.80)));
    float3 color = mix(look(cover, before, scene.mix, uv, 1.0), look(cover, before, scene.mix, uv, 4.6), 0.18 + 0.52 * words);
    color *= 0.80 - 0.26 * words;
    // Folds catch the light on one side and fall into shade on the other.
    float2 sun = float2(-0.55, -0.83);
    float lit = dot(wave.yz, sun);
    color *= 1.0 + 0.26 * lit;
    // Bright threads run along the steepest folds, the way light moves on water.
    float fold = (lit - 0.62 - 0.18 * wave.x) * 6.5;
    float gleam = exp(-fold * fold);
    color += (0.045 + color * 0.55) * gleam * (1.0 - 0.6 * words);

    if (inside > 0.0) {
        // Inside a drop the cover is clear and a little larger. Colors separate at the rim.
        float split = 0.008 * bend;
        uv = (lens / fill + drift) * 0.5 + 0.5;
        float3 seen = float3(look(cover, before, scene.mix, uv - edge * split, 0.4).r,
                             look(cover, before, scene.mix, uv, 0.4).g,
                             look(cover, before, scene.mix, uv + edge * split, 0.4).b);
        float facing = dot(edge, sun);
        float line = smoothstep(-0.020, -0.003, d);
        seen = seen * (0.92 - 0.16 * bend) + 0.012;
        seen += line * (0.05 + 0.60 * pow(saturate(facing), 2.5) + 0.30 * pow(saturate(-facing), 4.0));
        seen += 0.16 * pow(rim, 3.0) * pow(saturate(facing), 2.0) + 0.09 * pow(rim, 4.0) * pow(saturate(-facing), 2.0);
        color = mix(color, seen, inside);
    }
    // A soft shadow lifts the drop off the cover.
    float shade = drops(p + wave.yz * 0.030 - float2(0.012, 0.035), scene.drops).x;
    color *= 1.0 - (1.0 - inside) * 0.38 * exp(-max(0.0, shade) * 10.0);

    // Hold bright covers down, so white words stay readable on them.
    float bright = dot(color, float3(0.2126, 0.7152, 0.0722));
    float limit = 0.36 - 0.17 * words;
    float held = bright > limit ? limit + limit * (1.0 - exp(-(bright - limit) / limit)) : bright;
    color = max(0.0, mix(float3(bright), color, 1.16));
    // Darkened yellow and cream look green to the eye. Those parts, and only those, turn amber instead.
    float cream = saturate((min(color.r, color.g) - color.b) / max(0.001, color.r) * 4.0) * smoothstep(-0.02, 0.06, color.r - color.g);
    float dark = held / max(0.001, bright) * mix(0.80 - 0.26 * words, 0.90, inside);
    color = saturate(color * (held / max(0.001, bright)) * pow(float3(dark), float3(-0.34, 0.20, 0.56) * cream));
    color *= 1.0 - 0.30 * smoothstep(0.85, 2.0, length(p / float2(room.x / 1.4, 1.0)));

    float grain = fract(sin(dot(at.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    return float4(saturate(color + grain / 170.0), 1.0);
}
"""
