import AppKit
import SwiftUI

struct LyricsSurface: View {
    @ObservedObject var media: MediaModel
    var fullscreen: Bool
    var preview = false
    var dismiss: () -> Void = {}
    @AppStorage("lowPower") private var lowPower = false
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
                    TimelineView(.animation(minimumInterval: lowPower || reduceMotion ? 1.0 / 12 : 1.0 / 30, paused: reduceMotion)) { timeline in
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
                } else if style == "Lines" {
                    let timing = LineTiming(track: media.track, offset: offset, lowPower: lowPower,
                                            reduceMotion: reduceMotion, lines: media.lyrics)
                    currentCue(size: geometry.size)
                        .task(id: timing) { await followLines() }
                } else {
                    TimelineView(.animation(minimumInterval: lowPower || reduceMotion ? 1.0 / 12 : 1.0 / 30,
                                            paused: media.track?.isPlaying != true)) { _ in
                        currentCue(size: geometry.size)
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

    private struct LineTiming: Equatable {
        let track: MediaTrack?
        let offset: Double
        let lowPower: Bool
        let reduceMotion: Bool
        let lines: [LyricLine]
    }

    @StoredViewState private var cueTick = 0

    @ViewBuilder private func currentCue(size: CGSize) -> some View {
        let _ = cueTick
        let time = max(0, media.position + offset)
        let index = media.lyricIndex(at: time)
        if let index, !media.lyrics[index].text.isEmpty {
            lyric(index: index, time: time, size: size)
        } else if (index ?? -1) < media.lyrics.count - 1 {
            Image(systemName: "ellipsis")
                .foregroundStyle(tint.opacity(0.6))
                .font(.system(size: 32))
                .accessibilityLabel("Waiting for the next lyric")
        }
    }

    // Lines only move for 240 ms after each cue. A seek or a new sample reschedules this task.
    @MainActor private func followLines() async {
        while !Task.isCancelled, media.track?.isPlaying == true {
            let time = media.position + offset
            let index = media.lyricIndex(at: time)
            let next = (index ?? -1) + 1
            let delay: Double
            if !reduceMotion, let index, time - media.lyrics[index].time < 0.24 {
                delay = 1.0 / (lowPower ? 12 : 30)
            } else if next < media.lyrics.count {
                delay = media.lyrics[next].time - time
            } else {
                return
            }
            do { try await Task.sleep(for: .seconds(max(0.005, min(delay, 60)))) }
            catch { return }
            cueTick &+= 1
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
