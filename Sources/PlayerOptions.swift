import Foundation

enum RepeatMode: String, Sendable {
    case off = "Off", all = "All", one = "One"

    // Spotify can only turn repeat on or off through Apple Events.
    func next(for source: MediaSource) -> RepeatMode {
        switch self {
        case .off: return .all
        case .all: return source == .music ? .one : .off
        case .one: return .off
        }
    }
}

enum PlayerOptionChange: Sendable {
    case volume(Int)
    case shuffle(Bool)
    case repeats(RepeatMode)
}

struct PlayerOptions: Equatable, Sendable {
    var volume: Int
    var shuffle: Bool
    var repeats: RepeatMode

    func applying(_ change: PlayerOptionChange) -> PlayerOptions {
        var result = self
        switch change {
        case .volume(let value): result.volume = min(100, max(0, value))
        case .shuffle(let value): result.shuffle = value
        case .repeats(let value): result.repeats = value
        }
        return result
    }
}

// Rejects readings that overlap a change, so controls never jump back to an older value.
struct OptionChanges {
    private(set) var revision = 0
    private var active = 0

    mutating func begin() {
        revision += 1
        active += 1
    }

    mutating func finish() {
        revision += 1
        active = max(0, active - 1)
    }

    func accepts(_ reading: Int) -> Bool { active == 0 && reading == revision }
}
