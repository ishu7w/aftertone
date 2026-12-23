import Foundation

// Follows a player's position between readings. Small reading errors are blended in, so lyrics never stutter.
struct PlaybackClock {
    private static let blend = 0.5
    private var position = 0.0
    private var time = 0.0
    private var correction = 0.0
    private var playing = false

    func reading(at now: Double) -> Double {
        guard playing else { return position }
        let elapsed = max(0, now - time)
        return position + elapsed + correction * min(1, elapsed / Self.blend)
    }

    mutating func set(_ position: Double, at time: Double, playing: Bool) {
        self.position = position
        self.time = time
        self.playing = playing
        correction = 0
    }

    // Returns true when the position jumped, such as after a seek or pause.
    mutating func observe(_ measured: Double, at time: Double, playing: Bool) -> Bool {
        let expected = reading(at: time)
        let error = measured - expected
        guard playing, self.playing, abs(error) < 0.35 else {
            let jumped = playing != self.playing || abs(error) > 0.01
            set(measured, at: time, playing: playing)
            return jumped
        }
        position = expected
        self.time = time
        // Errors this small are mostly reply delay, so trust the running clock more than one reading.
        correction = error * (abs(error) > 0.06 ? 1 : 0.3)
        return false
    }
}

// Online lyrics are often early or late by a fixed amount, so a correction belongs to one song.
enum SongTiming {
    static func label(_ seconds: Double) -> String {
        seconds.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) + " s"
    }

    static let key = "lyricsSongTiming"
    static let range = -5.0...5.0

    static func read(_ id: String, in defaults: UserDefaults = .standard) -> Double {
        guard let value = defaults.dictionary(forKey: key)?[id] as? Double, range.contains(value) else { return 0 }
        return value
    }

    static func save(_ value: Double, for id: String, in defaults: UserDefaults = .standard) {
        var saved = defaults.dictionary(forKey: key) ?? [:]
        let limited = min(range.upperBound, max(range.lowerBound, value))
        if abs(limited) < 0.01 { saved.removeValue(forKey: id) } else { saved[id] = limited }
        defaults.set(saved, forKey: key)
    }
}
