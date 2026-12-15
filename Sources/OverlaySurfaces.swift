import AppKit
import CoreImage
import SwiftUI

func overlayTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
    let total = Int(seconds)
    if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
    return String(format: "%d:%02d", total / 60, total % 60)
}

struct OverlayArtwork: View {
    let artwork: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.gray.opacity(0.34), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: min(size * 0.18, 12)))
        .accessibilityHidden(true)
    }
}

struct OverlayControls: View {
    @ObservedObject var media: MediaModel
    let size: CGFloat
    var body: some View {
        HStack(spacing: size * 2.1) {
            control("backward.fill", "Back", action: media.previous)
            let playing = media.track?.isPlaying == true
            control(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play", action: media.togglePlayback)
            control("forward.fill", "Forward", action: media.next)
        }
        .buttonStyle(.plain)
        .disabled(media.track == nil)
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .semibold))
                .frame(width: size * 1.5, height: size * 1.6)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

struct OverlayProgress: View {
    @ObservedObject var media: MediaModel
    var compact = false
    var interactive = true
    @StoredViewState private var scrub: Double?

    var body: some View {
        let duration = media.track?.duration ?? 0
        let canSeek = interactive && duration > 0
        let trackID = media.track?.id
        TimelineView(.animation(minimumInterval: 0.25, paused: media.track?.isPlaying != true)) { _ in
            let position = max(0, scrub ?? media.position)
            let fraction = duration > 0 ? min(1, position / duration) : 0
            let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 3))
            layout {
                if compact { timeLabel(overlayTime(position)) }
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let bar = Capsule().fill(.white.opacity(0.16))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.62)).frame(width: width * fraction)
                        }
                        .frame(height: compact ? 3 : 4)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                    if canSeek {
                        bar.gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard let trackID, media.track?.id == trackID else { return }
                                    scrub = progress(value.location.x, width: width, duration: duration)
                                }
                                .onEnded { value in
                                    defer { scrub = nil }
                                    guard let trackID, media.track?.id == trackID else { return }
                                    media.seek(to: progress(value.location.x, width: width, duration: duration))
                                }
                        )
                        .id(trackID)
                    } else {
                        bar
                    }
                }
                .frame(height: 10)
                if compact {
                    timeLabel(duration > 0 ? overlayTime(duration) : "–:–")
                } else {
                    HStack {
                        timeLabel(overlayTime(position))
                        Spacer()
                        timeLabel(duration > 0 ? "−" + overlayTime(duration - position) : "–:–")
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(overlayTime(position))
            .accessibilityAdjustableAction { direction in
                guard canSeek, media.track?.id == trackID else { return }
                if direction == .increment { media.seek(by: 5) }
                if direction == .decrement { media.seek(by: -5) }
            }
        }
        .onChange(of: trackID) { _, _ in scrub = nil }
    }

    private func timeLabel(_ value: String) -> some View {
        Text(value).font(.system(size: compact ? 8 : 10, weight: .semibold))
            .monospacedDigit().foregroundStyle(.white.opacity(0.66))
    }

    private func progress(_ x: CGFloat, width: CGFloat, duration: Double) -> Double {
        max(0, min(1, x / max(1, width))) * duration
    }
}

struct OverlayRecord: View {
    let artwork: NSImage?
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(
                AngularGradient(colors: [.black, Color(white: 0.19), .black, Color(white: 0.13), .black], center: .center)
            )
            Canvas { context, size in
                for step in 0..<16 {
                    let inset = size.width * (0.015 + Double(step) * 0.018)
                    let ring = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                    context.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(step.isMultiple(of: 3) ? 0.13 : 0.055)), lineWidth: 0.65)
                }
            }
            OverlayArtwork(artwork: artwork, size: size * 0.31).clipShape(Circle())
            Circle().fill(.black).frame(width: 4, height: 4)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.5), radius: 13, y: 7)
        .accessibilityHidden(true)
    }
}

struct LyricsSurface: View {
    @ObservedObject var media: MediaModel
    var fullscreen: Bool
    var preview = false
    var dismiss: () -> Void = {}
    @AppStorage("lyricsStyle") private var style = "Lines"
    @AppStorage("lyricsBackground") private var background = "Black"
    @AppStorage("lyricsColor") private var colorName = "From the Album"
    @AppStorage("lyricsScatter") private var scatter = 0.35
    @AppStorage("lyricsOffset") private var offset = 0.0
    @AppStorage("lyricsCover") private var coverWords = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var constellationStarts: [Int] = []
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
                    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { timeline in
                        let seconds = reduceMotion ? 0.5 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12)
                        let sample = ["Somewhere the night still sings", "A little light across the sky", "Follow where the music goes"]
                        let index = Int(seconds / 4)
                        lyric(text: sample[index], previous: index == 0 ? "" : sample[index - 1],
                              next: index + 1 < sample.count ? sample[index + 1] : "",
                              fraction: seconds.truncatingRemainder(dividingBy: 4) / 4, size: geometry.size,
                              older: index > 1 ? sample[index - 2] : "")
                    }.accessibilityLabel("Sample lyrics")
                } else if let message = media.lyricsMessage,
                          message == MediaModel.untimedLyricsMessage || message == MediaModel.missingLyricsMessage {
                    Text(message)
                        .font(.system(size: min(32, geometry.size.width * 0.045), weight: .medium))
                        .foregroundStyle((background == "White" ? Color.black : .white).opacity(0.72))
                } else if media.lyrics.isEmpty {
                    VStack(spacing: 11) {
                        Image(systemName: "quote.bubble.fill").font(.system(size: 26))
                        Text(media.track?.title ?? "Nothing Playing").font(.title2.bold())
                        Text(media.track == nil ? "Play a track to see its lyrics." : (media.lyricsMessage ?? "Enable synchronized lyrics in Settings."))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(background == "White" ? .black : .white)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: media.track?.isPlaying != true)) { _ in
                        let time = max(0, media.position + offset)
                        let index = media.lyricIndex(at: time)
                        if let index, !media.lyrics[index].text.isEmpty {
                            lyric(index: index, time: time, size: geometry.size)
                        } else if (index ?? -1) < media.lyrics.count - 1 {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(tint.opacity(0.6))
                                .font(.system(size: 32))
                                .accessibilityLabel("Waiting for the next lyric")
                        }
                    }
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
        .onExitCommand(perform: dismiss)
        .onChange(of: media.lyrics, initial: true) { _, lyrics in
            var start = 0
            constellationStarts = lyrics.indices.map { index in
                if index > 0 && (lyrics[index - 1].text.isEmpty || lyrics[index].time - lyrics[index - 1].time >= 6) {
                    start = index
                }
                return start
            }
        }
        .onChange(of: media.artwork, initial: true) { _, image in
            coverColor = albumAccent(image) ?? Color(red: 0.30, green: 0.81, blue: 0.94)
        }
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
            GeometryReader { geometry in
                ZStack {
                    Color.black
                    if let art = media.artwork {
                        Image(nsImage: art)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .id(ObjectIdentifier(art))
                            .transition(.opacity)
                    }
                    ArtworkFlowBackdrop(artwork: media.artwork, playing: preview || media.track?.isPlaying == true,
                                        size: geometry.size)
                        .opacity(0.58)
                    Color.black.opacity(0.42)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.55),
                           value: media.artwork.map(ObjectIdentifier.init))
                .clipped()
                .accessibilityHidden(true)
            }
        case "Aura":
            Color.black.overlay {
                RadialGradient(colors: [tint.opacity(0.64), .black], center: .center,
                               startRadius: 20, endRadius: 760)
            }
        default: Color.black
        }
    }

    @ViewBuilder private func lyric(index: Int, time: Double, size: CGSize) -> some View {
        let line = media.lyrics[index]
        let nextTime = index + 1 < media.lyrics.count ? media.lyrics[index + 1].time : media.track?.duration ?? line.time + 4
        let fraction = max(0, min(0.999, (time - line.time) / max(0.25, nextTime - line.time)))
        lyric(text: line.text, previous: index > 0 ? media.lyrics[index - 1].text : "",
                  next: index + 1 < media.lyrics.count ? media.lyrics[index + 1].text : "",
                  fraction: fraction, size: size,
                  older: index > 1 ? media.lyrics[index - 2].text : "",
                  constellation: style == "Stars" ? constellation(at: index) : nil,
                  cueDuration: max(0.25, nextTime - line.time),
                  wordTiming: line.wordTiming(at: time - line.time, duration: max(0.25, nextTime - line.time)))
    }

    private func constellation(at index: Int) -> (before: String, after: String) {
        let start = constellationStarts.indices.contains(index) ? constellationStarts[index] : index
        if (index - start).isMultiple(of: 2) {
            guard index + 1 < media.lyrics.count,
                  media.lyrics[index + 1].time - media.lyrics[index].time < 6 else { return ("", "") }
            return ("", media.lyrics[index + 1].text)
        }
        return (media.lyrics[index - 1].text, "")
    }

    @ViewBuilder private func lyric(text: String, previous: String, next: String, fraction: Double, size: CGSize, older: String = "", constellation: (before: String, after: String)? = nil, cueDuration: Double = 4, wordTiming: (position: Double, duration: Double)? = nil) -> some View {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        switch style {
        case "Stars":
            let earlier = (constellation?.before ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
            let later = (constellation?.after ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
            StarLyrics(words: earlier + words + later, wordPosition: Double(earlier.count) + (wordTiming?.position ?? fraction * Double(words.count)),
                       wordDuration: wordTiming?.duration ?? cueDuration / Double(max(1, words.count)),
                       tint: tint, scatter: scatter, artwork: coverWords ? media.artwork : nil)
                .accessibilityLabel(text)
        case "Big Words", "Lens":
            let phase = wordTiming?.position ?? fraction * Double(max(1, words.count))
            let index = Int(phase)
            let word = words.isEmpty ? text : words[min(words.count - 1, index)]
            let lens = style == "Lens"
            let wordFraction = phase - floor(phase)
            let wordDuration = wordTiming?.duration ?? cueDuration / Double(max(1, words.count))
            let settle = reduceMotion ? 0 : exp(-wordFraction * (lens ? 8 : wordDuration / 0.065))
            let before = index > 0 ? words[index - 1] : previous.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
            let after = index + 1 < words.count ? words[index + 1] : next.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let mainSize = min(size.width * 0.16, size.height * 0.27)
            VStack(spacing: size.height * 0.018) {
                Text(before.isEmpty ? " " : before).foregroundStyle(tint.opacity(0.54))
                ZStack {
                    if settle > 0.075 {
                        ForEach(1...3, id: \.self) { step in
                            Text(word).font(.system(size: mainSize, weight: .black))
                                .foregroundStyle(tint.opacity(settle * (0.18 - Double(step) * 0.035)))
                                .offset(y: -mainSize * settle * 0.12 * Double(step))
                                .accessibilityHidden(true)
                        }
                    }
                    renderedText(word, size: mainSize, weight: .black)
                        .scaleEffect(1 - settle * 0.13)
                        .blur(radius: lens ? settle * 1.5 : 0)
                }
                Text(after.isEmpty ? " " : after)
                    .foregroundStyle(lens && !after.isEmpty ? Color.black : Color.white)
                    .padding(.horizontal, 4)
                    .background(lens && !after.isEmpty ? tint : .clear)
            }
            .font(.system(size: mainSize * 0.38, weight: .heavy))
            .lineLimit(1).minimumScaleFactor(0.3)
            .padding(.horizontal, size.width * 0.08)
            .rotation3DEffect(.degrees(lens && !reduceMotion ? -25 * settle : 0),
                              axis: (x: 1, y: 0, z: 0), perspective: 0.7)
            .offset(y: settle * size.height * 0.04)
        case "Terminal":
            let wordPosition = wordTiming?.position ?? fraction * Double(words.count)
            let count = reduceMotion ? words.count : min(words.count, Int(wordPosition) + 1)
            let typed = words.prefix(count).joined(separator: "·")
            VStack(spacing: size.height * 0.012) {
                Text(older.isEmpty ? " " : older.replacingOccurrences(of: " ", with: "·") + ";")
                    .opacity(0.36)
                Text(previous.isEmpty ? " " : previous.replacingOccurrences(of: " ", with: "·"))
                    .opacity(0.67)
                Text("// " + typed)
                    .font(.system(size: min(48, size.height * 0.078), weight: .heavy, design: .monospaced))
                    .accessibilityLabel(text)
            }
            .font(.system(size: min(30, size.height * 0.055), weight: .bold, design: .monospaced))
            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.45)
            .frame(width: size.width * 0.82)

        default:
            let font = min(82, size.width / 14, size.height * 0.086)
            let row = font + size.height * 0.064
            let progress = reduceMotion ? 1 : min(1, fraction * cueDuration / 0.24)
            let remaining = pow(1 - progress, 3)
            let lines = [older, previous, text, next]
            ZStack {
                ForEach(lines.indices, id: \.self) { slot in
                    let distance = Double(slot - 2) + remaining
                    let emphasis = max(0, 1 - abs(distance))
                    Text(lines[slot])
                        .font(.system(size: font, weight: .bold))
                        .foregroundStyle((background == "White" ? Color.black : .white)
                            .opacity(0.36 + 0.64 * emphasis))
                        .opacity(min(1, max(0, 2 - abs(distance))))
                        .lineLimit(1).minimumScaleFactor(0.45)
                        .frame(maxWidth: size.width * 0.86)
                        .offset(y: row * distance)
                        .accessibilityHidden(slot != 2)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    @ViewBuilder private func renderedText(_ string: String, size: CGFloat, weight: Font.Weight) -> some View {
        let text = Text(string).font(.system(size: size, weight: weight))
        if coverWords, let art = media.artwork {
            text.foregroundStyle(tint).overlay {
                Image(nsImage: art).resizable().scaledToFill().mask(text)
            }
        } else {
            text.foregroundStyle(tint)
        }
    }
}

private struct StarLyrics: View {
    let words: [String]
    let wordPosition: Double
    let wordDuration: Double
    let tint: Color
    let scatter: Double
    let artwork: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Layout {
        let points: [CGPoint]
        let diagonals: [(start: Int, end: Int)]
    }

    // Precompute several patterns so a phrase remains fixed while its stars appear.
    private static let layouts: [[Layout]] = (0..<16).map { variant in
        (0...18).map { count in
            guard count > 0 else { return Layout(points: [], diagonals: []) }
            if count == 1 { return Layout(points: [.zero], diagonals: []) }
            var seed = UInt32(variant + 1) &* 747796405 &+ UInt32(count)
            func random() -> CGFloat {
                seed = seed &* 1664525 &+ 1013904223
                return CGFloat(seed >> 8) / 16_777_216
            }
            let width = min(0.59, 0.13 + CGFloat(count) * 0.049)
            let height = min(0.29, 0.13 + CGFloat(count) * 0.016)
            // Assign one point per cell before shuffling nearby points into the lyric order.
            let columns = max(2, (count + 1) / 2)
            let points = (0..<count).map { index in
                let column = index / 2
                let x = (CGFloat(column) + (random() - 0.5) * 0.64) / CGFloat(columns - 1) - 0.5
                let row = index.isMultiple(of: 2) ? -0.5 : 0.5
                let y = row * (0.43 + 0.57 * random())
                return CGPoint(x: x * width, y: y * height)
            }
            var ordered = points
            for index in ordered.indices.dropLast() where random() < 0.56 {
                ordered.swapAt(index, index + 1)
            }
            let centerX = (ordered.map(\.x).min()! + ordered.map(\.x).max()!) / 2
            let centerY = (ordered.map(\.y).min()! + ordered.map(\.y).max()!) / 2
            let centered = ordered.map { CGPoint(x: $0.x - centerX, y: $0.y - centerY) }
            let diagonals: [(start: Int, end: Int)] = (3..<max(3, count)).compactMap { end in
                guard end.isMultiple(of: 2) || end == 3 else { return nil }
                let start = (max(0, end - 4)...(end - 2)).min { lhs, rhs in
                    let left = centered[lhs]
                    let right = centered[rhs]
                    let target = centered[end]
                    return hypot(left.x - target.x, left.y - target.y) < hypot(right.x - target.x, right.y - target.y)
                }!
                return (start, end)
            }
            return Layout(points: centered, diagonals: diagonals)
        }
    }
    private static let spark = Path { path in
        path.move(to: CGPoint(x: 0, y: -1))
        path.addQuadCurve(to: CGPoint(x: 1, y: 0), control: .zero)
        path.addQuadCurve(to: CGPoint(x: 0, y: 1), control: .zero)
        path.addQuadCurve(to: CGPoint(x: -1, y: 0), control: .zero)
        path.addQuadCurve(to: CGPoint(x: 0, y: -1), control: .zero)
        path.closeSubpath()
    }

    var body: some View {
        let activeWord = min(max(0, words.count - 1), Int(wordPosition))
        let firstWord = (activeWord / 18) * 18
        let visibleWords = words.dropFirst(firstWord).prefix(18)
        let count = visibleWords.count
        let phraseSeed = words.first?.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) } ?? 0
        let variant = (phraseSeed &+ firstWord / 18) & 15
        let layout = Self.layouts[variant][count]
        let active = activeWord - firstWord
        let phase = reduceMotion ? 1 : wordPosition - Double(activeWord)
        let age = phase * wordDuration
        let arrival = reduceMotion ? 1 : min(1, age / 0.14)
        let settle = 1 - pow(1 - arrival, 3)
        let spread = 0.69 + min(max(scatter, 0), 1) * 0.52
        Canvas { context, size in
            guard count > 0, size.width > 0, size.height > 0 else { return }
            let unit = min(size.width * 0.011, size.height * 0.019)
            let points = layout.points.map { point in
                CGPoint(x: size.width * (0.5 + point.x * spread),
                        y: size.height * (0.46 + point.y * spread))
            }
            let last = min(count - 1, active + 1)
            let draw = reduceMotion ? 1 : min(1, age / min(0.30, wordDuration * 0.8))
            let eased = 1 - pow(1 - draw, 3)
            var links = Path()
            for index in 1..<(last + 1) {
                let from = points[index - 1]
                let to = points[index]
                let reach = index == last && index > active ? eased : 1
                links.move(to: from)
                links.addLine(to: CGPoint(x: from.x + (to.x - from.x) * reach,
                                          y: from.y + (to.y - from.y) * reach))
            }
            for (start, end) in layout.diagonals where end <= active {
                links.move(to: points[start])
                links.addLine(to: points[end])
            }
            // Two strokes approximate a thin bloom without a full-canvas blur pass.
            context.stroke(links, with: .color(tint.opacity(0.12)), lineWidth: max(1.8, unit * 0.47))
            context.stroke(links, with: .color(tint.opacity(0.51)), lineWidth: max(0.5, unit * 0.13))
            for index in 0...last {
                let point = points[index]
                let current = index == active
                let arriving = index == last && index > active
                let visibility = arriving ? eased : 1
                var context = context
                context.opacity = visibility
                let previousEmphasis = !reduceMotion && index == active - 1 ? exp(-age / 0.22) : 0
                let radius = unit * (current ? 0.52 + 0.60 * settle : 0.49 + 0.36 * previousEmphasis)
                if current {
                    let ring = unit * (1.75 + 1.85 * settle)
                    let circle = CGRect(x: point.x - ring, y: point.y - ring, width: ring * 2, height: ring * 2)
                    let outline = Path(ellipseIn: circle)
                    context.stroke(outline, with: .color(tint.opacity(0.21)), lineWidth: max(1.4, unit * 0.38))
                    context.stroke(outline, with: .color(tint.opacity(0.78 - phase * 0.33)), lineWidth: max(0.6, unit * 0.14))
                }
                let glow = CGRect(x: point.x - radius * 3, y: point.y - radius * 3, width: radius * 6, height: radius * 6)
                context.fill(Path(ellipseIn: glow), with: .radialGradient(
                    Gradient(colors: [tint.opacity(current ? 0.58 : 0.3), .clear]), center: point, startRadius: 0, endRadius: radius * 3))
                for horizontal in [true, false] {
                    let length = radius * (current ? 5 + 11 * settle : 2.7)
                    let start = CGPoint(x: point.x - (horizontal ? length : 0), y: point.y - (horizontal ? 0 : length))
                    let end = CGPoint(x: point.x + (horizontal ? length : 0), y: point.y + (horizontal ? 0 : length))
                    var ray = Path()
                    ray.move(to: start)
                    ray.addLine(to: end)
                    context.stroke(ray, with: .linearGradient(
                        Gradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: tint.opacity(current ? 0.16 : 0.12), location: 0.34),
                            .init(color: tint.opacity(current ? 0.84 : 0.44), location: 0.5),
                            .init(color: tint.opacity(current ? 0.16 : 0.12), location: 0.66),
                            .init(color: .clear, location: 1)
                        ]),
                        startPoint: start, endPoint: end), lineWidth: current ? 1.15 : 0.7)
                }
                let transform = CGAffineTransform(a: radius, b: 0, c: 0, d: radius, tx: point.x, ty: point.y)
                context.fill(Self.spark.applying(transform), with: .color(tint))
                let fontSize = unit * (current ? 2.0 + 2.5 * settle : 1.48 + 6.5 * previousEmphasis)
                let text = Text(visibleWords[firstWord + index]).font(.system(size: fontSize, weight: .black))
                    .foregroundStyle(tint.opacity(current ? 0.22 + 0.78 * settle : 0.60 + 0.25 * previousEmphasis))
                let labelPoint = CGPoint(x: point.x, y: point.y + unit * (current ? 2.7 : 1.3 + previousEmphasis))
                if let artwork, current {
                    context.drawLayer { masked in
                        masked.clipToLayer { mask in mask.draw(mask.resolve(text), at: labelPoint, anchor: .top) }
                        let artRect = CGRect(x: point.x - fontSize * 4, y: labelPoint.y - fontSize * 2,
                                             width: fontSize * 8, height: fontSize * 8)
                        masked.draw(masked.resolve(Image(nsImage: artwork)), in: artRect)
                    }
                } else {
                    context.draw(context.resolve(text), at: labelPoint, anchor: .top)
                }
            }
        }
    }
}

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

private struct ArtworkFlowBackdrop: View {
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

struct LockPreview: View {
    @ObservedObject var media: MediaModel
    let onCover: () -> Void
    let dismiss: () -> Void
    @AppStorage("lockRecord") private var record = true
    @AppStorage("lockGlass") private var glass = "Liquid"

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.overlay {
                    if let image = media.artwork {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .blur(radius: 55)
                            .clipped()
                            .overlay(.black.opacity(0.51))
                    } else {
                        LinearGradient(colors: [.indigo.opacity(0.65), .black], startPoint: .top, endPoint: .bottom)
                    }
                }
                VStack(spacing: 13) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(spacing: -12) {
                            Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                                .font(.system(size: 21, weight: .semibold))
                            Text(context.date.formatted(.dateTime.hour().minute()))
                                .font(.system(size: min(122, geometry.size.height * 0.14), weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer(minLength: 5)
                    if record {
                        LockRecord(media: media, size: min(233, geometry.size.height * 0.29))
                    }
                    VStack(spacing: 11) {
                        HStack(spacing: 11) {
                            OverlayArtwork(artwork: media.artwork, size: 49)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2, perform: onCover)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Show lyrics")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { onCover() }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(media.track?.title ?? "Nothing Playing").font(.headline).lineLimit(1)
                                Text(media.track?.artist ?? "Spotify or Music").font(.subheadline)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                        }
                        if media.track != nil { OverlayProgress(media: media) }
                        OverlayControls(media: media, size: 18)
                    }
                    .padding(17)
                    .frame(width: min(378, geometry.size.width * 0.78))
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 24)
                        if glass == "Dark" {
                            shape.fill(.black.opacity(0.77))
                        } else if glass == "Frosted" {
                            shape.fill(.regularMaterial)
                        } else {
                            shape.fill(.ultraThinMaterial)
                                .overlay(shape.strokeBorder(.white.opacity(0.27), lineWidth: 1))
                        }
                    }
                    Spacer(minLength: 12)
                }
                .padding(.top, geometry.size.height * 0.08)
                .padding(.bottom, 14)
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

struct LockSessionCard: View {
    @ObservedObject var media: MediaModel
    let lyrics: Bool
    @AppStorage("lockRecord") private var record = true
    @AppStorage("lockGlass") private var glass = "Liquid"

    var body: some View {
        Group {
            if lyrics && !media.lyrics.isEmpty {
                LyricsSurface(media: media, fullscreen: false)
            } else {
                VStack(spacing: 8) {
                    if record { LockRecord(media: media, size: 78) }
                    if let track = media.track {
                        HStack(spacing: 10) {
                            if !record { OverlayArtwork(artwork: media.artwork, size: 44) }
                            VStack(alignment: record ? .center : .leading, spacing: 3) {
                                Text(track.title).font(.headline).lineLimit(1)
                                Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        OverlayProgress(media: media, interactive: false)
                    }
                    if lyrics {
                        Text(media.lyricsMessage ?? (media.track == nil ? "Play a track to see lyrics." : "No synchronized lyrics available."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if glass == "Dark" { Color.black.opacity(0.84) }
                    else if glass == "Frosted" { Rectangle().fill(.regularMaterial) }
                    else { Rectangle().fill(.ultraThinMaterial) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.18)))
        .allowsHitTesting(false)
    }
}

private struct LockRecord: View {
    @ObservedObject var media: MediaModel
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: media.track?.isPlaying != true || reduceMotion)) { _ in
            OverlayRecord(artwork: media.artwork, size: size)
                .rotationEffect(.degrees(reduceMotion ? 0 : media.position * 20))
        }
    }
}
