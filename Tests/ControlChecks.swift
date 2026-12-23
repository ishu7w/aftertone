import AppKit

// The parts people press, point at and swipe.
@MainActor
func checkControls() async {
    // Every key on the lyrics screen does one thing, and Command changes songs instead of skipping.
    func key(_ code: UInt16, _ letter: String = "", command: Bool = false) -> LyricsScreen.Command? {
        LyricsScreen.command(code: code, letter: letter, command: command)
    }
    precondition(key(49, " ") == .play && key(123) == .skip(-5) && key(124) == .skip(5))
    precondition(key(123, command: true) == .previous && key(124, command: true) == .next)
    precondition(key(1, "s") == .style && key(1, "S") == .style && key(11, "b") == .background)
    precondition(key(24, "+") == .timing(0.1) && key(24, "=") == .timing(0.1) && key(27, "-") == .timing(-0.1))
    // Command-S, Command-B and letters without a meaning stay with the system.
    precondition(key(1, "s", command: true) == nil && key(49, " ", command: true) == nil && key(0, "a") == nil)
    let styles = Preferences.choices["lyricsStyle"]!
    precondition(LyricsScreen.following("Lines", in: styles) == "Big Words" && LyricsScreen.following("Terminal", in: styles) == "Lines")
    precondition(LyricsScreen.following("Unknown", in: styles) == "Lines")
    precondition(VisualStylePicker.lyricStyles.map(\.name) == styles)

    // The line under the pointer is the one a click plays. The dark parts around it are not a line.
    let song = LyricScore((0..<8).map { LyricLine(time: Double($0) * 4, text: "Line number \($0)", id: $0) }, duration: 40)
    for leading in [false, true] {
        let look = LyricLook(style: "Lines", size: CGSize(width: 1000, height: 640), scale: 1, leading: leading)
        let scene = LineScene(song, look)
        scene.show(.init(line: 3, word: 0), at: 12, motion: LyricMotion(style: .none))
        let x: CGFloat = leading ? 120 : 500
        precondition(scene.line(at: CGPoint(x: x, y: 320)) == 3)
        let found = stride(from: 630.0, through: 10, by: -4).compactMap { scene.line(at: CGPoint(x: x, y: $0)) }
        // From top to bottom the lines come in order, and hidden ones never answer.
        precondition(found == found.sorted() && Set(found) == Set(leading ? 0...7 : 2...5))
        precondition(scene.line(at: CGPoint(x: 990, y: 320)) == nil)
        // Pointing at a line sharpens it, and leaving it brings the old look back.
        func lights() -> [Float] { (scene.layer.sublayers ?? []).map(\.opacity) }
        let before = lights()
        scene.focus(on: 4, motion: LyricMotion(style: .none))
        precondition(lights() != before && lights().filter { $0 > 0.9 }.count == 2)
        scene.focus(on: nil, motion: LyricMotion(style: .none))
        precondition(lights() == before)
    }
    precondition(WordScene(song, LyricLook(style: "Big Words", size: CGSize(width: 900, height: 600))).line(at: CGPoint(x: 450, y: 300)) == nil)
    // The player leaves a resting mouse alone, but never under the pointer and never while VoiceOver reads it.
    let alone = LyricsScreen(), pointed = LyricsScreen(), read = LyricsScreen()
    pointed.overPlayer = true
    read.stays = true
    for screen in [alone, pointed, read] { screen.wake(); screen.choosing = true }
    try? await Task.sleep(for: .seconds(2.9))
    precondition(!alone.shown && !alone.choosing && pointed.shown && pointed.choosing && read.shown && read.choosing)
    alone.pointer(at: CGPoint(x: 5, y: 5))
    precondition(alone.shown)
    for screen in [alone, pointed, read] { screen.close() }

    // Even a very long line stays on the screen, and so does a single word without end.
    let endless = [(0..<40).map { ["never", "gonna", "run", "around", "and", "desert", "you", "tonight"][$0 % 8] }.joined(separator: " "),
                   String(repeating: "abcdefghi", count: 10)]
    for (text, leading) in [(endless[0], false), (endless[0], true), (endless[1], false)] {
        let look = LyricLook(style: "Lines", size: CGSize(width: leading ? 740 : 1280, height: 800), scale: 1, leading: leading)
        let scene = LineScene(LyricScore([LyricLine(time: 0, text: text, id: 0)], duration: 20), look)
        scene.show(.init(line: 0, word: 0), at: 0, motion: LyricMotion(style: .none))
        var box = CGRect.null
        func measure(_ layer: CALayer) {
            if layer.contents != nil { box = box.union(scene.layer.convert(layer.bounds, from: layer)) }
            layer.sublayers?.forEach(measure)
        }
        measure(scene.layer)
        precondition(CGRect(origin: .zero, size: look.size).insetBy(dx: -1, dy: 0).contains(box), "\(box)")
    }
    print("Lyrics keys, lines under the pointer, player over the lyrics and long lines checks passed.")
}
