import AppKit
import QuartzCore

struct LyricLook: Equatable {
    var style = "Lines"
    var size = CGSize.zero
    var scale: CGFloat = 2
    var tint = NSColor.white
    var ink = NSColor.white
    var scatter = 0.35
    // The album cover, when words are windows onto it.
    var cover: CGImage?
    var reduced = false
    var lowPower = false
}

@MainActor
protocol LyricScene: AnyObject {
    var layer: CALayer { get }
    // Movement begins this long before a word, so it arrives with the voice.
    var lead: Double { get }
    var followsWords: Bool { get }
    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion)
}

@MainActor
func makeLyricScene(_ score: LyricScore, _ look: LyricLook) -> LyricScene {
    switch look.style {
    case "Big Words", "Lens": WordScene(score, look)
    case "Stars": StarScene(score, look)
    case "Terminal": TerminalScene(score, look)
    default: LineScene(score, look)
    }
}

// MARK: Lines

// A column of lines. The current line is sharp and lit, and its neighbors rest softly out of focus.
@MainActor
final class LineScene: LyricScene {
    let layer = CALayer()
    let lead = 0.16
    let followsWords = false
    private let score: LyricScore
    private let look: LyricLook
    private let font: CGFloat
    private var items: [Int: Item] = [:]

    init(_ score: LyricScore, _ look: LyricLook) {
        self.score = score
        self.look = look
        font = min(82, look.size.width / 14, look.size.height * 0.086)
        layer.frame.size = look.size
        layer.masksToBounds = true
    }

    private final class Item {
        let layer = CALayer()
        var height: CGFloat = 0
        var soft: CALayer?
        var sharp: CALayer?
        var lit: CALayer?
        var rows: [Row] = []
        var dots: CountdownDots?
    }

    private struct Row {
        let mask: CAGradientLayer
        let width: CGFloat
        let words: [(start: Double, end: Double, from: CGFloat, to: CGFloat)]
        let sweeps: Bool
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        let active = moment.line
        let shown = max(0, active - 2)...max(0, min(score.lines.count - 1, active + 2))
        guard !score.lines.isEmpty else { return }
        for index in shown where items[index] == nil {
            guard let item = makeItem(index) else { continue }
            items[index] = item
            layer.addSublayer(item.layer)
            // New lines wait one step below their place, or appear in it after a jump.
            item.layer.position = CGPoint(x: look.size.width / 2, y: offset(of: index, from: active - 1))
            item.layer.opacity = 0
        }
        for (index, item) in items {
            let distance = index - active
            guard shown.contains(index) else {
                items[index] = nil
                motion.remove(item.layer, after: 0.3)
                continue
            }
            // Each line starts a little after the one above it, like a chain being pulled.
            let delay = 0.032 * Double(max(0, distance + 1))
            motion.spring(item.layer, "position.y", to: offset(of: index, from: active), 0.52, bounce: 0.06, delay: delay)
            motion.spring(item.layer, "transform.scale", to: distance == 0 ? 1 : 0.94, 0.52, delay: delay)
            let level: Float = switch distance { case 0: 1; case 1: 0.42; case -1: 0.30; case 2: 0.17; default: 0 }
            motion.fade(item.layer, to: level, 0.34, delay: distance > 0 ? delay : 0)
            if let sharp = item.sharp, let soft = item.soft, let lit = item.lit {
                motion.fade(sharp, to: distance == 0 ? (score.lines[index].exact ? 0.36 : 0.46) : 0, 0.3)
                motion.fade(soft, to: distance == 0 ? 0 : 1, 0.3)
                motion.fade(lit, to: distance == 0 ? 1 : 0, distance == 0 ? 0.12 : 0.34)
                if distance == 0 { light(item, index, at: time, motion: motion) }
            }
            if let dots = item.dots {
                if distance == 0 {
                    let line = score.lines[index]
                    dots.run(elapsed: time - line.start, length: line.end - line.start, motion: motion)
                } else { motion.fade(dots.layer, to: 0, 0.2) }
            }
        }
    }

    private func offset(of index: Int, from active: Int) -> CGFloat {
        let gap = look.size.height * 0.062
        var y = look.size.height / 2
        guard index != active else { return y }
        let step = index > active ? 1 : -1
        for line in stride(from: active, to: index, by: step) {
            y -= CGFloat(step) * (height(line) / 2 + gap + height(line + step) / 2)
        }
        return y
    }

    private func height(_ index: Int) -> CGFloat {
        guard score.lines.indices.contains(index) else { return font }
        if let item = items[index] { return item.height }
        return score.lines[index].isBreak ? font * 0.7 : font * 1.2 * CGFloat(split(score.lines[index]).rows.count)
    }

    // A long line becomes two balanced rows. Only then does the text shrink.
    private func split(_ line: LyricScore.Line) -> (rows: [Range<Int>], font: NSFont) {
        let limit = look.size.width * 0.86
        let full = NSFont.systemFont(ofSize: font, weight: .bold)
        let text = line.text as NSString
        func width(_ words: Range<Int>) -> CGFloat {
            let from = line.words[words.lowerBound].range.location
            return TextPicture.width(of: text.substring(with: NSRange(location: from, length: NSMaxRange(line.words[words.upperBound - 1].range) - from)), full)
        }
        let all = 0..<line.words.count
        var widest = width(all)
        guard widest > limit else { return ([all], full) }
        var rows = [all]
        for middle in all.dropFirst() {
            let candidate = [0..<middle, middle..<all.upperBound]
            let size = max(width(candidate[0]), width(candidate[1]))
            if size < widest { widest = size; rows = candidate }
        }
        return (rows, widest <= limit ? full : NSFont.systemFont(ofSize: max(font * 0.45, font * limit / widest), weight: .bold))
    }

    private func makeItem(_ index: Int) -> Item? {
        let line = score.lines[index]
        let item = Item()
        if line.isBreak {
            item.height = font * 0.7
            guard line.pause == .countdown else { return item }
            let dots = CountdownDots(size: font * 0.24, color: look.ink.cgColor)
            item.layer.addSublayer(dots.layer)
            item.dots = dots
            return item
        }
        let (ranges, font) = split(line)
        let row = font.pointSize * 1.2
        item.height = row * CGFloat(ranges.count)
        let sharp = CALayer(), soft = CALayer(), lit = CALayer()
        let text = line.text as NSString
        for (number, words) in ranges.enumerated() {
            let from = line.words[words.lowerBound].range.location
            let string = text.substring(with: NSRange(location: from, length: NSMaxRange(line.words[words.upperBound - 1].range) - from))
            guard let picture = TextPicture.draw(string, font, look.ink.cgColor, scale: look.scale),
                  let blurred = TextPicture.draw(string, font, look.ink.cgColor, scale: 1, blur: font.pointSize * 0.045),
                  let halo = TextPicture.draw(string, font, look.tint.cgColor, scale: 0.5, blur: font.pointSize * 0.34) else { return nil }
            let y = item.height / 2 - row * (CGFloat(number) + 0.5)
            let layout = TextPicture.line(string, font)
            func x(_ location: Int) -> CGFloat { CGFloat(CTLineGetOffsetForStringIndex(layout, location - from, nil)) }
            let timed = line.words[words].map { word in
                (start: word.start, end: word.end, from: x(word.range.location), to: x(NSMaxRange(word.range)))
            }
            let bright = picture.layer(), glow = halo.layer(), sweep = CALayer()
            sweep.bounds.size = halo.size
            for part in [glow, bright] {
                part.position = CGPoint(x: halo.size.width / 2, y: halo.size.height / 2)
                sweep.addSublayer(part)
            }
            glow.opacity = 0.5
            // Letters light up from the left. Guessed word times get a wide, soft edge that promises less.
            let edge = font.pointSize * (line.exact ? 0.9 : 4.5)
            let mask = CAGradientLayer()
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            let solid = halo.size.width + edge
            mask.bounds.size = CGSize(width: solid + edge, height: halo.size.height)
            mask.anchorPoint = CGPoint(x: (solid + edge / 2) / (solid + edge), y: 0.5)
            mask.colors = [1, 1, 0.72, 0.28, 0].map { CGColor(gray: 0, alpha: $0) }
            mask.locations = [0, solid, solid + edge * 0.3, solid + edge * 0.7, solid + edge].map { NSNumber(value: $0 / (solid + edge)) }
            mask.position = CGPoint(x: halo.size.width + edge, y: halo.size.height / 2)
            sweep.mask = mask
            for (layer, parent) in [(picture.layer(), sharp), (blurred.layer(), soft), (sweep, lit)] {
                layer.position.y = y
                parent.addSublayer(layer)
            }
            let forward = (timed.first?.from ?? 0) <= (timed.last?.from ?? 0)
            item.rows.append(Row(mask: mask, width: halo.size.width, words: timed.map { word in
                let inset = (halo.size.width - picture.width) / 2
                return (word.start, word.end, word.from + inset, word.to + inset)
            }, sweeps: forward))
        }
        sharp.opacity = 0
        lit.opacity = 0
        for layer in [soft, sharp, lit] { item.layer.addSublayer(layer) }
        (item.soft, item.sharp, item.lit) = (soft, sharp, lit)
        return item
    }

    private func light(_ item: Item, _ index: Int, at time: Double, motion: LyricMotion) {
        let edge = score.lines[index].exact ? font * 0.9 : font * 4.5
        for row in item.rows {
            row.mask.removeAnimation(forKey: "sweep")
            // Reduce Motion and right-to-left text light the whole line at once.
            guard motion.style != .reduced, !look.reduced, row.sweeps, let first = row.words.first, let last = row.words.last else { continue }
            let length = max(0.1, last.end - first.start)
            let sweep = CAKeyframeAnimation(keyPath: "position.x")
            sweep.values = row.words.map(\.from) + [last.to + edge / 2]
            sweep.keyTimes = row.words.map { NSNumber(value: min(1, max(0, ($0.start - first.start) / length))) } + [1]
            sweep.calculationMode = .linear
            sweep.duration = length
            sweep.beginTime = row.mask.convertTime(CACurrentMediaTime(), from: nil) + first.start - time
            sweep.fillMode = .backwards
            sweep.preferredFrameRateRange = motion.rate
            row.mask.add(sweep, forKey: "sweep")
        }
    }
}

// MARK: Big Words and Lens

// One word at a time. The next word grows into place while the last one lifts away.
@MainActor
final class WordScene: LyricScene {
    let layer = CALayer()
    let lead = 0.07
    let followsWords = true
    private let score: LyricScore
    private let look: LyricLook
    private let lens: Bool
    private let font: CGFloat
    private let small: CGFloat = 0.38
    private var words: [LyricScore.Moment: Int] = [:]
    private var order: [LyricScore.Moment] = []
    private var items: [Int: Item] = [:]
    private var dots: CountdownDots?

    init(_ score: LyricScore, _ look: LyricLook) {
        self.score = score
        self.look = look
        lens = look.style == "Lens"
        font = min(look.size.width * 0.16, look.size.height * 0.27)
        layer.frame.size = look.size
        layer.masksToBounds = true
        var depth = CATransform3DIdentity
        depth.m34 = -1 / max(400, look.size.height * 1.4)
        layer.sublayerTransform = depth
        for (line, content) in score.lines.enumerated() {
            for word in content.words.indices {
                words[.init(line: line, word: word)] = order.count
                order.append(.init(line: line, word: word))
            }
        }
    }

    private final class Item {
        let layer = CALayer()
        let body = CALayer()
        let main: CALayer
        let plain: CALayer
        let chip = CALayer()
        let fit: CGFloat
        let rest: CGFloat
        init(main: CALayer, plain: CALayer, fit: CGFloat, rest: CGFloat) {
            (self.main, self.plain, self.fit, self.rest) = (main, plain, fit, rest)
        }
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        let line = score.lines.indices.contains(moment.line) ? score.lines[moment.line] : nil
        if let line, line.pause == .countdown {
            if dots == nil {
                let dots = CountdownDots(size: font * 0.14, color: look.tint.cgColor)
                dots.layer.position = CGPoint(x: look.size.width / 2, y: look.size.height / 2)
                layer.addSublayer(dots.layer)
                self.dots = dots
            }
            dots?.run(elapsed: time - line.start, length: line.end - line.start, motion: motion)
        } else if let dots {
            dots.leave(motion)
            self.dots = nil
        }
        let current = words[moment]
        var slots: [Int: Int] = [:]
        if let current {
            slots[current] = 0
            if current > 0, order[current - 1].line >= moment.line - 1 { slots[current - 1] = -1 }
            if current + 1 < order.count, order[current + 1].line <= moment.line + 1 { slots[current + 1] = 1 }
        }
        let length = current.map { word(at: $0).end - word(at: $0).start } ?? 0.4
        // Quick words need quick movement. Slow ones can swing a little.
        let pace = min(0.46, max(0.2, length * 1.1))
        for (index, item) in items where slots[index] == nil {
            items[index] = nil
            place(item, 2 * (index < (current ?? .max) ? -1 : 1), pace, length, motion)
            motion.remove(item.layer, after: min(0.24, pace))
        }
        for (index, slot) in slots {
            if items[index] == nil {
                guard let item = makeItem(word(at: index).text) else { continue }
                items[index] = item
                layer.addSublayer(item.layer)
                place(item, slot + 1, 0, 0, LyricMotion(style: .none))
                item.layer.opacity = 0
            }
            place(items[index]!, slot, pace, length, motion)
        }
    }

    private func word(at index: Int) -> LyricScore.Word { score.lines[order[index].line].words[order[index].word] }

    private func place(_ item: Item, _ slot: Int, _ pace: Double, _ length: Double, _ motion: LyricMotion) {
        let now = slot == 0
        let reach = font * 0.83 + look.size.height * 0.02
        let y = look.size.height / 2 - reach * (slot == 0 ? 0 : (abs(slot) == 1 ? 1 : 1.45)) * CGFloat(slot.signum())
        let bounce: CGFloat = now && pace > 0.3 ? 0.18 : 0
        item.layer.zPosition = now ? 1 : 0
        LyricMotion.set(item.layer, "position.x", look.size.width / 2)
        motion.spring(item.layer, "position.y", to: y, pace, bounce: bounce)
        motion.spring(item.layer, "transform.scale", to: now ? item.fit : item.rest, pace, bounce: bounce)
        if lens { motion.spring(item.body, "transform.rotation.x", to: Double(slot.signum()) * 0.62, pace, bounce: bounce) }
        let level: Float = switch slot { case 0: 1; case -1: 0.5; case 1: lens ? 1 : 0.8; default: 0 }
        motion.fade(item.layer, to: level, min(0.2, max(0.08, pace * 0.6)))
        motion.fade(item.main, to: slot > 0 ? 0 : 1, 0.14)
        motion.fade(item.plain, to: slot > 0 ? 1 : 0, 0.14)
        motion.fade(item.chip, to: slot > 0 && lens ? 1 : 0, 0.16)
        // A held word keeps growing slowly until the next one.
        item.body.removeAnimation(forKey: "breath")
        if now, motion.style == .full, length > 0.45 {
            let breath = CABasicAnimation(keyPath: "transform.scale")
            breath.fromValue = 1
            breath.toValue = 1.045
            breath.duration = length
            breath.fillMode = .forwards
            breath.isRemovedOnCompletion = false
            breath.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            item.body.add(breath, forKey: "breath")
        }
    }

    private func makeItem(_ text: String) -> Item? {
        let face = NSFont.systemFont(ofSize: font, weight: .black)
        guard let picture = TextPicture.draw(text, face, look.cover == nil ? look.tint.cgColor : .white, scale: look.scale),
              let plain = TextPicture.draw(text, face, lens ? .black : look.ink.cgColor, scale: look.scale * 0.5) else { return nil }
        let fit = min(1, look.size.width * 0.84 / picture.width)
        let main = coverFilled(picture, look.cover)
        let item = Item(main: main, plain: plain.layer(), fit: fit, rest: min(small, look.size.width * 0.5 / picture.width))
        item.chip.bounds.size = CGSize(width: picture.width + font * 0.34, height: picture.height * 1.02)
        item.chip.backgroundColor = look.tint.cgColor
        item.chip.cornerRadius = font * 0.10
        for part in [item.chip, item.plain, item.main] { item.body.addSublayer(part) }
        item.layer.addSublayer(item.body)
        return item
    }
}

// Turns letters into windows onto the album cover.
@MainActor
func coverFilled(_ picture: TextPicture, _ cover: CGImage?) -> CALayer {
    let letters = picture.layer()
    guard let cover else { return letters }
    let art = CALayer()
    art.bounds.size = picture.size
    art.contents = cover
    art.contentsGravity = .resizeAspectFill
    letters.position = CGPoint(x: picture.size.width / 2, y: picture.size.height / 2)
    art.mask = letters
    return art
}

// MARK: Terminal

// Types each word as it is sung, one letter at a time, behind a blinking cursor.
@MainActor
final class TerminalScene: LyricScene {
    let layer = CALayer()
    let lead = 0.03
    let followsWords = false
    private let score: LyricScore
    private let look: LyricLook
    private let large: CGFloat
    private let small: CGFloat
    private var rows: [Int: Item] = [:]
    private let cursor = CALayer()
    private var dots: CountdownDots?

    private struct Item {
        let layer: CALayer
        let mask: CALayer
        let scale: CGFloat
        let advance: CGFloat
        let origin: CGFloat
        let size: CGSize
    }

    init(_ score: LyricScore, _ look: LyricLook) {
        self.score = score
        self.look = look
        large = min(48, look.size.height * 0.078)
        small = min(30, look.size.height * 0.055)
        layer.frame.size = look.size
        layer.masksToBounds = true
        cursor.backgroundColor = look.tint.cgColor
        cursor.anchorPoint = CGPoint(x: 0, y: 0.5)
        cursor.opacity = 0
        layer.addSublayer(cursor)
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        guard score.lines.indices.contains(moment.line) else { return motion.fade(cursor, to: 0) }
        let line = score.lines[moment.line]
        if line.pause == .countdown {
            if dots == nil {
                let dots = CountdownDots(size: large * 0.42, color: look.tint.cgColor)
                dots.layer.position = CGPoint(x: look.size.width / 2, y: look.size.height / 2 - large * 0.6)
                layer.addSublayer(dots.layer)
                self.dots = dots
            }
            dots?.run(elapsed: time - line.start, length: line.end - line.start, motion: motion)
        } else if let dots {
            dots.leave(motion)
            self.dots = nil
        }
        let sung = score.lines.indices.prefix(moment.line + 1).suffix(6).filter { !score.lines[$0].isBreak }
        let current = line.isBreak ? nil : moment.line
        let shown = Array(sung.suffix(3))
        for (index, item) in rows where !shown.contains(index) {
            rows[index] = nil
            motion.spring(item.layer, "position.y", to: look.size.height / 2 + large * 3.4, 0.4)
            motion.remove(item.layer, after: 0.25)
        }
        for index in shown {
            let slot = shown.count - 1 - shown.firstIndex(of: index)! + (current == nil ? 1 : 0)
            let fresh = rows[index] == nil
            if fresh, let item = makeItem(score.lines[index]) {
                rows[index] = item
                layer.addSublayer(item.layer)
                item.layer.position = CGPoint(x: look.size.width / 2, y: look.size.height / 2 - large * 1.4)
                item.layer.opacity = 0
            }
            guard let item = rows[index] else { continue }
            let y = look.size.height / 2 + (slot == 0 ? -large * 0.6 : large * 0.55 + small * 1.5 * CGFloat(slot - 1))
            motion.spring(item.layer, "position.y", to: y, 0.36)
            motion.spring(item.layer, "transform.scale", to: item.scale * (slot == 0 ? 1 : small / large), 0.36)
            motion.fade(item.layer, to: slot == 0 ? 1 : (slot == 1 ? 0.62 : 0.3), slot == 0 ? 0.05 : 0.25)
            if index == current { type(item, line, at: time, motion: motion) }
            else {
                item.mask.removeAnimation(forKey: "type")
            }
        }
        if current == nil { motion.fade(cursor, to: 0) }
    }

    private func makeItem(_ line: LyricScore.Line) -> Item? {
        let font = NSFont.monospacedSystemFont(ofSize: large, weight: .heavy)
        let text = "// " + line.words.map(\.text).joined(separator: "·")
        guard let picture = TextPicture.draw(text, font, look.tint.cgColor, scale: look.scale) else { return nil }
        let layer = picture.layer()
        let mask = CALayer()
        mask.backgroundColor = .black
        mask.anchorPoint = .zero
        mask.bounds.size = picture.size
        layer.mask = mask
        return Item(layer: layer, mask: mask, scale: min(1, look.size.width * 0.84 / picture.width),
                    advance: picture.width / CGFloat(max(1, text.count)), origin: (picture.size.width - picture.width) / 2, size: picture.size)
    }

    private func type(_ item: Item, _ line: LyricScore.Line, at time: Double, motion: LyricMotion) {
        // One step per letter: the time it lands and how many letters are then visible.
        var steps: [(time: Double, letters: Int)] = [(line.start, 3)]
        var letters = 3
        for (index, word) in line.words.enumerated() {
            if index > 0 { letters += 1 }
            let count = word.text.count
            let each = min(0.045, max(0.008, (word.end - word.start) * 0.7 / Double(count)))
            for letter in 0..<count {
                letters += 1
                steps.append((word.start + each * Double(letter), letters))
            }
        }
        let length = max(0.1, steps.last!.time - line.start + 0.02)
        let begin = item.mask.convertTime(CACurrentMediaTime(), from: nil) + line.start - time
        let full = item.origin + CGFloat(letters) * item.advance
        let left = look.size.width / 2 + (item.origin - item.size.width / 2) * item.scale
        LyricMotion.set(cursor, "bounds.size.height", large * 1.04 * item.scale)
        LyricMotion.set(cursor, "bounds.size.width", large * 0.55 * item.scale)
        LyricMotion.set(cursor, "position.y", look.size.height / 2 - large * 0.6)
        LyricMotion.set(cursor, "position.x", left + CGFloat(letters) * item.advance * item.scale + large * 0.1)
        LyricMotion.set(cursor, "opacity", Float(0.85))
        item.mask.removeAnimation(forKey: "type")
        guard !look.reduced else { return }
        func typed(_ key: String, _ values: [CGFloat]) -> CAKeyframeAnimation {
            let type = CAKeyframeAnimation(keyPath: key)
            type.calculationMode = .discrete
            type.values = values
            type.keyTimes = steps.map { NSNumber(value: min(1, ($0.time - line.start) / length)) } + [1]
            type.duration = length
            type.beginTime = begin
            type.fillMode = .backwards
            return type
        }
        item.mask.add(typed("bounds.size.width", steps.map { item.origin + CGFloat($0.letters) * item.advance }), forKey: "type")
        cursor.add(typed("position.x", steps.map { left + CGFloat($0.letters) * item.advance * item.scale + large * 0.1 }), forKey: "type")
        _ = full
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.calculationMode = .discrete
        blink.values = [0.85, 0]
        blink.keyTimes = [0, 0.5, 1]
        blink.duration = 0.9
        blink.repeatCount = .infinity
        blink.beginTime = begin + length
        cursor.add(blink, forKey: "blink")
    }
}
