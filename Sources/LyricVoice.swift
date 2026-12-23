import AppKit
import QuartzCore

// One row of words that light up as they are sung. Light runs through the row, and each word rises a little with it.
@MainActor
final class SungRow {
    let layer = CALayer()
    let width: CGFloat
    private let words: [Word]
    private let path: SmoothPath
    private let sweeps: Bool
    private let exact: Bool
    private let lift: CGFloat

    private struct Word {
        let layer: CALayer
        let bloom: CALayer
        let mask: CAGradientLayer
        // Where the row's own zero lies inside the mask's layer.
        let origin: CGFloat
        let start: Double
        let end: Double
    }

    // The part of a line that this row shows, as text and as the place where it begins.
    nonisolated static func text(_ line: LyricScore.Line, _ range: Range<Int>) -> (string: String, from: Int) {
        let from = line.words[range.lowerBound].range.location
        let length = NSMaxRange(line.words[range.upperBound - 1].range) - from
        return ((line.text as NSString).substring(with: NSRange(location: from, length: length)), from)
    }

    // Each word as it looks when sung, and the glow around it.
    nonisolated static func pictures(_ line: LyricScore.Line, _ range: Range<Int>, font: NSFont, ink: NSColor, tint: NSColor,
                                     scale: CGFloat, bloom: Bool = true) -> [(word: TextPicture.Order, halo: TextPicture.Order)] {
        let source = line.text as NSString
        return line.words[range].map { word in
            let text = source.substring(with: word.range)
            return (TextPicture.Order(text: text, font: font, color: ink.cgColor, scale: scale),
                    TextPicture.Order(text: text, font: font, color: tint.cgColor, scale: 0.5, blur: font.pointSize * (bloom ? 0.34 : 0.02)))
        }
    }

    init?(_ line: LyricScore.Line, _ range: Range<Int>, font: NSFont, ink: NSColor, tint: NSColor, scale: CGFloat,
          rest: Float, bloom: Bool = true, lift: CGFloat = 0.05) {
        let (string, from) = Self.text(line, range)
        let layout = TextPicture.line(string, font)
        let width = CGFloat(CTLineGetTypographicBounds(layout, nil, nil, nil))
        let size = font.pointSize
        // Guessed word times get a wide, soft edge that promises less.
        let edge = size * (line.exact ? 1.1 : 4)
        func place(_ location: Int) -> CGFloat { CGFloat(CTLineGetOffsetForStringIndex(layout, location - from, nil)) }

        var words: [Word] = []
        var times: [Double] = [], places: [Double] = []
        let pictures = Self.pictures(line, range, font: font, ink: ink, tint: tint, scale: scale, bloom: bloom)
        for (word, orders) in zip(line.words[range], pictures) {
            let starts = place(word.range.location), ends = place(NSMaxRange(word.range))
            guard let picture = TextPicture.draw(orders.word), let halo = TextPicture.draw(orders.halo) else { continue }
            let box = CALayer(), lit = CALayer(), dim = picture.layer(), bright = picture.layer(), glow = halo.layer()
            dim.opacity = rest
            lit.bounds.size = halo.size
            for part in [glow, bright] {
                part.position = CGPoint(x: halo.size.width / 2, y: halo.size.height / 2)
                if part !== glow || bloom { lit.addSublayer(part) }
            }
            glow.opacity = Self.afterglow
            let mask = CAGradientLayer()
            let solid = halo.size.width + edge
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.bounds.size = CGSize(width: solid + edge, height: halo.size.height)
            mask.anchorPoint = CGPoint(x: (solid + edge / 2) / (solid + edge), y: 0.5)
            mask.colors = [1, 1, 0.85, 0.5, 0.15, 0].map { CGColor(gray: 0, alpha: $0) }
            mask.locations = [0, solid, solid + edge * 0.25, solid + edge * 0.5, solid + edge * 0.75, solid + edge].map {
                NSNumber(value: $0 / (solid + edge))
            }
            mask.position = CGPoint(x: halo.size.width + edge, y: halo.size.height / 2)
            lit.mask = mask
            box.addSublayer(dim)
            box.addSublayer(lit)
            let left = min(starts, ends)
            box.position.x = left + picture.width / 2 - width / 2
            layer.addSublayer(box)
            words.append(Word(layer: box, bloom: glow, mask: mask, origin: (halo.size.width - picture.width) / 2 - left,
                              start: word.start, end: word.end))
            times.append(word.start)
            places.append(Double(starts))
        }
        guard let first = line.words[range].first, let last = line.words[range].last, !words.isEmpty else { return nil }
        // The light comes in from outside the row and leaves on the other side.
        times = [first.start - 0.24] + times + [max(last.end, last.start + 0.12)]
        places = [places[0] - Double(edge) * 0.5] + places + [Double(place(NSMaxRange(last.range)) + edge * 0.5)]
        path = SmoothPath(times, places)
        // Even a single word can run from right to left.
        sweeps = place(first.range.location) < place(NSMaxRange(last.range))
        exact = line.exact
        self.words = words
        self.width = width
        self.lift = size * lift
    }

    private static let afterglow: Float = 0.38

    // Where the light is over time, from the start of the row.
    var track: (times: [Double], values: [Double]) { path.samples() }

    func light(at time: Double, motion: LyricMotion) {
        let track = self.track
        for word in words {
            word.mask.removeAnimation(forKey: "sweep")
            word.layer.removeAnimation(forKey: "position.y")
            word.layer.removeAnimation(forKey: "swell")
            word.bloom.removeAnimation(forKey: "bloom")
            // Reduce Motion and right-to-left text light the whole line at once.
            guard motion.style != .reduced else { LyricMotion.set(word.layer, "position.y", CGFloat(0)); continue }
            if sweeps {
                // Once a word is fully lit, its mask waits there instead of traveling on.
                let full = word.mask.position.x
                motion.play(track.values.map { min(full, CGFloat($0) + word.origin) }, track.times, on: word.mask, "position.x", name: "sweep", from: -time)
            }
            let length = word.end - word.start
            let rise = min(0.8, max(0.3, length))
            word.layer.position.y = lift
            motion.play([0, lift], [word.start - 0.08, word.start + rise], on: word.layer, "position.y", from: -time, curve: .easeInEaseOut)
            // A held word swells and glows for as long as it is held.
            let held = min(1, max(0, (length - 0.6) / 0.9))
            if held > 0 {
                let peak = word.start + length * 0.55
                motion.play([1, 1 + 0.05 * held, 1], [word.start, peak, word.end + 0.35], on: word.layer, "transform.scale", name: "swell",
                            from: -time, curve: .easeInEaseOut)
            }
            motion.play([0.1, 0.62 + 0.38 * held, Double(Self.afterglow)], [word.start - 0.1, word.start + max(0.18, length * 0.5), word.end + 0.6],
                        on: word.bloom, "opacity", name: "bloom", from: -time, curve: .easeInEaseOut)
        }
    }

    // The words sink back when the next line takes over.
    func settle(_ duration: Double, motion: LyricMotion) {
        for word in words where word.layer.position.y != 0 { motion.ease(word.layer, "position.y", to: CGFloat(0), duration, curve: .easeInEaseOut) }
    }
}
