import AppKit
import CoreImage
import SwiftUI

private let albumAccentContext = CIContext(options: [.cacheIntermediates: false])
private let albumColors = NSMapTable<NSImage, NSColor>(
    keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
)

@MainActor
func averageAlbumColor(_ image: NSImage?) -> NSColor? {
    guard let image else { return nil }
    if let color = albumColors.object(forKey: image) { return color }
    guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let input = CIImage(cgImage: bitmap)
    guard let average = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)
          ])?.outputImage else { return nil }
    var rgba = [UInt8](repeating: 0, count: 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    albumAccentContext.render(
        average, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
        format: .RGBA8, colorSpace: space
    )
    let color = NSColor(srgbRed: Double(rgba[0]) / 255, green: Double(rgba[1]) / 255,
                        blue: Double(rgba[2]) / 255, alpha: 1)
    albumColors.setObject(color, forKey: image)
    return color
}

@MainActor
func albumAccent(_ image: NSImage?) -> Color? {
    guard let color = averageAlbumColor(image) else { return nil }
    return Color(hue: color.hueComponent, saturation: max(0.38, color.saturationComponent), brightness: 0.93)
}

struct DesktopSurface: View {
    @ObservedObject var media: MediaModel
    let automaticLyrics: Bool
    @AppStorage("desktopStyle") private var style = "Turntable"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var accent = Color.indigo

    var body: some View {
        GeometryReader { geometry in
            if automaticLyrics || style == "Lyrics" {
                LyricsSurface(media: media, fullscreen: false)
            } else if let track = media.track {
                let size = min(geometry.size.width, geometry.size.height) * 0.48
                ZStack {
                    if style == "Aura" {
                        ArtworkFlowBackdrop(artwork: media.artwork, playing: track.isPlaying, size: geometry.size)
                    } else {
                        Color.black.overlay {
                            if let artwork = media.artwork {
                                Image(nsImage: artwork).resizable().scaledToFill()
                                    .frame(width: geometry.size.width, height: geometry.size.height)
                                    .blur(radius: 70).clipped().overlay(.black.opacity(0.54))
                            }
                        }
                    }
                    if style == "Aura" {
                        let scale = min(geometry.size.width / 1470, geometry.size.height / 956)
                        let coverSize = 360 * scale
                        OverlayArtwork(artwork: media.artwork, size: coverSize)
                            .shadow(color: accent.opacity(0.68), radius: coverSize * 0.24)
                            .overlay(alignment: .bottom) {
                                VStack(spacing: 6) {
                                    Text(track.title).font(.system(size: 31, weight: .heavy)).lineLimit(2)
                                    Text(track.artist).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                                }
                                .multilineTextAlignment(.center)
                                .alignmentGuide(.bottom) { _ in -24 }
                            }
                            .position(x: geometry.size.width / 2, y: geometry.size.height / 2 - 62 * scale)
                    } else {
                        VStack(spacing: 24) {
                            if style == "Turntable" {
                                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !track.isPlaying || reduceMotion)) { _ in
                                    OverlayRecord(artwork: media.artwork, size: size)
                                        .rotationEffect(.degrees(reduceMotion ? 0 : media.position * 20))
                                }
                            } else if style == "Sleeve" {
                                ZStack(alignment: .leading) {
                                    OverlayRecord(artwork: media.artwork, size: size * 0.92).offset(x: size * 0.38)
                                    OverlayArtwork(artwork: media.artwork, size: size)
                                }
                                .offset(x: -size * 0.16)
                            }
                            Text(track.title).font(.system(size: 31, weight: .heavy)).lineLimit(2)
                            Text(track.artist).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    }
                }
            }
        }
        .onChange(of: media.artwork, initial: true) { _, image in accent = albumAccent(image) ?? .indigo }
    }
}

struct ArtworkFlowBackdrop: View {
    let artwork: NSImage?
    let playing: Bool
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var texture: CGImage?
    @StoredViewState private var stillTime = Date.now

    private var animating: Bool { playing && !reduceMotion && texture != nil }

    var body: some View {
        let side = max(size.width, size.height)
        ZStack {
            Color(white: 0.08)
            if let texture {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animating)) { timeline in
                    let time = (animating ? timeline.date : stillTime).timeIntervalSinceReferenceDate
                    let phase = time * 2 * Double.pi
                    ZStack {
                        layer(texture, side * 1.5, (time * 3).truncatingRemainder(dividingBy: 360),
                              0.5 + 0.06 * sin(phase / 71), 0.5 + 0.05 * cos(phase / 53))
                        layer(texture, side * 1.15, 90 - time * 5,
                              0.5 + 0.28 * sin(phase / 41 + 1), 0.5 + 0.24 * cos(phase / 59 + 1.7))
                        layer(texture, side * 0.95, 200 + time * 7,
                              0.5 + 0.30 * sin(phase / 37 + 2.6), 0.5 + 0.26 * cos(phase / 31 + 4.42))
                        layer(texture, side * 0.75, 40 - time * 9,
                              0.5 + 0.26 * sin(phase / 29 + 4.1), 0.5 + 0.30 * cos(phase / 43 + 6.97))
                    }
                }
                .id(ObjectIdentifier(texture))
                .transition(.opacity)
            }
            Color.black.opacity(0.24)
            RadialGradient(colors: [.clear, .black.opacity(0.4)], center: .center,
                           startRadius: side * 0.30, endRadius: side * 0.75)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .onChange(of: animating) { _, active in
            if !active { stillTime = .now }
        }
        .onChange(of: artwork, initial: true) { _, image in
            // Keep the existing texture while the next track's cover is loading.
            guard let image, let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let scale = 64 / CGFloat(max(source.width, source.height))
            let small = CIImage(cgImage: source).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: 8)
            let bounds = small.extent
            let radius = min(bounds.width, bounds.height) / 2
            let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: bounds.midX, y: bounds.midY),
                "inputRadius0": radius * 0.35, "inputRadius1": radius,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black
            ])?.outputImage
            let feathered = mask.map {
                blurred.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputMaskImageKey: $0, kCIInputBackgroundImageKey: CIImage(color: .clear)
                ])
            } ?? blurred
            let next = albumAccentContext.createCGImage(feathered, from: bounds)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.75)) {
                texture = next
            }
        }
    }

    private func layer(_ image: CGImage, _ side: CGFloat, _ angle: Double, _ x: CGFloat, _ y: CGFloat) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(width: side, height: side)
            .clipped()
            .rotationEffect(.degrees(angle.truncatingRemainder(dividingBy: 360)))
            .position(x: size.width * x, y: size.height * y)
    }
}
