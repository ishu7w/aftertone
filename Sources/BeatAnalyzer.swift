import Foundation

struct Beat: Equatable {
    enum Kind { case kick, snare }
    var kind: Kind
    // How hard the drum was hit compared with the loudest recent ones, from 0 to 1.
    var strength: Float
    // The music came back after a quieter part.
    var drop = false
    // The usual time between beats, so light can fade in step with the song.
    var spacing = 0.5
}

// Reports a sudden rise above the recent level. Waits a few milliseconds for the top of the rise,
// because the strength is only known there.
struct OnsetDetector {
    let ratio: Float
    let floor: Float
    // Rises below this share of the loudest recent one are something else leaking in.
    let gate: Float
    private(set) var level: Float = 0
    private var baseline: Float = 0
    private var peak: Float = 0
    private var armed = true
    private var pending: Float?

    init(ratio: Float, floor: Float, gate: Float) {
        self.ratio = ratio
        self.floor = floor
        self.gate = gate
    }

    // The scale lowers the floor for quiet players, so turning Spotify down does not turn the light off.
    mutating func ingest(_ rms: Float, interval: Float, scale: Float = 1) -> Float? {
        let floor = floor * scale
        let before = level
        level += (rms - level) * (1 - exp(-interval / (rms > level ? 0.009 : 0.045)))
        baseline += (rms - baseline) * (1 - exp(-interval / 0.24))
        peak = max(level, peak * exp(-interval / 6))
        if level < max(floor * 0.6, baseline * 1.15) { armed = true }
        if armed, pending == nil, level > max(floor, baseline * ratio) {
            armed = false
            pending = 0
        }
        guard let waited = pending else { return nil }
        let share = level / max(peak, floor)
        guard level <= before || share > 0.75 || waited > 0.015 else {
            pending = waited + interval
            return nil
        }
        pending = nil
        return share >= gate ? min(1, share / 0.75) : nil
    }
}

// Listens to the bass and to the crack of the snare separately, so the two can light differently and
// drums still register under loud vocals and guitars. The full range is a fallback for music without drums.
struct BeatAnalyzer {
    struct Reading {
        var beats: [Beat] = []
        // The loudness compared with the loudest recent part. Sent a few times a second.
        var level: Float?
    }

    private let rate: Double
    private let bassSmoothing: Float
    private let midSmoothing: Float
    private let highSmoothing: Float
    private var low: Float = 0
    private var lower: Float = 0
    private var mid: Float = 0
    private var high: Float = 0
    private var bass = BeatAnalyzer.bassDetector
    private var crack = BeatAnalyzer.crackDetector
    private var full = BeatAnalyzer.fullDetector
    private var tempo = Tempo()
    private var lastSample: Double?
    private var started = 0.0
    private var lastKick = -Double.infinity
    private var lastSnare = -Double.infinity
    private var lastDrop = -Double.infinity
    private var lastLevel = -Double.infinity
    private var recent: Float = 0
    private var usual: Float = 0
    private var loudest: Float = 0
    private static let hop = 256
    private static let silence: Float = 0.004
    private static var bassDetector: OnsetDetector { OnsetDetector(ratio: 1.4, floor: 0.016, gate: 0.34) }
    private static var crackDetector: OnsetDetector { OnsetDetector(ratio: 1.42, floor: 0.012, gate: 0.6) }
    private static var fullDetector: OnsetDetector { OnsetDetector(ratio: 1.48, floor: 0.016, gate: 0.4) }

    init(sampleRate: Double) {
        rate = max(8000, sampleRate)
        func smoothing(_ frequency: Double) -> Float { Float(1 - exp(-2 * Double.pi * frequency / max(8000, sampleRate))) }
        bassSmoothing = smoothing(130)
        midSmoothing = smoothing(2400)
        highSmoothing = smoothing(7000)
    }

    var hears: Bool { recent >= Self.silence }
    // Even the quietest recording is not made of zeros alone.
    private(set) var heardAnything = false

    mutating func process(_ samples: UnsafePointer<Float>, frames: Int, channels: Int, at time: Double) -> Reading {
        var reading = Reading()
        guard frames > 0, channels > 0 else { return reading }
        if lastSample.map({ time - $0 > 0.4 }) ?? true { restart(at: time) }
        lastSample = time
        var frame = 0
        while frame < frames {
            let end = min(frames, frame + Self.hop)
            var bassSum: Float = 0
            var crackSum: Float = 0
            var fullSum: Float = 0
            for index in frame..<end {
                var value = samples[index * channels]
                if channels > 1 { value = (value + samples[index * channels + 1]) * 0.5 }
                low += (value - low) * bassSmoothing
                lower += (low - lower) * bassSmoothing
                high += (value - high) * highSmoothing
                mid += (high - mid) * midSmoothing
                let band = high - mid
                bassSum += lower * lower
                crackSum += band * band
                fullSum += value * value
            }
            guard bassSum.isFinite, crackSum.isFinite, fullSum.isFinite else {
                low = 0; lower = 0; mid = 0; high = 0
                return reading
            }
            if fullSum > 0 { heardAnything = true }
            let count = Float(end - frame)
            step(bass: sqrt(bassSum / count), crack: sqrt(crackSum / count), full: sqrt(fullSum / count),
                 interval: Float(Double(end - frame) / rate), at: time - Double(frames - end) / rate, into: &reading)
            frame = end
        }
        return reading
    }

    private mutating func restart(at time: Double) {
        bass = Self.bassDetector
        crack = Self.crackDetector
        full = Self.fullDetector
        tempo = Tempo()
        started = time - 0.01
        recent = 0
        usual = 0
        loudest = 0
    }

    private mutating func step(bass bassLevel: Float, crack crackLevel: Float, full fullLevel: Float,
                               interval: Float, at time: Double, into reading: inout Reading) {
        recent += (fullLevel - recent) * (1 - exp(-interval / 0.16))
        // A plain average at first, then the last few seconds.
        usual += (fullLevel - usual) * max(1 - exp(-interval / 4), interval / Float(max(0.01, time - started)))
        loudest = max(recent, loudest * exp(-interval / 25))
        let scale = min(1, max(0.08, loudest / 0.2))
        let thump = bass.ingest(bassLevel, interval: interval, scale: scale)
        let snap = crack.ingest(crackLevel, interval: interval, scale: scale)
        let rise = full.ingest(fullLevel, interval: interval, scale: scale)

        if let snap, time - lastSnare >= 0.18 {
            lastSnare = time
            tempo.hit(at: time)
            reading.beats.append(Beat(kind: .snare, strength: snap, spacing: tempo.spacing))
        }
        // The full range speaks only when neither drum has for a while.
        let quiet = time - max(lastKick, lastSnare) > 1.2
        if let strength = thump ?? (quiet ? rise : nil), time - lastKick >= 0.18 {
            lastKick = time
            tempo.hit(at: time)
            // The first seconds have nothing to compare with.
            let drop = time - started > 4 && time - lastDrop > 6 && recent > usual * 1.45
            if drop { lastDrop = time }
            reading.beats.append(Beat(kind: .kick, strength: strength, drop: drop, spacing: tempo.spacing))
        }
        if time - lastLevel >= 0.24 {
            lastLevel = time
            reading.level = hears ? min(1, recent / max(loudest, 0.02)) : 0
        }
    }
}

// Some apps keep the speakers open for hours without playing anything.
struct SilentSpell {
    private var began: Double?
    private(set) var long = false

    // Tells when a long silence begins, with true, and when it ends, with false.
    mutating func hear(_ sound: Bool, at time: Double) -> Bool? {
        if sound {
            began = nil
            guard long else { return nil }
            long = false
            return false
        }
        let start = began ?? time
        began = start
        guard !long, time - start >= 10 else { return nil }
        long = true
        return true
    }
}

// The usual time between drum hits. Halves and doubles are folded into one comfortable range.
struct Tempo {
    private var gaps: [Double] = []
    private var last: Double?
    private(set) var spacing = 0.5

    mutating func hit(at time: Double) {
        defer { last = time }
        guard let last else { return }
        var gap = time - last
        guard gap > 0.12, gap < 2.4 else { return }
        while gap < 0.36 { gap *= 2 }
        while gap > 0.8 { gap /= 2 }
        gaps.append(gap)
        if gaps.count > 9 { gaps.removeFirst() }
        spacing = gaps.sorted()[gaps.count / 2]
    }
}

// Keeps bright flashes to three in any second, the limit accessibility guidance sets for flashing light.
// Further beats still show, as a soft pulse.
struct FlashLimiter {
    static let soft: Float = 0.22
    private var flashes: [Double] = []

    mutating func limit(_ peak: Float, at time: Double) -> Float {
        guard peak > Self.soft else { return peak }
        // A flash can be planned ahead, so everything around its moment counts and not only what came before.
        flashes.removeAll { abs(time - $0) > 4 }
        let near = flashes.filter { abs(time - $0) < 1 }
        // A kick and a snare together are one flash, and so is one beat on two displays.
        if near.contains(where: { abs(time - $0) < 0.045 }) { return peak }
        guard near.count < 3 else { return Self.soft }
        flashes.append(time)
        return peak
    }
}
