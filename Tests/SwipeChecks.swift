import Foundation

@MainActor
func checkSwipes() {
    typealias Step = SongSwipe.Step
    // Two fingers that move in steps and let go, with the glide macOS adds afterwards.
    func fingers(_ moves: [(Double, Double)], glide: [Double] = [], inverted: Bool = true) -> [Step] {
        let side = inverted ? 1.0 : -1
        return moves.enumerated().map { Step($0 == 0 ? .touch : .move, dx: $1.0 * side, dy: $1.1 * side, inverted: inverted) }
            + [Step(.lift, dx: 0, inverted: inverted)] + glide.map { Step(.glide, dx: $0 * side, inverted: inverted) }
    }
    func line(_ far: Double, _ count: Int = 10) -> [(Double, Double)] { Array(repeating: (far / Double(count), 0), count: count) }
    func changes(_ steps: [Step]) -> [Int] {
        var swipe = SongSwipe()
        return steps.compactMap { swipe.take($0) }
    }

    // Like turning a page: to the left is the next song, to the right the one before.
    precondition(changes(fingers(line(-60))) == [1] && changes(fingers(line(60))) == [-1])
    // The same hands do the same without natural scrolling.
    precondition(changes(fingers(line(-60), inverted: false)) == [1] && changes(fingers(line(60), inverted: false)) == [-1])
    // One song for each swipe, however long it is and however far it glides.
    precondition(changes(fingers(line(-900, 60), glide: Array(repeating: -40, count: 50))) == [1])
    // Too short, and nothing after a slow release or the start of the next touch.
    precondition(changes(fingers(line(-30)) + fingers(line(-30))).isEmpty)
    // A quick flick glides the rest of the way. A touch in passing does not.
    precondition(changes(fingers(line(-30, 3), glide: [-12, -10, -8, -6])) == [1])
    precondition(changes(fingers(line(-12, 3), glide: Array(repeating: -20, count: 20))).isEmpty)
    // Up and down does nothing, also when it turns sideways later or drifts a little.
    precondition(changes(fingers(Array(repeating: (0, 20), count: 20))).isEmpty)
    precondition(changes(fingers(Array(repeating: (-9, 10), count: 20), glide: [-60])).isEmpty)
    precondition(changes(fingers([(0, 12)] + line(-200))).isEmpty)
    // A sideways swipe may drift.
    precondition(changes(fingers(Array(repeating: (-10, 4), count: 8))) == [1])
    // Coming back in time takes the swipe back, and going on to the other side counts there. After a change, coming back does nothing.
    precondition(changes(fingers(line(-36) + line(36))).isEmpty && changes(fingers(line(-36) + line(90))) == [-1])
    precondition(changes(fingers(line(-60) + line(300))) == [1])
    precondition(changes(fingers(line(-60)) + fingers(line(-60)) + fingers(line(60))) == [1, 1, -1])
    // Movement without its beginning belongs to something else, such as the open Island.
    precondition(changes([Step(.move, dx: -80), Step(.glide, dx: -80), Step(.lift, dx: 0)]).isEmpty)
    precondition(changes([Step(.touch, dx: -20), Step(.other, dx: 0), Step(.move, dx: -80)]).isEmpty)

    // The row follows the fingers and is let go with them.
    var swipe = SongSwipe()
    _ = swipe.take(Step(.touch, dx: -4))
    precondition(swipe.way == 0)
    _ = swipe.take(Step(.move, dx: -18))
    precondition(abs(swipe.way + 0.5) < 0.001)
    _ = swipe.take(Step(.lift, dx: 0))
    precondition(swipe.way == 0)

    // A wheel turned to the right goes forward. Its notches come without a beginning or an end, and a fast turn is one swipe.
    func notches(_ dx: Double, dy: Double = 0, at times: [Double], inverted: Bool = false, precise: Bool = false) -> [Step] {
        times.map { Step(.wheel, dx: dx, dy: dy, inverted: inverted, precise: precise, time: $0) }
    }
    precondition(changes(notches(-1, at: [5])) == [1] && changes(notches(0.1, at: [5])) == [-1])
    precondition(changes(notches(1, at: [5], inverted: true)) == [1])
    precondition(changes(notches(-1, at: (0..<20).map { 5 + Double($0) * 0.1 })) == [1])
    precondition(changes(notches(-1, at: [5, 6, 7])) == [1, 1, 1])
    precondition(changes(notches(0, dy: -3, at: [5, 6]) + notches(-1, dy: -3, at: [7])).isEmpty)
    precondition(changes(notches(-10, at: [5, 5.05, 5.1, 5.15], precise: true)).isEmpty)
    precondition(changes(notches(-10, at: (0..<20).map { 5 + Double($0) * 0.05 }, precise: true)) == [1])

    // The display stays on for words that can be read, and for nothing else.
    func awake(asked: Bool = true, playing: Bool = true, locked: Bool = false, lyrics: Bool = true,
               window: Bool = false, desktop: Bool = false, card: Bool = false, glow: Bool = false) -> Bool {
        KeepAwake(asked: asked, playing: playing, locked: locked, hasLyrics: lyrics, lyricsWindow: window, desktopLyrics: desktop,
                  lockLyrics: card, lockGlow: glow).wanted
    }
    precondition(!awake() && awake(window: true) && awake(desktop: true))
    precondition(awake(lyrics: false, window: true) && !awake(lyrics: false, desktop: true))
    for place in [(true, false), (false, true)] {
        precondition(!awake(asked: false, window: place.0, desktop: place.1) && !awake(playing: false, window: place.0, desktop: place.1))
        // Behind the lock screen nobody sees them.
        precondition(!awake(locked: true, window: place.0, desktop: place.1))
    }
    precondition(awake(locked: true, card: true) && !awake(locked: true, lyrics: false, card: true))
    precondition(awake(locked: true, lyrics: false, glow: true) && !awake(playing: false, locked: true, card: true, glow: true))
    precondition(!awake(asked: false, locked: true, card: true, glow: true) && !awake(card: true, glow: true))

    // The switch travels in settings files. It is on for everyone who never touched it.
    let domain = "local.aftertone.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    var file = Preferences.File(defaults)
    precondition(file.flags["islandSwipe"] == true)
    file.flags["islandSwipe"] = false
    try! file.apply(to: defaults)
    precondition(Preferences.File(defaults).flags["islandSwipe"] == false)
    print("Song swipes, wheel notches, keeping the display on and the swipe setting checks passed.")
}
