import AppKit

// The card on the lock screen.
@MainActor
func checkLock() async {
    func light(_ color: SIMD3<Double>) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.x) + 0.7152 * linear(color.y) + 0.0722 * linear(color.z)
    }
    // White words stay readable on every color, even with a white wallpaper shining through, and each glass keeps its own look.
    for step in 0..<125 {
        let color = SIMD3(Double(step % 5), Double(step / 5 % 5), Double(step / 25)) / 4
        let seen = [LockGlass.liquid, .frosted, .dark].map { light($0.toned(color) * $0.solid + (1 - $0.solid)) }
        precondition(seen.allSatisfy { 1.05 / ($0 + 0.05) > 5 }, "White words are hard to read on \(color)")
        precondition(seen[2] < seen[0] * 0.5 && seen[2] < seen[1] * 0.5, "Dark is not dark on \(color)")
    }
    let blue = LockGlass.liquid.toned(SIMD3(0.1, 0.2, 0.9)), matte = LockGlass.frosted.toned(SIMD3(0.1, 0.2, 0.9))
    precondition(blue.z > blue.x * 3 && matte.z - matte.x < (blue.z - blue.x) * 0.6)

    // The card has the colors of the cover, and a calm gray without one.
    func middle(_ picture: CGImage?) -> NSColor? {
        picture.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: 32, y: 32)?.inRGB }
    }
    let cover = NSImage(size: NSSize(width: 80, height: 80), flipped: false) { NSColor.systemRed.setFill(); $0.fill(); return true }
    let red = middle(await LockGlass.liquid.picture(of: cover)), gray = middle(await LockGlass.liquid.picture(of: nil))
    precondition(red != nil && red!.redComponent > red!.greenComponent + 0.2)
    precondition(gray != nil && gray!.saturationComponent < 0.05 && gray!.brightnessComponent < 0.45)

    // Between two songs the words keep their place. A song without words gets the card with the record.
    precondition(LockSessionCard.sings(false, lines: true, message: nil))
    precondition(LockSessionCard.sings(true, lines: false, message: MediaModel.searchingLyricsMessage))
    precondition(!LockSessionCard.sings(false, lines: false, message: MediaModel.searchingLyricsMessage))
    for message in [nil, MediaModel.missingLyricsMessage, MediaModel.failedLyricsMessage] {
        precondition(!LockSessionCard.sings(true, lines: false, message: message))
    }

    // The card fits on every display, below the clock and above the name of the user.
    for size in [CGSize(width: 1280, height: 800), CGSize(width: 1512, height: 982), CGSize(width: 3840, height: 2160), CGSize(width: 1080, height: 1920)] {
        let screen = CGRect(origin: CGPoint(x: -200, y: 90), size: size)
        for lyrics in [false, true] {
            let card = LockSessionCard.frame(in: screen, lyrics: lyrics)
            precondition(screen.contains(card) && card.midX == screen.midX && card.width >= 390)
            precondition(card.minY > screen.minY + size.height * 0.15 && card.maxY < screen.minY + size.height * 0.6)
        }
    }

    // The times under the bar change right after a new second begins.
    for position in [0, 0.4, 12.999, 61.02, 3599.5] {
        let next = position + SongLineView.untilNextSecond(position)
        precondition(next.rounded(.down) == position.rounded(.down) + 1 && next - next.rounded(.down) < 0.05)
    }
    print("Lock screen glass, colors, words, place and time checks passed.")
}
