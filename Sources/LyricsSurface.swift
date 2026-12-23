import AppKit
import SwiftUI

struct LyricsSurface: View {
    @ObservedObject var media: MediaModel
    var fullscreen: Bool
    var preview = false
    // Behind other windows, stop as soon as nobody can see the words.
    var restsWhenCovered = false
    // Only the full-screen lyrics have a player.
    var screen: LyricsScreen?
    var dismiss: () -> Void = {}
    @ObservedObject private var power = PowerSaving.shared
    @AppStorage("lyricsStyle") private var style = "Lines"
    @AppStorage("lyricsBackground") private var background = "Black"
    @AppStorage("lyricsColor") private var colorName = "From the Album"
    @AppStorage("lyricsScatter") private var scatter = 0.35
    @AppStorage("lyricsOffset") private var offset = 0.0
    @AppStorage("lyricsCover") private var coverWords = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var cover: CGImage?
    @StoredViewState private var started = ProcessInfo.processInfo.systemUptime
    @StoredViewState private var coverColor = Color(red: 0.30, green: 0.81, blue: 0.94)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                backgroundView
                if preview && media.lyrics.isEmpty {
                    beside(geometry.size) { stage(Self.sample, playing: !reduceMotion, clock: 0, leading: $0) { ProcessInfo.processInfo.systemUptime - started } }
                        .accessibilityLabel("Sample lyrics")
                } else {
                    // The stage stays through a song change, so the old words can leave while the new ones arrive.
                    beside(geometry.size) { leading in
                        stage(media.score, playing: media.track?.isPlaying == true, clock: media.clockRevision, leading: leading) { media.position }
                            .overlay { if media.lyrics.isEmpty { notice(geometry.size) } }
                    }
                }
            }
        }
        .overlay { if let screen { LyricsPlayer(media: media, screen: screen, dismiss: dismiss) } }
        .onExitCommand { if let screen { screen.leave(dismiss) } else { dismiss() } }
        .onChange(of: media.artwork, initial: true) { _, image in
            coverColor = albumAccent(image) ?? Color(red: 0.30, green: 0.81, blue: 0.94)
            cover = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    @ViewBuilder private func notice(_ size: CGSize) -> some View {
        if let message = media.lyricsMessage, message == MediaModel.untimedLyricsMessage || message == MediaModel.missingLyricsMessage {
            Text(message)
                .font(.system(size: min(32, size.width * 0.045), weight: .medium))
                .foregroundStyle((background == "White" ? Color.black : .white).opacity(0.72))
        } else {
            VStack(spacing: 11) {
                Image(systemName: "quote.bubble.fill").font(.system(size: 26))
                // Beside the cover, the title is already there.
                if background != "Cover" || media.artwork == nil { Text(media.track?.title ?? "Nothing Playing").font(.title2.bold()) }
                Text(media.track == nil ? (media.access?.message ?? "Play a track to see its lyrics.") : (media.lyricsMessage ?? "Turn on Find Lyrics Online in Lyrics settings."))
                    .foregroundStyle(.secondary)
                if fullscreen, media.access != nil {
                    Button("Connect") { media.connect() }.buttonStyle(.bordered)
                }
            }
            .foregroundStyle(background == "White" ? .black : .white)
            .modifier(LateArrival(moves: !reduceMotion))
        }
    }

    private var totalOffset: Double { offset + media.songTiming }

    private static let sample = LyricScore((0..<300).map { index in
        LyricLine(time: Double(index) * 3.6, text: ["Somewhere the night still sings", "A little light across the sky",
                                                    "Follow where the music goes"][index % 3], id: index)
    }, duration: 1080)

    // The Cover background also shows the cover itself: large beside Lines, and small in a corner for words that need the whole screen.
    @ViewBuilder private func beside(_ size: CGSize, @ViewBuilder _ words: (Bool) -> some View) -> some View {
        if background == "Cover", media.artwork != nil {
            if style == "Lines", size.width > size.height * 1.15 {
                // The words start a little inside their own space, which makes up for the smaller gap.
                HStack(spacing: size.width * 0.0425) {
                    LyricsCoverCard(media: media, side: min(size.width * 0.25, size.height * 0.44), details: size.height > 320)
                    words(true).frame(maxWidth: .infinity)
                }
                .padding(.leading, size.width * 0.095).padding(.trailing, size.width * 0.03)
            } else {
                words(false).overlay(alignment: .bottomLeading) {
                    if size.height > 320 {
                        let corner = LyricsCoverCorner(media: media, side: min(size.width * 0.075, size.height * 0.10))
                            .padding(.leading, size.width * 0.04)
                            // The desktop keeps clear of the Dock.
                            .padding(.bottom, size.height * (restsWhenCovered ? 0.11 : 0.055))
                        if let screen { corner.modifier(StepsBack(screen: screen)) } else { corner }
                    }
                }
            }
        } else { words(false) }
    }

    private func stage(_ score: LyricScore, playing: Bool, clock: Int, leading: Bool, position: @escaping @MainActor () -> Double) -> some View {
        LyricStage(score: score, look: LyricLook(
            style: style, tint: wordTint, ink: background == "White" ? .black : .white,
            scatter: scatter, leading: leading, cover: coverWords ? cover : nil, reduced: reduceMotion, lowPower: power.on
        ), playing: playing, clock: clock, offset: preview && media.lyrics.isEmpty ? 0 : totalOffset,
           restsWhenCovered: restsWhenCovered, screen: screen, position: position)
    }

    // Words in a dark cover color need some white to stand out from the same color behind them.
    private var wordTint: NSColor {
        let color = NSColor(tint).inRGB
        guard background != "White", tint == coverColor else { return color }
        // In front of the cover's own light, words are almost white.
        return background == "Cover" ? color.onBlack.blended(withFraction: 0.62, of: .white) ?? .white : color.onBlack
    }

    private var tint: Color {
        switch colorName {
        case "White": .white
        case "Black": .black
        case "Red": .red
        case "Orange": .orange
        case "Yellow": .yellow
        case "Green": .green
        case "Mint": .mint
        case "Cyan": .cyan
        case "Blue": .blue
        case "Purple": .purple
        case "Pink": .pink
        default: coverColor
        }
    }

    @ViewBuilder private var backgroundView: some View {
        switch background {
        case "White":
            Color.white
        case "Cover":
            CoverGlow(artwork: media.artwork, playing: media.track?.isPlaying ?? preview, lowPower: power.on)
                .accessibilityHidden(true)
        case "Aura":
            SoftLight(light: .aura(NSColor(tint)))
        default:
            SoftLight(light: style == "Lines" && (preview || media.track != nil) ? .floor(NSColor(coverColor)) : .none)
        }
    }
}

// Most songs have their words within a moment, so the message waits a little before it shows.
private struct LateArrival: ViewModifier {
    let moves: Bool
    @StoredViewState private var here = false

    func body(content: Content) -> some View {
        content.opacity(here ? 1 : 0)
            .onAppear { withAnimation(moves ? .easeOut(duration: 0.35).delay(0.3) : nil) { here = true } }
    }
}

// One wide light behind the words. When the song changes, its color blends into the next one.
private struct SoftLight: NSViewRepresentable {
    enum Light: Equatable {
        case none
        // Fills the screen. It is dark enough for words in the same color.
        case aura(NSColor)
        // Rises from the bottom edge.
        case floor(NSColor)
    }

    let light: Light

    func makeNSView(context: Context) -> LightView { LightView() }
    func updateNSView(_ view: LightView, context: Context) { view.show(light) }

    final class LightView: NSView {
        private let glow = CAGradientLayer()
        private var light: Light?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = .black
            layer?.masksToBounds = true
            glow.type = .radial
            layer?.addSublayer(glow)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            LyricMotion.apply { place() }
        }

        private func place() {
            glow.frame = bounds
            if case .floor = light {
                glow.startPoint = CGPoint(x: 0.5, y: 0)
                glow.endPoint = CGPoint(x: 1.15, y: 0.65 * bounds.width / max(1, bounds.height))
            } else {
                glow.startPoint = CGPoint(x: 0.5, y: 0.52)
                glow.endPoint = CGPoint(x: 1.22, y: 1.24)
            }
        }

        func show(_ next: Light) {
            guard next != light else { return }
            let first = light == nil
            light = next
            // The light falls off along a curve, so it has no visible edge.
            let places = (0...10).map { Double($0) / 10 }
            let colors: [CGColor] = places.map { place in
                switch next {
                case .none: CGColor(gray: 0, alpha: 0)
                case .aura(let color): color.withAlphaComponent(0.40 * pow(cos(place * .pi / 2), 1.7)).cgColor
                case .floor(let color): color.withAlphaComponent(0.32 * (1 - place)).cgColor
                }
            }
            LyricMotion.apply {
                place()
                glow.locations = places.map { NSNumber(value: $0) }
                if !first {
                    let blend = CATransition()
                    blend.duration = 0.8
                    blend.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    glow.add(blend, forKey: "color")
                }
                glow.colors = colors
            }
        }
    }
}

// The cover, sharp and still, with the song under it.
struct LyricsCoverCard: View {
    @ObservedObject var media: MediaModel
    let side: CGFloat
    let details: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let playing = media.track?.isPlaying != false
        VStack(spacing: 0) {
            SharpCover(artwork: media.artwork, side: side)
                // The cover steps back a little while music is paused.
                .scaleEffect(playing ? 1 : 0.93)
                .animation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.2), value: playing)
            if details, let track = media.track {
                VStack(spacing: side * 0.018) {
                    Text(track.title).font(.system(size: side * 0.068, weight: .bold)).lineLimit(1)
                    Text(track.artist).font(.system(size: side * 0.049, weight: .medium)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                }
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.35), value: track.id)
                .padding(.top, side * 0.11)
                OverlayProgress(media: media, interactive: false).padding(.top, side * 0.05)
            }
        }
        .foregroundStyle(.white)
        .frame(width: side)
    }
}

struct LyricsCoverCorner: View {
    @ObservedObject var media: MediaModel
    let side: CGFloat

    var body: some View {
        HStack(spacing: side * 0.20) {
            SharpCover(artwork: media.artwork, side: side)
            if let track = media.track {
                VStack(alignment: .leading, spacing: side * 0.045) {
                    Text(track.title).font(.system(size: max(12, side * 0.19), weight: .bold)).lineLimit(1)
                    Text(track.artist).font(.system(size: max(11, side * 0.155), weight: .medium)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                }
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.35), value: track.id)
                .frame(maxWidth: side * 3.2, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
    }
}

private struct SharpCover: View {
    let artwork: NSImage?
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let artwork {
                Image(nsImage: artwork).resizable().interpolation(.high).scaledToFill()
                    .frame(width: side, height: side)
                    .id(ObjectIdentifier(artwork))
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.045, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: side * 0.045, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.45), radius: side * 0.10, y: side * 0.045)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: artwork.map(ObjectIdentifier.init))
        .accessibilityHidden(true)
    }
}
