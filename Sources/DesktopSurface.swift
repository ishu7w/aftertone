import AppKit
import CoreImage
import SwiftUI

@MainActor
func albumAccent(_ image: NSImage?) -> Color? {
    albumPalette(image).map { Color(nsColor: $0.primary.asLight(brightness: 0.93)) }
}

// A tiny soft copy of a cover. Stretched over the screen it looks the same as a heavy blur and costs nothing to show.
enum SoftCover {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    // A song without a cover has no colors to show.
    static func make(from cover: NSImage?, feathered: Bool) async -> CGImage? {
        guard let source = cover?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let scale = 64 / CGFloat(max(source.width, source.height))
            let small = CIImage(cgImage: source).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let bounds = small.extent
            let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: feathered ? 8 : 4)
            guard feathered else { return context.createCGImage(blurred, from: bounds, format: .BGRA8, colorSpace: DisplayColors.space) }
            let radius = min(bounds.width, bounds.height) / 2
            let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: bounds.midX, y: bounds.midY),
                "inputRadius0": radius * 0.35, "inputRadius1": radius,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black
            ])?.outputImage
            let soft = mask.map {
                blurred.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputMaskImageKey: $0, kCIInputBackgroundImageKey: CIImage(color: .clear)
                ])
            } ?? blurred
            return context.createCGImage(soft, from: bounds, format: .BGRA8, colorSpace: DisplayColors.space)
        }.value
    }

    // How much more black a very bright cover needs, so white names stay readable in front of it. Most covers need none.
    static func shade(for picture: CGImage?) -> Double {
        guard let picture, let context = DisplayColors.context(width: 1, height: 1) else { return 0 }
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let pixel = context.data?.assumingMemoryBound(to: UInt8.self), pixel[3] > 0 else { return 0 }
        let light = (0.2126 * Double(pixel[2]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[0])) / Double(pixel[3])
        return max(0, light - 0.5) * 0.6
    }
}

struct DesktopSurface: View {
    @ObservedObject var media: MediaModel
    let automaticLyrics: Bool
    @AppStorage("desktopStyle") private var style = "Turntable"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var power = PowerSaving.shared
    @StoredViewState private var accent = Color.indigo

    var body: some View {
        GeometryReader { geometry in
            if automaticLyrics || style == "Lyrics" {
                LyricsSurface(media: media, fullscreen: false, restsWhenCovered: true)
            } else if let track = media.track {
                let size = min(geometry.size.width, geometry.size.height) * 0.48
                ZStack {
                    if style == "Aura" {
                        ArtworkFlowBackdrop(artwork: media.artwork, playing: track.isPlaying && !power.on, size: geometry.size)
                    } else {
                        SoftBackdrop(artwork: media.artwork, size: geometry.size)
                    }
                    if style == "Aura" {
                        let scale = min(geometry.size.width / 1470, geometry.size.height / 956)
                        let coverSize = 360 * scale
                        cover(size: coverSize)
                            .shadow(color: accent.opacity(0.68), radius: coverSize * 0.24)
                            .overlay(alignment: .bottom) {
                                names(of: track, size: coverSize * 0.083).fixedSize(horizontal: false, vertical: true)
                                    .frame(width: coverSize * 1.8).alignmentGuide(.bottom) { _ in -26 * scale }
                            }
                            .position(x: geometry.size.width / 2, y: geometry.size.height / 2 - 62 * scale)
                    } else {
                        VStack(spacing: size * 0.07) {
                            if style == "Turntable" {
                                SpinningRecord(artwork: media.artwork, size: size, turning: track.isPlaying && !reduceMotion)
                                    .background { RecordShadow() }
                            } else if style == "Sleeve" {
                                sleeve(size: size, out: track.isPlaying)
                            }
                            names(of: track, size: size * 0.063)
                        }
                        .padding(.horizontal, 24)
                    }
                }
            }
        }
        .onChange(of: media.artwork, initial: true) { _, image in
            withAnimation(.easeInOut(duration: 0.75)) { accent = albumAccent(image) ?? .indigo }
        }
    }

    // The record comes out of its sleeve to play and slides most of the way back while the music is paused.
    private func sleeve(size: CGFloat, out: Bool) -> some View {
        let reach = size * (out ? 0.38 : 0.14)
        return ZStack(alignment: .leading) {
            OverlayRecord(artwork: media.artwork, size: size * 0.92).background { RecordShadow() }.offset(x: reach)
            cover(size: size)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
                .background { RoundedRectangle(cornerRadius: 12).fill(.black).shadow(color: .black.opacity(0.55), radius: 16, x: 5, y: 6) }
        }
        .offset(x: size * 0.04 - reach / 2)
        .animation(reduceMotion ? nil : .smooth(duration: 0.9), value: out)
    }

    // At a song change every part crosses over together.
    private func cover(size: CGFloat) -> some View {
        ZStack {
            OverlayArtwork(artwork: media.artwork, size: size)
                .id(media.artwork.map(ObjectIdentifier.init))
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.6), value: media.artwork.map(ObjectIdentifier.init))
    }

    private func names(of track: MediaTrack, size: CGFloat) -> some View {
        ZStack {
            VStack(spacing: size * 0.22) {
                Text(track.title).font(.system(size: size, weight: .bold)).lineLimit(2)
                Text(track.artist).font(.system(size: size * 0.58, weight: .medium)).opacity(0.72).lineLimit(1)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .id(track.id)
            .transition(.takingTurns)
        }
        .animation(.easeInOut(duration: 0.4), value: track.id)
    }
}

// The cover as a wide dark blur.
struct SoftBackdrop: View {
    let artwork: NSImage?
    let size: CGSize
    @StoredViewState private var picture: CGImage?
    @StoredViewState private var shade = 0.0

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.34), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            SoftPicture(picture: picture)
            Color.black.opacity(0.54 + shade * 0.5)
        }
        .frame(width: size.width, height: size.height)
        .task(id: artwork.map(ObjectIdentifier.init)) {
            let next = await SoftCover.make(from: artwork, feathered: false)
            guard !Task.isCancelled else { return }
            picture = next
            withAnimation(.easeInOut(duration: 0.75)) { shade = SoftCover.shade(for: next) }
        }
    }
}

// Fills its place with a picture and crosses over to the next one.
struct SoftPicture: NSViewRepresentable {
    let picture: CGImage?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspectFill
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let layer = view.layer, layer.contents as AnyObject? !== picture else { return }
        let fade = CATransition()
        fade.duration = 0.75
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "cover")
        layer.contents = picture
    }
}

struct ArtworkFlowBackdrop: View {
    let artwork: NSImage?
    let playing: Bool
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var texture: CGImage?
    @StoredViewState private var shade = 0.0

    var body: some View {
        let side = max(size.width, size.height)
        ZStack {
            Color(white: 0.08)
            if let texture {
                FlowLayers(texture: texture, moving: playing && !reduceMotion)
                    .transition(.opacity)
            }
            Color.black.opacity(0.24 + shade)
            RadialGradient(colors: [.clear, .black.opacity(0.4)], center: .center,
                           startRadius: side * 0.30, endRadius: side * 0.75)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: artwork.map(ObjectIdentifier.init)) {
            // The old texture stays while the next cover is loading.
            let next = await SoftCover.make(from: artwork, feathered: true)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.75)) {
                texture = next
                shade = SoftCover.shade(for: next)
            }
        }
    }
}
