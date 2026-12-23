import AppKit
import CoreImage
import SwiftUI

private let albumAccentContext = CIContext(options: [.cacheIntermediates: false])
@MainActor
func albumAccent(_ image: NSImage?) -> Color? {
    albumPalette(image).map { Color(nsColor: $0.primary.asLight(brightness: 0.93)) }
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
                LyricsSurface(media: media, fullscreen: false, restsWhenCovered: true)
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
                                SpinningRecord(artwork: media.artwork, size: size, turning: track.isPlaying && !reduceMotion)
                                    .background { RecordShadow() }
                            } else if style == "Sleeve" {
                                ZStack(alignment: .leading) {
                                    OverlayRecord(artwork: media.artwork, size: size * 0.92).background { RecordShadow() }.offset(x: size * 0.38)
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

    var body: some View {
        let side = max(size.width, size.height)
        ZStack {
            Color(white: 0.08)
            if let texture {
                FlowLayers(texture: texture, moving: playing && !reduceMotion)
                    .transition(.opacity)
            }
            Color.black.opacity(0.24)
            RadialGradient(colors: [.clear, .black.opacity(0.4)], center: .center,
                           startRadius: side * 0.30, endRadius: side * 0.75)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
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
}
