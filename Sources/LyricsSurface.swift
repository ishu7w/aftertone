import AppKit
import SwiftUI

struct LyricsSurface: View {
    @ObservedObject var media: MediaModel
    var fullscreen: Bool
    var preview = false
    // Behind other windows, stop as soon as nobody can see the words.
    var restsWhenCovered = false
    var dismiss: () -> Void = {}
    @AppStorage("lowPower") private var lowPower = false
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
                if style == "Lines" && background == "Black" && (preview || !media.lyrics.isEmpty) {
                    Color.black.overlay {
                        RadialGradient(colors: [coverColor.opacity(0.32), .clear], center: .bottom, startRadius: 0,
                                       endRadius: geometry.size.width * 0.65)
                    }
                } else {
                    backgroundView
                }
                if preview && media.lyrics.isEmpty {
                    stage(Self.sample, playing: !reduceMotion, clock: 0) { ProcessInfo.processInfo.systemUptime - started }
                        .accessibilityLabel("Sample lyrics")
                } else if let message = media.lyricsMessage,
                          message == MediaModel.untimedLyricsMessage || message == MediaModel.missingLyricsMessage {
                    Text(message)
                        .font(.system(size: min(32, geometry.size.width * 0.045), weight: .medium))
                        .foregroundStyle((background == "White" ? Color.black : .white).opacity(0.72))
                } else if media.lyrics.isEmpty {
                    VStack(spacing: 11) {
                        Image(systemName: "quote.bubble.fill").font(.system(size: 26))
                        Text(media.track?.title ?? "Nothing Playing").font(.title2.bold())
                        Text(media.track == nil ? (media.access?.message ?? "Play a track to see its lyrics.") : (media.lyricsMessage ?? "Enable synchronized lyrics in Settings."))
                            .foregroundStyle(.secondary)
                        if fullscreen, media.access != nil {
                            Button("Connect") { media.connect() }.buttonStyle(.bordered)
                        }
                    }
                    .foregroundStyle(background == "White" ? .black : .white)
                } else {
                    stage(media.score, playing: media.track?.isPlaying == true, clock: media.clockRevision) { media.position }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if fullscreen {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(10)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain).padding(25)
                .accessibilityLabel("Close lyrics")
            }
        }
        .overlay(alignment: .bottom) {
            if fullscreen, !media.lyrics.isEmpty {
                SongTimingControl(media: media).padding(.bottom, 26)
            }
        }
        .onExitCommand(perform: dismiss)
        .onChange(of: media.artwork, initial: true) { _, image in
            coverColor = albumAccent(image) ?? Color(red: 0.30, green: 0.81, blue: 0.94)
            cover = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    private var totalOffset: Double { offset + media.songTiming }

    private static let sample = LyricScore((0..<900).map { index in
        LyricLine(time: Double(index) * 3.6, text: ["Somewhere the night still sings", "A little light across the sky",
                                                    "Follow where the music goes"][index % 3], id: index)
    }, duration: 3240)

    private func stage(_ score: LyricScore, playing: Bool, clock: Int, position: @escaping @MainActor () -> Double) -> some View {
        LyricStage(score: score, look: LyricLook(
            style: style, tint: wordTint, ink: background == "White" ? .black : .white,
            scatter: scatter, cover: coverWords ? cover : nil, reduced: reduceMotion, lowPower: lowPower
        ), playing: playing, clock: clock, offset: preview && media.lyrics.isEmpty ? 0 : totalOffset,
           restsWhenCovered: restsWhenCovered, position: position)
    }

    // Words in a dark cover color need some white to stand out from the same color behind them.
    private var wordTint: NSColor {
        let color = NSColor(tint).inRGB
        return background == "White" || tint != coverColor ? color : color.onBlack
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
            LiquidCover(artwork: media.artwork, playing: preview || media.track?.isPlaying == true, lowPower: lowPower)
                .accessibilityHidden(true)
        case "Aura":
            Color.black.overlay {
                RadialGradient(colors: [tint.opacity(0.64), .black], center: .center,
                               startRadius: 20, endRadius: 760)
            }
        default: Color.black
        }
    }
}

struct SongTimingControl: View {
    @ObservedObject var media: MediaModel
    var subtle = true
    @StoredViewState private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button("Later") { media.adjustSongTiming(by: -0.1) }.help("Show lyrics later for this song")
            Text(media.songTiming.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " s")
                .monospacedDigit().frame(minWidth: 46)
                .accessibilityLabel("Timing for this song")
            Button("Earlier") { media.adjustSongTiming(by: 0.1) }.help("Show lyrics earlier for this song")
            if media.songTiming != 0 {
                Button("Reset") { media.adjustSongTiming(by: nil) }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.black.opacity(0.45), in: Capsule())
        .opacity(hovering || !subtle ? 1 : 0.25)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}
