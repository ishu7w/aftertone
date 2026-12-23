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

    // Glass drops circle the words on wide, square and tall screens. They never cross the middle.
    for size in [SIMD2<Float>(1470, 956), SIMD2(600, 600), SIMD2(900, 1440)] {
        for time in stride(from: 0.0, to: 6000, by: 9) {
            let drops = liquidDrops(size, time)
            for drop in [drops.0, drops.1, drops.2, drops.3, drops.4] {
                precondition((drop.x * drop.x + drop.y * drop.y).squareRoot() - drop.z > 0.35 && drop.z < 0.4)
            }
        }
    }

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
    print("Playback clock, lyric timing, song names, song timing, beat detection, flash limit, Island size, glass drop and album color checks passed.")
}
