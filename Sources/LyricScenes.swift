import AppKit
import QuartzCore

struct LyricLook: Equatable {
    var style = "Lines"
    var size = CGSize.zero
    var scale: CGFloat = 2
    var tint = NSColor.white
    var ink = NSColor.white
    var scatter = 0.35
    // Lines start at the left edge, beside the album cover.
    var leading = false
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
    // The line under a point, for scenes where a click can choose one.
    func line(at point: CGPoint) -> Int?
    func focus(on line: Int?, motion: LyricMotion)
}

extension LyricScene {
    func line(at point: CGPoint) -> Int? { nil }
    func focus(on line: Int?, motion: LyricMotion) {}
}

@MainActor
func makeLyricScene(_ score: LyricScore, _ look: LyricLook, sky: StarScene.Opening? = nil) -> LyricScene {
    switch look.style {
    case "Big Words", "Lens": WordScene(score, look)
    case "Stars": StarScene(score, look, opening: sky)
    case "Terminal": TerminalScene(score, look)
    case "Island": StripScene(score, look)
    default: LineScene(score, look)
    }
}

// The pictures a scene needs around one place in the song, or only the new ones when it moves there step by step.
func lyricPictures(_ score: LyricScore, _ look: LyricLook, near place: LyricScore.Moment, stepping: Bool = false) -> [TextPicture.Order] {
    switch look.style {
    case "Big Words", "Lens": WordScene.pictures(score, look, near: place, stepping: stepping)
    case "Island": StripScene.pictures(score, look, near: place)
    case "Stars", "Terminal": []
    default: LineScene.pictures(score, look, near: place)
    }
}

// MARK: Lines

// A column of lines. The current line is sharp and lit, and its neighbors rest softly out of focus.
@MainActor
final class LineScene: LyricScene {
    let layer = CALayer()
    let lead = 0.2
    let followsWords = false
    private let score: LyricScore
    private let look: LyricLook
    private let font: CGFloat
    private var items: [Int: Item] = [:]
    private var settings: [Int: Setting] = [:]
    private var active = 0
    // The line under the pointer.
    private var focused: Int?

    init(_ score: LyricScore, _ look: LyricLook) {
        self.score = score
        self.look = look
        font = Self.font(look)
        layer.frame.size = look.size
        layer.masksToBounds = true
    }

    private final class Item {
        let layer = CALayer()
        // Out of focus while the line waits.
        let soft = CALayer()
        // Sharp on a faint plate while the pointer is over it. Only drawn when that happens.
        let clear = CALayer()
        // The words themselves, only drawn for the line that is next.
        let voice = CALayer()
        var rows: [SungRow] = []
        var height: CGFloat = 0
        var width: CGFloat = 0
        var dots: CountdownDots?
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        let active = moment.line
        guard !score.lines.isEmpty else { return }
        self.active = active
        // The lines move on, so another one may be under the pointer now.
        focused = nil
        let shown = Self.shown(score, look, around: active)
        // Quick lines move quickly. Slow ones take their time.
        let room = score.lines.indices.contains(active) ? score.lines[active].end - score.lines[active].start : 2
        let pace = min(0.68, max(0.36, room * 0.42))
        for index in shown where items[index] == nil {
            guard let item = makeItem(index) else { continue }
            items[index] = item
            layer.addSublayer(item.layer)
            // New lines wait one step below their place, or appear in it after a jump.
            item.layer.position = CGPoint(x: look.leading ? look.size.width * Self.edge : look.size.width / 2, y: offset(of: index, from: active - 1))
            item.layer.opacity = 0
            LyricMotion.set(item.layer, "transform.scale", resting)
        }
        for (index, item) in items {
            let distance = index - active
            guard shown.contains(index) else {
                items[index] = nil
                motion.remove(item.layer, after: 0.3)
                continue
            }
            // Each line starts a little after the one above it, like a chain being pulled.
            let delay = pace * 0.075 * Double(max(0, distance + 1))
            motion.spring(item.layer, "position.y", to: offset(of: index, from: active), pace, delay: delay)
            motion.spring(item.layer, "transform.scale", to: distance == 0 ? 1 : resting, pace * 1.1, delay: delay)
            motion.fade(item.layer, to: level(distance), pace * 0.7, delay: distance > 0 ? delay : 0)
            if item.clear.superlayer != nil { motion.fade(item.clear, to: 0, 0.2) }
            if let dots = item.dots {
                if distance == 0 {
                    let line = score.lines[index]
                    dots.run(elapsed: time - line.start, length: line.end - line.start, motion: motion)
                } else { motion.fade(dots.layer, to: 0, 0.2) }
            }
            guard !score.lines[index].isBreak else { continue }
            // Draw the next line ahead of time, so nothing has to wait for it when it starts.
            if item.rows.isEmpty, distance == 0 || distance == 1 { addVoice(to: item, index) }
            motion.fade(item.voice, to: distance == 0 ? 1 : 0, pace * 0.62)
            motion.fade(item.soft, to: distance == 0 ? 0 : 1, pace * 0.62)
            if distance == 0 { item.rows.forEach { $0.light(at: time, motion: motion) } }
            else { item.rows.forEach { $0.settle(pace, motion: motion) } }
        }
    }

    // How bright a line is, by its distance from the one being sung.
    private func level(_ distance: Int) -> Float {
        guard look.leading else {
            switch distance { case 0: return 1; case 1: return 0.42; case -1: return 0.28; case 2: return 0.17; default: return 0 }
        }
        return distance == 0 ? 1 : max(0.05, (distance > 0 ? 0.62 : 0.50) - 0.13 * Float(abs(distance) - 1))
    }

    // MARK: Pointer

    func line(at point: CGPoint) -> Int? {
        let gap = gap / 2
        return items.first { index, item in
            guard !score.lines[index].isBreak, level(index - active) > 0 else { return false }
            let middle = (item.layer.presentation() ?? item.layer).position
            let left = look.leading ? middle.x : middle.x - item.width / 2
            return CGRect(x: left, y: middle.y - item.height / 2, width: item.width, height: item.height)
                .insetBy(dx: -font * 0.4, dy: -gap).contains(point)
        }?.key
    }

    func focus(on line: Int?, motion: LyricMotion) {
        guard line != focused else { return }
        let old = focused
        focused = line
        for index in [old, line].compactMap({ $0 }) where index != active {
            guard let item = items[index] else { continue }
            let on = index == line, time = on ? 0.14 : 0.26
            if on, item.clear.superlayer == nil { addClear(to: item, index) }
            motion.fade(item.clear, to: on ? 1 : 0, time)
            motion.fade(item.soft, to: on ? 0 : 1, time)
            motion.fade(item.layer, to: on ? 0.96 : level(index - active), time)
        }
    }

    private func addClear(to item: Item, _ index: Int) {
        let line = score.lines[index], setting = setting(index), font = setting.font
        let plate = CALayer()
        plate.backgroundColor = look.ink.withAlphaComponent(0.11).cgColor
        plate.bounds = CGRect(x: 0, y: 0, width: item.width + font.pointSize * 0.8, height: item.height + font.pointSize * 0.34)
        plate.cornerRadius = font.pointSize * 0.30
        plate.cornerCurve = .continuous
        plate.position.x = look.leading ? item.width / 2 : 0
        item.clear.addSublayer(plate)
        for (number, words) in setting.rows.enumerated() {
            let order = TextPicture.Order(text: SungRow.text(line, words).string, font: font,
                                          color: look.ink.withAlphaComponent(0.92).cgColor, scale: look.scale)
            guard let picture = TextPicture.draw(order) else { continue }
            let words = picture.layer()
            words.position.y = item.height / 2 - font.pointSize * 1.2 * (CGFloat(number) + 0.5)
            if look.leading { words.position.x = picture.width / 2 }
            item.clear.addSublayer(words)
        }
        item.clear.opacity = 0
        item.layer.insertSublayer(item.clear, at: 0)
    }

    nonisolated private static func font(_ look: LyricLook) -> CGFloat {
        look.leading ? min(60, look.size.width / 15, look.size.height * 0.050) : min(82, look.size.width / 14, look.size.height * 0.086)
    }

    // Smaller lines beside a cover leave room for more of them.
    nonisolated private static func shown(_ score: LyricScore, _ look: LyricLook, around active: Int) -> ClosedRange<Int> {
        let reach = look.leading ? 4 : 2
        return max(0, active - reach)...max(0, min(score.lines.count - 1, active + reach))
    }

    nonisolated static func pictures(_ score: LyricScore, _ look: LyricLook, near place: LyricScore.Moment) -> [TextPicture.Order] {
        shown(score, look, around: place.line).filter { score.lines.indices.contains($0) && !score.lines[$0].isBreak }.flatMap { index in
            let line = score.lines[index], setting = set(line, look)
            let soft = setting.rows.map { softOrder(line, $0, setting.font, look) }
            guard index == place.line || index == place.line + 1 else { return soft }
            return soft + setting.rows.flatMap { words in
                SungRow.pictures(line, words, font: setting.font, ink: look.ink, tint: look.tint, scale: look.scale).flatMap { [$0.word, $0.halo] }
            }
        }
    }

    // A waiting line, out of focus.
    nonisolated private static func softOrder(_ line: LyricScore.Line, _ words: Range<Int>, _ font: NSFont, _ look: LyricLook) -> TextPicture.Order {
        TextPicture.Order(text: SungRow.text(line, words).string, font: font, color: look.ink.cgColor, scale: 1, blur: font.pointSize * 0.045)
    }

    private var resting: CGFloat { look.leading ? 0.96 : 0.93 }

    // Lines beside a cover start a little inside the stage, so their light is not cut off.
    nonisolated static let edge: CGFloat = 0.03

    private var gap: CGFloat { look.size.height * (look.leading ? 0.026 : 0.062) }

    private func offset(of index: Int, from active: Int) -> CGFloat {
        let gap = gap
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
        return score.lines[index].isBreak ? font * 0.7 : setting(index).height
    }

    // How a line is set: its rows, the width of each and its letters.
    private struct Setting {
        let rows: [Range<Int>]
        let widths: [CGFloat]
        let font: NSFont
        var row: CGFloat { font.pointSize * 1.2 }
        var height: CGFloat { row * CGFloat(rows.count) }
    }

    private func setting(_ index: Int) -> Setting {
        if let known = settings[index] { return known }
        let made = Self.set(score.lines[index], look)
        settings[index] = made
        return made
    }

    // A long line becomes two balanced rows. Then the text shrinks, and a line that is still too long gets more rows.
    nonisolated private static func set(_ line: LyricScore.Line, _ look: LyricLook) -> Setting {
        let limit = look.size.width * (look.leading ? 0.84 : 0.86), font = font(look), smallest: CGFloat = 0.45
        let full = NSFont.systemFont(ofSize: font, weight: .bold), all = 0..<line.words.count
        // One layout of the whole line answers every question about its parts.
        let (text, from) = SungRow.text(line, all), layout = TextPicture.line(text, full)
        let starts = line.words.map { CTLineGetOffsetForStringIndex(layout, $0.range.location - from, nil) }
        let ends = line.words.map { CTLineGetOffsetForStringIndex(layout, NSMaxRange($0.range) - from, nil) }
        // The last word is not always the one on the right.
        func width(_ words: Range<Int>) -> CGFloat {
            var left = CGFloat.infinity, right = -CGFloat.infinity
            for word in words {
                left = min(left, starts[word], ends[word])
                right = max(right, starts[word], ends[word])
            }
            return max(0, right - left)
        }
        func widest(_ rows: [Range<Int>]) -> CGFloat { rows.map(width).max() ?? 0 }
        func wrapped(_ room: CGFloat) -> [Range<Int>] {
            all.reduce(into: []) { rows, word in
                if let last = rows.last, width(last.lowerBound..<word + 1) <= room { rows[rows.count - 1] = last.lowerBound..<word + 1 }
                else { rows.append(word..<word + 1) }
            }
        }
        var rows = [all]
        if width(all) > limit {
            rows = all.dropFirst().map { [0..<$0, $0..<all.upperBound] }.min { widest($0) < widest($1) } ?? rows
            if widest(rows) > limit / smallest {
                var room = limit / smallest
                rows = wrapped(room)
                // A little less room with as many rows makes them more even.
                while room > limit {
                    room *= 0.95
                    let next = wrapped(room)
                    guard next.count == rows.count else { break }
                    rows = next
                }
            }
        }
        let fit = limit / max(1, widest(rows)), letters = fit < 1 ? NSFont.systemFont(ofSize: font * fit, weight: .bold) : full
        return Setting(rows: rows, widths: rows.map { width($0) * min(1, fit) }, font: letters)
    }

    private func makeItem(_ index: Int) -> Item? {
        let line = score.lines[index]
        let item = Item()
        if line.isBreak {
            item.height = font * 0.7
            guard line.pause == .countdown else { return item }
            let dots = CountdownDots(size: font * 0.24, color: look.ink.cgColor)
            if look.leading { dots.layer.position.x = font * 0.8 }
            item.layer.addSublayer(dots.layer)
            item.dots = dots
            return item
        }
        let setting = setting(index)
        item.height = setting.height
        item.width = setting.widths.max() ?? 0
        for (number, words) in setting.rows.enumerated() {
            guard let blurred = TextPicture.draw(Self.softOrder(line, words, setting.font, look)) else { return nil }
            let picture = blurred.layer()
            picture.position.y = item.height / 2 - setting.row * (CGFloat(number) + 0.5)
            if look.leading { picture.position.x = blurred.width / 2 }
            item.soft.addSublayer(picture)
        }
        item.voice.opacity = 0
        item.layer.addSublayer(item.soft)
        item.layer.addSublayer(item.voice)
        return item
    }

    private func addVoice(to item: Item, _ index: Int) {
        let line = score.lines[index], setting = setting(index)
        for (number, words) in setting.rows.enumerated() {
            guard let row = SungRow(line, words, font: setting.font, ink: look.ink, tint: look.tint, scale: look.scale,
                                    rest: line.exact ? 0.36 : 0.44) else { continue }
            row.layer.position.y = item.height / 2 - setting.row * (CGFloat(number) + 0.5)
            if look.leading { row.layer.position.x = row.width / 2 }
            item.voice.addSublayer(row.layer)
            item.rows.append(row)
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
        font = Self.font(look)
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
        // The lens over the next word.
        let box = CALayer()
        var tall: CGFloat = 0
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
        let length = current.map { index in
            // The next word can wait longer than this one is sung.
            let next = index + 1 < order.count ? word(at: index + 1).start : word(at: index).end
            return max(0.08, min(next, word(at: index).start + 4) - word(at: index).start)
        } ?? 0.4
        // Quick words need quick movement. Slow ones glide.
        let pace = min(0.58, max(0.24, length * 1.2))
        for (index, item) in items where slots[index] == nil {
            items[index] = nil
            place(item, 2 * (index < (current ?? .max) ? -1 : 1), pace, length, motion)
            motion.remove(item.layer, after: min(0.3, pace))
        }
        for (index, slot) in slots {
            if items[index] == nil {
                guard let item = makeItem(word(at: index).text) else { continue }
                items[index] = item
                layer.addSublayer(item.layer)
                place(item, slot + 1, 0, 0, LyricMotion(style: .none))
                item.layer.opacity = 0
                // The lens unfolds over the word as it comes in.
                if motion.style == .full { item.box.bounds.size.height = 0 }
            }
            place(items[index]!, slot, pace, length, motion)
        }
    }

    private func word(at index: Int) -> LyricScore.Word { score.lines[order[index].line].words[order[index].word] }

    private func place(_ item: Item, _ slot: Int, _ pace: Double, _ length: Double, _ motion: LyricMotion) {
        let now = slot == 0
        let reach = font * 0.83 + look.size.height * 0.02
        let y = look.size.height / 2 - reach * (slot == 0 ? 0 : (abs(slot) == 1 ? 1 : 1.45)) * CGFloat(slot.signum())
        let bounce: CGFloat = now && pace > 0.34 ? 0.12 : 0
        item.layer.zPosition = now ? 1 : 0
        LyricMotion.set(item.layer, "position.x", look.size.width / 2)
        motion.spring(item.layer, "position.y", to: y, pace, bounce: bounce)
        motion.spring(item.layer, "transform.scale", to: now ? item.fit : item.rest, pace, bounce: bounce)
        // Words roll past like the face of a drum.
        motion.spring(item.body, "transform.rotation.x", to: Double(slot.signum()) * (lens ? 0.62 : 0.34), pace)
        let level: Float = switch slot { case 0: 1; case -1: 0.46; case 1: lens ? 1 : 0.8; default: 0 }
        motion.fade(item.layer, to: level, max(0.12, pace * 0.75))
        if lens {
            // The box folds down to a line under the word. Letters are dark inside it and light where it has left them.
            motion.ease(item.box, "bounds.size.height", to: slot > 0 ? item.tall : 0, min(0.26, max(0.14, pace * 0.7)), curve: .easeInEaseOut)
        } else if slot > 0 {
            LyricMotion.set(item.plain, "opacity", Float(1))
            LyricMotion.set(item.main, "opacity", Float(0))
        } else if now {
            // The new color covers the old one completely before the old one leaves, so the word never turns see-through.
            let cover = min(0.16, pace * 0.5)
            motion.fade(item.main, to: 1, cover)
            motion.fade(item.plain, to: 0, 0.1, delay: cover)
        } else {
            LyricMotion.set(item.main, "opacity", Float(1))
            motion.fade(item.plain, to: 0, 0.08)
        }
        guard motion.style == .full else { return LyricMotion.set(item.body, "transform.scale", 1) }
        // A word keeps growing slowly until the next one, so the screen never stands still.
        if now {
            motion.ease(item.body, "transform.scale", to: 1 + 0.05 * min(1.4, max(0.3, length)), max(0.3, length + 0.1), curve: .linear)
        } else {
            motion.ease(item.body, "transform.scale", to: 1, pace, curve: .easeInEaseOut)
        }
    }

    nonisolated private static func font(_ look: LyricLook) -> CGFloat { min(look.size.width * 0.16, look.size.height * 0.27) }

    // A word in its own color, and as it waits.
    nonisolated private static func pictures(_ text: String, _ look: LyricLook) -> (main: TextPicture.Order, plain: TextPicture.Order) {
        let face = NSFont.systemFont(ofSize: font(look), weight: .black)
        // A word wider than the screen is shown smaller, so it needs fewer pixels.
        let scale = look.scale * min(1, look.size.width * 0.84 / max(1, TextPicture.width(of: text, face)))
        return (TextPicture.Order(text: text, font: face, color: look.cover == nil ? look.tint.cgColor : .white, scale: scale),
                TextPicture.Order(text: text, font: face, color: look.style == "Lens" ? .black : look.ink.cgColor, scale: scale * 0.5))
    }

    nonisolated static func pictures(_ score: LyricScore, _ look: LyricLook, near place: LyricScore.Moment, stepping: Bool) -> [TextPicture.Order] {
        // The word before is still leaving.
        let before = score.lines.indices.contains(place.line - 1) ? score.lines[place.line - 1].words.count - 1 : -1
        var places = [place.word > 0 ? LyricScore.Moment(line: place.line, word: place.word - 1) : LyricScore.Moment(line: place.line - 1, word: before), place]
        // On large displays a few words fill the store of pictures, so words that are on screen already are not drawn again.
        if stepping, place.word > 0 || before >= 0 { places = [] }
        if let next = score.next(after: place)?.moment { places.append(next) }
        return places.flatMap { place -> [TextPicture.Order] in
            guard score.lines.indices.contains(place.line), score.lines[place.line].words.indices.contains(place.word) else { return [] }
            let orders = pictures(score.lines[place.line].words[place.word].text, look)
            return [orders.main, orders.plain]
        }
    }

    private func makeItem(_ text: String) -> Item? {
        let orders = Self.pictures(text, look)
        guard let picture = TextPicture.draw(orders.main), let plain = TextPicture.draw(orders.plain) else { return nil }
        let fit = min(1, look.size.width * 0.84 / picture.width)
        let main = coverFilled(picture, look.cover)
        let item = Item(main: main, plain: plain.layer(), fit: fit, rest: min(small, look.size.width * 0.5 / picture.width))
        item.body.addSublayer(item.main)
        if lens {
            let size = CGSize(width: picture.width + font * 0.34, height: picture.height * 1.02)
            item.tall = size.height
            item.box.bounds.size = CGSize(width: size.width, height: 0)
            item.box.anchorPoint = CGPoint(x: 0.5, y: 0)
            item.box.position.y = -size.height / 2
            item.box.backgroundColor = look.tint.cgColor
            item.box.cornerRadius = font * 0.10
            item.box.masksToBounds = true
            item.plain.position = CGPoint(x: size.width / 2, y: size.height / 2)
            item.box.addSublayer(item.plain)
            item.body.addSublayer(item.box)
        } else { item.body.insertSublayer(item.plain, below: item.main) }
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
    // Older lines make room before the first letter lands.
    let lead = 0.16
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
        // Where the cursor stands after each letter. Chinese, Japanese and emoji are wider than the others.
        let stops: [CGFloat]
        let size: CGSize

        func place(_ letters: Double) -> CGFloat {
            let whole = min(stops.count - 1, max(0, Int(letters))), next = min(stops.count - 1, whole + 1)
            return stops[whole] + (stops[next] - stops[whole]) * CGFloat(letters - Double(whole))
        }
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
            let y = look.size.height / 2 + (slot == 0 ? -large * 0.6 : large * 0.55 + small * 1.5 * CGFloat(slot - 1))
            if fresh, let item = makeItem(score.lines[index]) {
                rows[index] = item
                layer.addSublayer(item.layer)
                item.layer.position = CGPoint(x: look.size.width / 2, y: y)
                item.layer.opacity = 0
                LyricMotion.set(item.layer, "transform.scale", item.scale)
            }
            guard let item = rows[index] else { continue }
            motion.spring(item.layer, "position.y", to: y, 0.34)
            motion.spring(item.layer, "transform.scale", to: item.scale * (slot == 0 ? 1 : small / large), 0.34)
            motion.fade(item.layer, to: slot == 0 ? 1 : (slot == 1 ? 0.58 : 0.26), slot == 0 ? 0.14 : 0.3, delay: fresh ? 0.12 : 0)
            if index == current { type(item, line, at: time, motion: motion, fresh: fresh) }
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
        let origin = (picture.size.width - picture.width) / 2, layout = TextPicture.line(text, font)
        var stops = [origin], at = 0
        for letter in text {
            at += letter.utf16.count
            stops.append(origin + CTLineGetOffsetForStringIndex(layout, at, nil))
        }
        // Text from right to left is typed at an even pace.
        if stops != stops.sorted() { stops = stops.indices.map { origin + picture.width * CGFloat($0) / CGFloat(stops.count - 1) } }
        return Item(layer: layer, mask: mask, scale: min(1, look.size.width * 0.84 / picture.width), stops: stops, size: picture.size)
    }

    private func type(_ item: Item, _ line: LyricScore.Line, at time: Double, motion: LyricMotion, fresh: Bool) {
        // The cursor glides through each word as it is sung, rests, and glides on. Letters appear right behind it.
        var letters = 3
        var times = [line.start], places = [Double(letters)]
        for (index, word) in line.words.enumerated() {
            let count = word.text.count + (index > 0 ? 1 : 0)
            let length = min(Double(count) * 0.06, max(0.05, (word.end - word.start) * 0.82))
            if word.start > times.last! + 0.01 { times.append(word.start); places.append(Double(letters)) }
            letters += count
            times.append(max(times.last! + 0.02, word.start + length))
            places.append(Double(letters))
        }
        let path = SmoothPath(times, places)
        let left = look.size.width / 2 - item.size.width / 2 * item.scale
        func place(_ letters: Double) -> CGFloat { left + item.place(letters) * item.scale + large * 0.1 }
        LyricMotion.set(cursor, "bounds.size.height", large * 1.04 * item.scale)
        LyricMotion.set(cursor, "bounds.size.width", large * 0.55 * item.scale)
        LyricMotion.set(cursor, "position.y", look.size.height / 2 - large * 0.6)
        LyricMotion.set(cursor, "position.x", place(Double(letters)))
        cursor.cornerRadius = large * 0.05
        cursor.removeAnimation(forKey: "blink")
        motion.fade(cursor, from: fresh ? 0 : nil, to: 0.85, 0.12, delay: fresh ? 0.12 : 0)
        item.mask.removeAnimation(forKey: "type")
        cursor.removeAnimation(forKey: "type")
        guard !look.reduced else { return }
        let track = path.samples(every: 0.025)
        motion.play(track.values.map(item.place), track.times, on: item.mask, "bounds.size.width", name: "type", from: -time)
        motion.play(track.values.map(place), track.times, on: cursor, "position.x", name: "type", from: -time)
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [0.85, 0.85, 0.08, 0.08, 0.85]
        blink.keyTimes = [0, 0.42, 0.56, 0.86, 1]
        blink.duration = 1.05
        blink.repeatCount = .infinity
        blink.beginTime = cursor.convertTime(CACurrentMediaTime(), from: nil) + times.last! + 0.1 - time
        blink.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
        cursor.add(blink, forKey: "blink")
    }
}
