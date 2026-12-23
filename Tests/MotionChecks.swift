import AppKit

@MainActor
func checkMotion() {
    // Small reading errors are smoothed. Time never runs backward and never jumps.
    var clock = PlaybackClock()
    clock.set(10, at: 100, playing: true)
    precondition(abs(clock.reading(at: 101) - 11) < 0.0001)
    var last = 0.0
    var worst = 0.0
    var seed: UInt64 = 7
    for step in 0..<2000 {
        let now = 101 + Double(step) * 0.01
        if step.isMultiple(of: 120) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = Double(seed >> 40) / Double(1 << 24) * 0.08 - 0.04
            precondition(!clock.observe(now - 90 + noise, at: now, playing: true))
        }
        let value = clock.reading(at: now)
        precondition(value >= last)
        last = value
        worst = max(worst, abs(value - (now - 90)))
    }
    precondition(worst < 0.04)
    // A real offset is corrected within half a second.
    clock.set(50, at: 200, playing: true)
    precondition(!clock.observe(50.2, at: 200, playing: true))
    precondition(abs(clock.reading(at: 200) - 50) < 0.0001 && abs(clock.reading(at: 200.5) - 50.7) < 0.0001)
    // Seeks and pauses apply at once.
    precondition(clock.observe(90, at: 201, playing: true) && clock.reading(at: 201) == 90)
    precondition(clock.observe(91, at: 202, playing: false) && clock.reading(at: 500) == 91)
    precondition(!clock.observe(91, at: 501, playing: false))

    // Without word times, long words get more time and a pause after the line is not sung through.
    func score(_ lines: [(Double, String)], duration: Double = 60) -> LyricScore {
        LyricScore(lines.enumerated().map { LyricLine(time: $1.0, text: $1.1, id: $0) }, duration: duration)
    }
    let sung = score([(4, "I remember you"), (16, "Hold on")])
    precondition(sung.lines[0].pause == .countdown && sung.lines[0].words.isEmpty)
    let words = sung.lines[1].words
    precondition(words.map(\.text) == ["I", "remember", "you"] && words[0].start == 4)
    precondition(words[1].end - words[1].start > words[0].end - words[0].start)
    precondition(words[2].start < 7 && !sung.lines[1].exact)
    // The long wait after the line becomes a break that counts down to the next one.
    precondition(sung.lines[2].pause == .countdown && sung.lines[2].end == 16)
    precondition(sung.lines[3].words.first?.start == 16)
    for (first, second) in zip(sung.lines, sung.lines.dropFirst()) { precondition(first.end <= second.start + 0.001) }
    // Words always follow each other, and a line that must hurry still ends in time.
    let hurried = score([(0, "Far too many words for such a very short line"), (1.2, "Next")])
    precondition(hurried.lines[0].words.allSatisfy { $0.start < 1.2 })
    precondition(zip(hurried.lines[0].words, hurried.lines[0].words.dropFirst()).allSatisfy { $0.start < $1.start })
    // Real word times are kept, and a translation at the same time does not hide the song.
    let timed = LyricScore([LyricLine(time: 0, text: "One two", id: 0, wordOffsets: [0, 0.4])], duration: 2)
    precondition(timed.lines[0].exact && timed.lines[0].words.map(\.start) == [0, 0.4])
    precondition(score([(0, "Hola mundo"), (0, "Hello world"), (3, "Fin")]).lines.map { $0.words.count }.prefix(2) == [2, 1])
    // Direction marks and spaces without a width are not words, and a line of them is a rest.
    let marked = score([(0, "\u{200F}Hold \u{200B} on\u{200B}"), (3, "\u{200B}"), (5, "Fin")])
    precondition(marked.lines.map(\.words.count).prefix(3) == [2, 0, 1] && marked.lines[1].isBreak)
    // Light runs through a row from left to right. Other scripts light up at once, even a single word.
    for (text, sweeps) in [("Hello", true), ("שלום", false), ("שלום עולם", false)] {
        let line = score([(0, text), (3, "Fin")]).lines[0]
        let row = SungRow(line, 0..<line.words.count, font: .boldSystemFont(ofSize: 40), ink: .white, tint: .red, scale: 1, rest: 0.4)!
        row.light(at: 0, motion: LyricMotion(style: .full))
        let masks = (row.layer.sublayers ?? []).flatMap { $0.sublayers ?? [] }.compactMap(\.mask)
        precondition(masks.count == line.words.count && masks.allSatisfy { ($0.animation(forKey: "sweep") != nil) == sweeps }, text)
    }
    // Looking up a moment agrees with the words, and the next change is always ahead.
    var time = 0.0
    while time < 20 {
        let place = sung.moment(at: time)
        if place.line >= 0, let word = sung.lines[place.line].words.indices.contains(place.word) ? sung.lines[place.line].words[place.word] : nil {
            precondition(word.start <= time + 0.001)
        }
        if let next = sung.next(after: place) { precondition(next.time > time) }
        time += 0.13
    }
    precondition(LyricScore([], duration: 0).lines.isEmpty)
    precondition(LyricScore.syllables(in: "remember") == 3 && LyricScore.syllables(in: "night") == 1)

    // The live line in the Island waits out long breaks, returns just before the voice and stays through short rests.
    let strip = score([(4, "First words"), (8, ""), (10, "After a rest"), (14, ""), (22, "After a break"), (26, "")], duration: 40)
    precondition(!strip.strip(at: 0).shown && abs(strip.strip(at: 0).change! - 3.5) < 0.001)
    precondition(strip.strip(at: 3.6).shown && strip.strip(at: 9).shown && strip.strip(at: 12).shown)
    precondition(abs(strip.strip(at: 9).change! - 13.5) < 0.001 && !strip.strip(at: 16).shown && strip.strip(at: 21.6).shown)
    precondition(!strip.strip(at: 30).shown && strip.strip(at: 30).change == nil)
    precondition(!LyricScore().strip(at: 5).shown && LyricScore().strip(at: 5).change == nil)
    // One width fits most lines. Longer ones glide without leaving a gap or running past their end.
    precondition(StripScene.width(for: LyricScore(), limit: 300) == 0)
    precondition(StripScene.width(for: score([(1, String(repeating: "Long ", count: 60))]), limit: 300) == 300)
    precondition(StripScene.width(for: strip, limit: 300) < 140)
    let places = StripScene.places(stride(from: -20.0, through: 520, by: 5).map { $0 }, row: 500, room: 300)
    precondition(places.first == 100 && places.last == -100 && zip(places, places.dropFirst()).allSatisfy { $0 >= $1 })

    // Light passes through every word on time and never turns back.
    let path = SmoothPath([0, 0.2, 1.4, 1.5, 3], [0, 40, 60, 160, 200])
    for (time, value) in zip(path.times, path.values) { precondition(abs(path.value(at: time) - value) < 0.0001) }
    let samples = path.samples(every: 0.01).values
    precondition(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 + 0.0001 } && path.value(at: -5) == 0 && path.value(at: 9) == 200)
    // The spring formula starts at the full distance, settles at zero and respects its starting speed.
    let spring = CASpringAnimation(perceptualDuration: 0.5, bounce: 0.2)
    precondition(abs(LyricMotion.remaining(0, of: spring) - 1) < 0.0001 && abs(LyricMotion.remaining(3, of: spring)) < 0.001)
    let calm = LyricMotion.remaining(0.05, of: spring)
    spring.initialVelocity = 6
    precondition(LyricMotion.remaining(0.05, of: spring) < calm)

    // Every word gets one star. A constellation holds at most 16, and a long break always ends it.
    let night = score([(1, "Hold me close tonight"), (4, "We were dancing under city lights with nowhere left to go"), (9, "And I remember"), (40, "Stay"),
                       (43, (0..<37).map { "word\($0)" }.joined(separator: " "))], duration: 90)
    let groups = StarGroups(night)
    let everyWord = night.lines.enumerated().flatMap { line, content in content.words.indices.map { [line, $0] } }
    precondition(groups.groups.flatMap { $0 }.map { [$0.line, $0.word] } == everyWord && groups.groups.allSatisfy { (1...StarGroups.most).contains($0.count) })
    for (number, group) in groups.groups.enumerated() {
        for (star, entry) in group.enumerated() {
            precondition(groups.place(LyricScore.Moment(line: entry.line, word: entry.word))! == (number, star))
        }
    }
    for (line, content) in night.lines.enumerated() where content.isBreak {
        precondition(!groups.groups.contains { $0.first!.line < line && $0.last!.line > line })
    }
    // The word that carries the line is the big one. Little words stay small.
    let weights = StarSize.of(night.lines.first { !$0.words.isEmpty }!.words)
    precondition(weights.last == .hero && weights.filter { $0 == .hero }.count == 1 && StarSize.of(night.lines.first { $0.words.count == 11 }!.words)[1] == .little)

    // Constellations repeat for the same words, stay on the screen, keep their stars apart and never become a straight chain.
    let screen = CGSize(width: 1512, height: 982), step = screen.width * 0.011
    func sky(_ count: Int, _ name: Int, spread: CGFloat, after last: StarSky? = nil) -> StarSky {
        let labels = (0..<count).map { index -> StarSky.Label in
            let size: StarSize = index % 5 == 4 ? .hero : (index.isMultiple(of: 2) ? .plain : .little)
            func box(_ height: CGFloat) -> CGSize { CGSize(width: step * height * CGFloat(1 + (index * 7 + name) % 4) * 0.6, height: step * height) }
            return StarSky.Label(sung: box(size.sung), rest: box(size.rest))
        }
        return StarSky.make(labels, in: screen, unit: step, spread: spread, seed: ["sky", "\(name)"], after: last)
    }
    func gap(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    func heading(_ a: CGPoint, _ b: CGPoint) -> Double { atan2(b.y - a.y, b.x - a.x) }
    precondition(sky(0, 1, spread: 1).points.isEmpty && sky(1, 1, spread: 1).points.count == 1)
    var turns: [Double] = [], onTop = 0, resting = 0
    var previous: StarSky?
    let safe = CGRect(origin: .zero, size: screen).insetBy(dx: screen.width * 0.05, dy: screen.height * 0.08)
    let began = ProcessInfo.processInfo.systemUptime
    for spread in [0, 0.35, 1] as [CGFloat] {
        for name in 0..<24 {
            let count = 2 + name % 15
            let one = sky(count, name, spread: spread, after: previous)
            precondition(one.points.count == count && one.boxes.count == count && one.points == sky(count, name, spread: spread, after: previous).points)
            precondition(one.points.allSatisfy(safe.contains))
            for line in one.extra { precondition(line.from >= 0 && line.from < line.to - 1 && line.to < count) }
            for first in 0..<count {
                for second in 0..<first {
                    precondition(gap(one.points[first], one.points[second]) > step * 2)
                    resting += 1
                    if one.boxes[first].intersects(one.boxes[second]) { onTop += 1 }
                }
            }
            for (a, (b, c)) in zip(one.points, zip(one.points.dropFirst(), one.points.dropFirst(2))) {
                turns.append(cos(heading(a, b) - heading(b, c)))
            }
            // A line never runs through the letters of a word that rests there.
            for star in 1..<count {
                for piece in one.pieces(from: star - 1, to: star, unit: step) {
                    for box in one.boxes[...star] {
                        let letters = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height * 0.78)
                        precondition(!StarSky.touches(letters, piece.a, piece.b))
                    }
                }
            }
            previous = one
        }
    }
    precondition(Double(onTop) < Double(resting) * 0.01, "\(onTop) of \(resting) resting words cover each other")
    precondition(Double(turns.filter { $0 > 0.9 }.count) < Double(turns.count) * 0.12, "too many stars in a row")
    precondition(ProcessInfo.processInfo.systemUptime - began < 20)
    let ready = Prepared { 6 * 7 }
    precondition(ready.value == 42 && ready.value == 42)
    // Words drawn ahead of time are the very ones a style then shows, so nothing is drawn while it waits.
    let verse = ["Somewhere the night still sings", "A little light across the sky and over every sleeping town below", "", "Follow", "Where the music goes"]
    let chorus = LyricScore(verse.enumerated().map { LyricLine(time: Double($0) * 5, text: $1, id: $0) }, duration: 30)
    func images(in layer: CALayer) -> [CGImage] {
        let own = layer.contents.map { [$0 as! CGImage] } ?? []
        return own + (layer.sublayers ?? []).flatMap { images(in: $0) }
    }
    for style in ["Lines", "Big Words", "Lens", "Island"] {
        var look = LyricLook(style: style, tint: .orange)
        look.size = style == "Island" ? CGSize(width: 300, height: 22) : CGSize(width: 900, height: 600)
        for line in [0, 1, 4] {
            let place = LyricScore.Moment(line: line, word: 0)
            let ahead = lyricPictures(chorus, look, near: place).compactMap { TextPicture.draw($0)?.image }
            let scene = makeLyricScene(chorus, look)
            scene.show(place, at: chorus.lines[line].start, motion: LyricMotion(style: .none))
            let shown = images(in: scene.layer)
            precondition(!shown.isEmpty && shown.allSatisfy { image in ahead.contains { $0 === image } }, style)
        }
    }

    // Word by word, only the next new picture is drawn ahead, and that is enough.
    for style in ["Big Words", "Lens"] {
        let look = LyricLook(style: style, size: CGSize(width: 900, height: 600)), scene = makeLyricScene(chorus, look)
        var place = LyricScore.Moment.before, ready = lyricPictures(chorus, look, near: place).compactMap { TextPicture.draw($0)?.image }
        while true {
            scene.show(place, at: 0, motion: LyricMotion(style: .none))
            precondition(images(in: scene.layer).allSatisfy { image in ready.contains { $0 === image } }, "\(style) \(place)")
            guard let next = chorus.next(after: place)?.moment else { break }
            ready += lyricPictures(chorus, look, near: next, stepping: true).compactMap { TextPicture.draw($0)?.image }
            place = next
        }
    }

    // One song under several names matches. Live and remixed versions stay separate.
    let same = ["Don't Stop", "Don’t Stop!", "Don't Stop - 2011 Remaster", "Don't Stop (Remastered 2009)", "Don't Stop - Radio Edit", "Don't Stop (feat. Someone)"]
    precondition(Set(same.map { LyricsClient.matchKey(LyricsClient.songName($0)) }).count == 1)
    precondition(LyricsClient.songName("Don't Stop - Live at Wembley") == "Don't Stop - Live at Wembley")
    precondition(LyricsClient.songName("Remastered") == "Remastered" && LyricsClient.matchKey("???") == "???")
    precondition(LyricsClient.songName("Kesariya (From \"Brahmastra\")") == "Kesariya")

    // Timing for one song leaves the others alone.
    let domain = "local.aftertone.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    SongTiming.save(0.3, for: "a", in: defaults)
    precondition(SongTiming.read("a", in: defaults) == 0.3 && SongTiming.read("b", in: defaults) == 0)
    SongTiming.save(9, for: "a", in: defaults)
    precondition(SongTiming.read("a", in: defaults) == 5)
    SongTiming.save(0, for: "a", in: defaults)
    precondition(SongTiming.read("a", in: defaults) == 0)

    // Kicks and snares are found under a loud mix and told apart. Steady sound and silence stay dark.
    func beats(kick: Float, snare: Float = 0, mix: Float, gain: Float = 1) -> [(time: Double, beat: Beat)] {
        var analyzer = BeatAnalyzer(sampleRate: 48000)
        var found: [(Double, Beat)] = []
        var noise: UInt64 = 3
        for buffer in 0..<375 {
            var samples = [Float](repeating: 0, count: 1024)
            for frame in 0..<512 {
                let t = Double(buffer * 512 + frame) / 48000
                let k = t.truncatingRemainder(dividingBy: 0.5)
                let s = (t + 0.25).truncatingRemainder(dividingBy: 0.5)
                noise = noise &* 6364136223846793005 &+ 1442695040888963407
                var value = Float(sin(2 * .pi * 60 * k) * exp(-k / 0.08)) * kick
                value += (Float(noise >> 40) / Float(1 << 23) - 1) * Float(exp(-s / 0.06)) * snare
                value += Float(sin(2 * .pi * 900 * t) + sin(2 * .pi * 2300 * t)) * mix
                samples[frame * 2] = value * gain
                samples[frame * 2 + 1] = value * gain
            }
            let time = Double(buffer + 1) * 512 / 48000
            let reading = samples.withUnsafeBufferPointer {
                analyzer.process($0.baseAddress!, frames: 512, channels: 2, at: time)
            }
            if let level = reading.level { precondition((0...1).contains(level)) }
            for beat in reading.beats {
                precondition((0...1).contains(beat.strength) && (0.36...0.8).contains(beat.spacing) && !beat.drop)
                found.append((time, beat))
            }
        }
        return found
    }
    // The last case is a player turned far down.
    for (mix, gain) in [(0, 1), (0.05, 1), (0.15, 1), (0.25, 1), (0.05, 0.12)] as [(Float, Float)] {
        let kicks = beats(kick: 0.35, mix: mix, gain: gain).filter { $0.beat.kind == .kick }
        precondition(kicks.count == 8, "\(kicks.count) of 8 kicks at \(mix)")
        // Each light starts within 30 ms of its kick.
        precondition(kicks.allSatisfy { $0.time.truncatingRemainder(dividingBy: 0.5) < 0.030 })
        precondition(abs(kicks.last!.beat.spacing - 0.5) < 0.02)
    }
    let both = beats(kick: 0.35, snare: 0.3, mix: 0.05)
    // The first moment after silence has nothing to compare with.
    let snares = both.filter { $0.beat.kind == .snare && $0.time > 0.5 }
    precondition(snares.count == 7, "\(snares.count) of 7 snares")
    precondition(snares.allSatisfy { ($0.time - 0.25).truncatingRemainder(dividingBy: 0.5) < 0.030 })
    precondition(both.filter { $0.beat.kind == .kick }.count == 8)
    precondition(beats(kick: 0, mix: 0.25).count <= 2)
    precondition(beats(kick: 0, mix: 0).isEmpty)

    // No second ever holds more than three bright flashes, however fast the drums are.
    var limiter = FlashLimiter()
    var bright: [Double] = []
    for step in 0..<80 {
        let at = Double(step) * 0.1
        if limiter.limit(1, at: at) > FlashLimiter.soft { bright.append(at) }
    }
    precondition(bright.count > 20 && bright.allSatisfy { start in bright.filter { $0 >= start && $0 < start + 0.999 }.count <= 3 })
    precondition(limiter.limit(0.1, at: 8.01) == 0.1)

    // The open Island always leaves room beside the notch, and grows only for what it shows.
    let player = IslandPlacement.openSize(page: .player, source: .spotify, big: false, notch: 208, top: 32)
    let browser = IslandPlacement.openSize(page: .player, source: .chrome, big: false, notch: 208, top: 32)
    precondition(player.width - 208 >= 170 && player.height > browser.height && player.height < 260)
    precondition(IslandPlacement.openSize(page: .timer, source: nil, big: true, notch: 0, top: 30).width == 430)

    // Covers give their real colors instead of an average, and gray covers stay neutral.
    func cover(_ left: NSColor, _ right: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 60, height: 60), flipped: false) { _ in
            left.setFill(); NSRect(x: 0, y: 0, width: 40, height: 60).fill()
            right.setFill(); NSRect(x: 40, y: 0, width: 20, height: 60).fill()
            return true
        }
    }
    let red = NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)
    let blue = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)
    let palette = albumPalette(cover(red, blue))!
    precondition(palette.primary.hueComponent < 0.05 || palette.primary.hueComponent > 0.95)
    precondition(abs(palette.companion.hueComponent - blue.usingColorSpace(.sRGB)!.hueComponent) < 0.05)
    let gray = albumPalette(cover(NSColor(white: 0.2, alpha: 1), NSColor(white: 0.7, alpha: 1)))!
    precondition(gray.primary.saturationComponent < 0.05 && gray.companion.saturationComponent < 0.05)
    precondition(albumPalette(nil) == nil)
    print("Playback clock, lyric timing, live line, light path, words drawn ahead, lyric patterns, constellations, song names, song timing, beat detection, flash limit, Island size and album color checks passed.")
}
