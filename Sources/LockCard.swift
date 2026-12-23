import AppKit
import SwiftUI

// What the card is made of. The colors of the cover are toned once per song, so white words stay readable
// on every cover and in front of every wallpaper.
enum LockGlass: String {
    case liquid = "Liquid", frosted = "Frosted", dark = "Dark"

    // A little of the wallpaper shines through Liquid.
    var solid: Double { self == .liquid ? 0.94 : 1 }

    // How bright the darkest and the brightest part of a cover become, and how much of its color stays.
    private var tone: (low: Double, high: Double, color: Double) {
        switch self {
        case .liquid: (0.13, 0.37, 1.15)
        case .frosted: (0.30, 0.405, 0.42)
        case .dark: (0.035, 0.13, 0.85)
        }
    }

    // Colors go in and out as 0 to 1.
    func toned(_ color: SIMD3<Double>) -> SIMD3<Double> {
        let weights = SIMD3(0.2126, 0.7152, 0.0722)
        let light = (color * weights).sum()
        let target = tone.low + (tone.high - tone.low) * pow(light, 0.8)
        let strength = tone.color * min(2.4, target / max(0.02, light))
        let mixed = (SIMD3(repeating: target) + (color - light) * strength).clamped(lowerBound: .zero, upperBound: .one)
        // Strong reds and greens look brighter than a gray of the same value. Squares are close to how light adds up.
        let excess = (mixed * mixed * weights).sum().squareRoot() / tone.high
        return excess > 1 ? mixed / excess : mixed
    }

    // A song without a cover gets a calm gray.
    func picture(of cover: NSImage?) async -> CGImage? {
        let soft = await SoftCover.make(from: cover, feathered: false), side = 64
        guard let context = DisplayColors.context(width: side, height: side, opaque: true) else { return nil }
        if let soft { context.draw(soft, in: CGRect(x: 0, y: 0, width: side, height: side)) }
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for row in 0..<side {
            for column in 0..<side {
                let pixel = data + row * context.bytesPerRow + column * 4
                let color = soft == nil ? SIMD3(repeating: 0.42 - 0.3 * Double(row) / Double(side))
                    : SIMD3(Double(pixel[2]), Double(pixel[1]), Double(pixel[0])) / 255
                let result = toned(color) * 255
                (pixel[2], pixel[1], pixel[0]) = (UInt8(result.x), UInt8(result.y), UInt8(result.z))
            }
        }
        return context.makeImage()
    }
}

// The card on the lock screen. The preview in the app shows this same view.
struct LockSessionCard: View {
    @ObservedObject var media: MediaModel
    let lyrics: Bool
    // Only the preview can be clicked.
    var onCover: (() -> Void)?
    @AppStorage("lockRecord") private var record = true
    @AppStorage("lockGlass") private var glass = LockGlass.liquid
    @AppStorage("lyricsOffset") private var offset = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var power = PowerSaving.shared
    @ObservedObject private var display = DisplayRest.shared
    @StoredViewState private var picture: CGImage?
    @StoredViewState private var singing = false

    // Where the card stands on a screen, counted from its lower left corner.
    static func frame(in screen: CGRect, lyrics: Bool) -> CGRect {
        let width = min(lyrics ? 640 : 390, screen.width * 0.72), height = min(300, screen.height * 0.32)
        return CGRect(x: screen.midX - width / 2, y: screen.minY + screen.height * 0.17, width: width, height: height)
    }

    // The words keep their place while the next song's words are looked up.
    static func sings(_ before: Bool, lines: Bool, message: String?) -> Bool {
        lines || (before && message == MediaModel.searchingLyricsMessage)
    }

    private struct Source: Equatable {
        let cover: ObjectIdentifier?
        let glass: LockGlass
    }

    private var playing: Bool { media.track?.isPlaying == true && !display.asleep }

    var body: some View {
        ZStack(alignment: .bottom) {
            if singing { words.transition(.opacity) } else { player.transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.5), value: singing)
        .allowsHitTesting(onCover != nil)
        .onChange(of: Self.sings(singing, lines: lyrics && !media.lyrics.isEmpty, message: lyrics ? media.lyricsMessage : nil), initial: true) { _, now in
            singing = now
        }
        .task(id: Source(cover: media.artwork.map(ObjectIdentifier.init), glass: glass)) {
            let next = await glass.picture(of: media.artwork)
            if !Task.isCancelled { picture = next }
        }
    }

    // MARK: The record above the song

    private var player: some View {
        GeometryReader { geometry in
            let height: CGFloat = 122
            // The record stands behind the card, like in a sleeve.
            let size = min(233, (geometry.size.height - height - 6) / 0.76)
            VStack(spacing: 13) {
                HStack(spacing: 12) {
                    cover(size: 50)
                    names(alignment: .leading)
                }
                OverlayProgress(media: media, interactive: onCover != nil)
            }
            .padding(.horizontal, 17)
            .frame(height: height)
            .background { plate }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .background(alignment: .top) {
                if record {
                    turntable(size: size)
                        .padding(.top, 6)
                        // It sinks in a little while the music is paused.
                        .offset(y: media.track?.isPlaying == true || reduceMotion ? 0 : size * 0.09)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.8), value: media.track?.isPlaying)
                }
            }
        }
        .frame(maxWidth: 390)
    }

    // MARK: The words beside the song

    private var words: some View {
        HStack(spacing: 16) {
            VStack(spacing: 12) {
                if record { turntable(size: 112).modifier(OpensLyrics(action: onCover)) } else { cover(size: 104) }
                names(alignment: .center)
                OverlayProgress(media: media, interactive: onCover != nil)
            }
            .frame(width: 132)
            GeometryReader { geometry in
                // The stage is taller than the card, so its lines are large. Those that do not fit fade out.
                let font = min(30, geometry.size.width / 15)
                LyricStage(score: media.score, look: LyricLook(style: "Lines", tint: tint, leading: true, reduced: reduceMotion, lowPower: power.on),
                           playing: playing, clock: media.clockRevision, offset: offset + media.songTiming, restsWhenCovered: false) { media.position }
                    .frame(height: font * 20)
                    .frame(height: geometry.size.height)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                               .init(color: .black, location: 0.78), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    }
            }
        }
        .padding(.leading, 24)
        .frame(maxHeight: 240)
        .background { plate }
    }

    // Almost white, with a hint of the cover.
    private var tint: NSColor {
        albumPalette(media.artwork)?.primary.onBlack.blended(withFraction: 0.62, of: .white) ?? .white
    }

    // MARK: Parts

    private var plate: some View {
        LockPlate(picture: picture, glass: glass)
            .overlay {
                RoundedRectangle(cornerRadius: LockPlate.corner, style: .continuous).fill(.black)
                    .opacity(media.track?.isPlaying == true ? 0 : 0.2)
                    .animation(.easeInOut(duration: 0.8), value: media.track?.isPlaying)
            }
    }

    private func turntable(size: CGFloat) -> some View {
        SpinningRecord(artwork: media.artwork, size: size, turning: playing && !reduceMotion && !power.on)
            // The rim stays visible in front of a black wallpaper.
            .overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
            .background { RecordShadow() }
    }

    private func cover(size: CGFloat) -> some View {
        ZStack {
            OverlayArtwork(artwork: media.artwork, size: size)
                .id(media.artwork.map(ObjectIdentifier.init))
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.6), value: media.artwork.map(ObjectIdentifier.init))
        .modifier(OpensLyrics(action: onCover))
    }

    private func names(alignment: HorizontalAlignment) -> some View {
        ZStack {
            VStack(alignment: alignment, spacing: 3) {
                Text(media.track?.title ?? "Nothing Playing").font(.system(size: 14, weight: .bold)).lineLimit(alignment == .center ? 2 : 1)
                Text(media.track?.artist ?? "Spotify or Music").font(.system(size: 12, weight: .medium)).opacity(0.8).lineLimit(1)
            }
            .multilineTextAlignment(alignment == .center ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .id(media.track?.id)
            .transition(.takingTurns)
        }
        .animation(.easeInOut(duration: 0.4), value: media.track?.id)
    }
}

// A double-click in the preview shows the full-screen lyrics.
private struct OpensLyrics: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .onTapGesture(count: 2) { action?() }
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(action == nil)
            .accessibilityLabel("Show lyrics")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action?() }
    }
}

// The body of the card, drawn from a tiny picture. A live blur would work again for every frame the record turns.
private struct LockPlate: View {
    static let corner: CGFloat = 26
    let picture: CGImage?
    let glass: LockGlass

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        SoftPicture(picture: picture)
            .opacity(glass.solid)
            .overlay { LinearGradient(colors: [.white.opacity(sheen), .clear, .black.opacity(sheen)], startPoint: .top, endPoint: .bottom) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(edge, lineWidth: 1) }
    }

    // Light from above keeps the card from looking flat, even without any color.
    private var sheen: Double { glass == .liquid ? 0.15 : (glass == .frosted ? 0.09 : 0.05) }

    // Liquid catches light at two corners. The other two have an even, quiet edge.
    private var edge: LinearGradient {
        let shine = glass == .liquid ? [0.62, 0.12, 0.10, 0.38] : (glass == .frosted ? [0.26, 0.16] : [0.14, 0.09])
        return LinearGradient(colors: shine.map { .white.opacity($0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// The lock screen inside the app: the time, the card in its real place, and buttons that only exist here.
struct LockPreview: View {
    @ObservedObject var media: MediaModel
    let onCover: () -> Void
    let dismiss: () -> Void
    @AppStorage("lyricsLocked") private var lyrics = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let card = LockSessionCard.frame(in: CGRect(origin: .zero, size: size), lyrics: lyrics)
            ZStack {
                SoftBackdrop(artwork: media.artwork, size: size)
                TimelineView(.everyMinute) { context in
                    VStack(spacing: -12) {
                        Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.system(size: 21, weight: .semibold))
                        Text(context.date.formatted(.dateTime.hour().minute()))
                            .font(.system(size: min(122, size.height * 0.14), weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.top, size.height * 0.08)
                .frame(maxHeight: .infinity, alignment: .top)
                LockSessionCard(media: media, lyrics: lyrics, onCover: onCover)
                    .frame(width: card.width, height: card.height)
                    .position(x: card.midX, y: size.height - card.midY)
                OverlayControls(media: media, size: 18)
                    .position(x: card.midX, y: size.height - card.minY + 46)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                    .padding(10).background(.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain).padding(25).accessibilityLabel("Close lock screen preview")
        }
        .onExitCommand(perform: dismiss)
    }
}
