import Foundation

// How much room a word takes in a constellation. Held words are big and little words are small.
enum StarSize {
    case little, plain, key, hero

    // Letter heights in star steps: while the word is sung, and afterwards.
    var sung: CGFloat { switch self { case .little: 2.7; case .plain: 3.2; case .key: 4.1; case .hero: 7 } }
    var rest: CGFloat { switch self { case .little: 1.25; case .plain: 1.45; case .key: 1.85; case .hero: 2.9 } }

    static func of(_ words: [LyricScore.Word]) -> [StarSize] {
        let names = words.map { plain($0.text) }
        let strong = names.indices.filter { !isLittle(names[$0]) }
        var sizes = names.map { isLittle($0) ? little : ($0.count >= 7 ? key : plain) }
        guard let last = strong.last else { return sizes }
        // Singers hold one word of a line, most often the last one.
        let mean = words.reduce(0) { $0 + $1.end - $1.start } / Double(words.count)
        func length(_ index: Int) -> Double { words[index].end - words[index].start }
        let held = strong.max { length($0) < length($1) }!
        let hero = words.count > 2 && held < words.count - 1 && length(held) > mean * 2 ? held : last
        sizes[hero] = .hero
        // A long line carries a second word before its big one.
        if words.count >= 7, let second = strong.filter({ $0 < hero - 1 }).max(by: { names[$0].count < names[$1].count }) { sizes[second] = .key }
        return sizes
    }

    // Letters only, so "Night," and "night" are the same word.
    private static func plain(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // Words that hold a sentence together without carrying it.
    // Written in small steps, because one long expression takes older compilers very long.
    private static let short: Set<String> = {
        let list: String = """
        a an the and or but so if as at by for from in into of off on out to up with than then i im ill ive me my you youre your
        he him his she her it its we us our they them their this that is am are was were be been do does did dont not no oh ooh ah yeah
        have has had can could will would just when where what who how el la los las un una y o de del en con por para que mi tu su te se lo es
        le les des du et ou dans sur pour ce je il elle on nous vous est pas ne der die das ein eine und oder ich du er sie wir ist nicht
        mit von zu im den dem os as um uma e do da em eu com gli di che non per io sono
        hai hain ho main mein ka ki ke ko na hi bhi jo ye wo
        """
        let words: [Substring] = list.split { (mark: Character) -> Bool in mark.isWhitespace }
        return Set<String>(words.map { (word: Substring) -> String in String(word) })
    }()

    private static func isLittle(_ word: String) -> Bool {
        short.contains(word) || (word.count < 3 && word.unicodeScalars.allSatisfy { $0.value < 0x250 })
    }
}

// Repeatable chance, so a song always draws the same sky.
struct StarChance {
    private var state: UInt64

    init(_ words: some Sequence<String>, _ salt: Int = 0) {
        state = 0xCBF29CE484222325 ^ UInt64(truncatingIfNeeded: salt &* 0x9E3779B9)
        for word in words {
            for unit in word.unicodeScalars { state = (state ^ UInt64(unit.value)) &* 0x100000001B3 }
        }
    }

    mutating func next() -> CGFloat {
        state = state &+ 0x9E3779B97F4A7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58476D1CE4E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D049BB133111EB
        return CGFloat((mixed ^ (mixed >> 31)) >> 11) / 9_007_199_254_740_992
    }
}

// The words of a song in constellations. Each holds a few lines, and a long break always ends it.
struct StarGroups {
    static let most = 16
    private(set) var groups: [[(line: Int, word: Int)]] = []
    private var places: [[(group: Int, star: Int)]] = []

    init(_ score: LyricScore) {
        var open = false
        for (number, line) in score.lines.enumerated() {
            places.append([])
            if line.isBreak { open = false }
            // A line that fits stays whole. Only a very long one is cut into equal parts.
            let parts = max(1, (line.words.count + Self.most - 1) / Self.most)
            for part in 0..<parts where !line.words.isEmpty {
                let range = (line.words.count * part / parts)..<(line.words.count * (part + 1) / parts)
                if !open || groups[groups.count - 1].count + range.count > Self.most { groups.append([]) }
                open = true
                for word in range {
                    places[number].append((groups.count - 1, groups[groups.count - 1].count))
                    groups[groups.count - 1].append((number, word))
                }
            }
        }
    }

    func place(_ moment: LyricScore.Moment) -> (group: Int, star: Int)? {
        guard places.indices.contains(moment.line), places[moment.line].indices.contains(moment.word) else { return nil }
        return places[moment.line][moment.word]
    }
}

// Where the stars of one constellation go. It starts near the middle and wanders in every direction,
// sometimes near and sometimes far. Of several tries, the one that is easiest to read wins.
struct StarSky {
    private(set) var points: [CGPoint] = []
    // Lines to older stars. They close the triangles.
    private(set) var extra: [(from: Int, to: Int)] = []
    // Where each word rests once it has been sung, and where the last one stands while it is sung.
    private(set) var boxes: [CGRect] = []
    private(set) var lastBox = CGRect.null
    private(set) var trouble: CGFloat = 0

    // The room a word needs below its star, while it is sung and afterwards. In star steps: how far below.
    struct Label { var sung: CGSize; var rest: CGSize }
    static let sungGap: CGFloat = 3
    static let restGap: CGFloat = 1.1

    // Points have their origin at the bottom left, like the layers that show them.
    static func make(_ labels: [Label], in size: CGSize, unit: CGFloat, spread: CGFloat, seed: [String], after last: StarSky? = nil) -> StarSky {
        var best = StarSky(labels, in: size, unit: unit, spread: spread, after: last, below: .infinity, chance: StarChance(seed, 0))
        for attempt in 1..<8 {
            let sky = StarSky(labels, in: size, unit: unit, spread: spread, after: last, below: best.trouble, chance: StarChance(seed, attempt))
            if sky.trouble < best.trouble { best = sky }
        }
        return best
    }

    // Gives up as soon as it is worse than an earlier try.
    private init(_ labels: [Label], in size: CGSize, unit: CGFloat, spread: CGFloat, after last: StarSky?, below limit: CGFloat, chance start: StarChance) {
        var chance = start
        let wide = 0.32 + 0.10 * spread, tall = 0.22 + 0.10 * spread, stretch = 0.88 + 0.52 * spread
        let middle = CGPoint(x: size.width * 0.5, y: size.height * 0.55)
        let field = CGRect(x: middle.x - size.width * wide, y: middle.y - size.height * tall, width: size.width * wide * 2, height: size.height * tall * 2)
        let screen = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.025, dy: size.height * 0.05)
        // The words of the last sky are still leaving when the first ones of this sky arrive.
        let leaving = last.map { $0.boxes.dropLast() + [$0.lastBox] } ?? []
        var lines: [(a: CGPoint, b: CGPoint)] = []

        func box(_ star: CGPoint, _ label: CGSize, _ gap: CGFloat) -> CGRect {
            CGRect(x: star.x - label.width / 2, y: star.y - gap * unit - label.height, width: label.width, height: label.height)
        }
        func outside(_ box: CGRect) -> CGFloat {
            max(0, screen.minX - box.minX) + max(0, box.maxX - screen.maxX) + max(0, screen.minY - box.minY) + max(0, box.maxY - screen.maxY)
        }
        func covers(_ box: CGRect) -> CGFloat { CGFloat(leaving.filter { $0.intersects(box) }.count) }
        // How much a new line would run through words and stars that it does not join.
        func crossing(_ a: CGPoint, _ b: CGPoint, skipping ends: [Int]) -> CGFloat {
            var cost: CGFloat = 0
            for index in points.indices {
                if ends.contains(index) {
                    // A line that leaves a star downward runs through the star's own word.
                    if Self.touches(boxes[index], a, b) { cost += 0.35 }
                    continue
                }
                if Self.distance(points[index], a, b) < unit * 1.5 { cost += 2.2 }
                if Self.touches(boxes[index], a, b) { cost += 0.9 }
            }
            return cost
        }

        for (index, label) in labels.enumerated() {
            guard let previous = points.last else {
                var first = (point: middle, cost: CGFloat.infinity)
                for _ in 0..<(leaving.isEmpty ? 1 : 40) {
                    let shift = CGPoint(x: (chance.next() - 0.5) * 0.44, y: (chance.next() - 0.5) * 0.30)
                    let point = leaving.isEmpty ? middle : CGPoint(x: middle.x + size.width * shift.x, y: middle.y + size.height * shift.y)
                    let cost = hypot(shift.x, shift.y) * 2 + covers(box(point, label.sung, Self.sungGap)) + covers(box(point, label.rest, Self.restGap)) * 0.5
                    if cost < first.cost { first = (point, cost) }
                }
                points.append(first.point)
                boxes.append(box(first.point, label.rest, Self.restGap))
                lastBox = box(first.point, label.sung, Self.sungGap)
                continue
            }
            // Near, medium or far, never the same twice in a row for long.
            let pick = chance.next()
            let reach = size.width * stretch
                * (pick < 0.38 ? 0.085 + 0.04 * chance.next() : (pick < 0.76 ? 0.14 + 0.05 * chance.next() : 0.22 + 0.09 * chance.next()))
            // Big words stay on screen longest, so they matter most.
            let weight = min(1.3, 0.3 + label.sung.height / unit * 0.13)
            var choice = (point: previous, cost: CGFloat.infinity)
            for _ in 0..<64 {
                let angle = chance.next() * 2 * .pi
                let far = reach * (0.8 + 0.45 * chance.next())
                let point = CGPoint(x: previous.x + cos(angle) * far, y: previous.y + sin(angle) * far * 0.82)
                guard field.contains(point) else { continue }
                var cost = 0.55 * chance.next()
                let rest = box(point, label.rest, Self.restGap), sung = box(point, label.sung, Self.sungGap)
                cost += outside(sung) / unit * 1.4
                for other in points.indices {
                    let gap = hypot(points[other].x - point.x, points[other].y - point.y)
                    if gap < unit * 5.2 { cost += 3 * (1 - gap / (unit * 5.2)) + 0.6 }
                    if boxes[other].insetBy(dx: -unit * 0.5, dy: -unit * 0.35).intersects(rest) { cost += 2.6 }
                    if boxes[other].insetBy(dx: -unit * 0.9, dy: -unit * 0.9).contains(point) { cost += 1.6 }
                    if rest.insetBy(dx: -unit * 0.7, dy: -unit * 0.7).contains(points[other]) { cost += 1.6 }
                    // A word may briefly cover small ones while it is sung, but not for free.
                    if boxes[other].intersects(sung) || sung.contains(points[other]) { cost += weight }
                }
                // The checks below take longest, so places that already lost skip them.
                guard cost < choice.cost else { continue }
                if index < 3 { cost += covers(sung) * 0.8 }
                if Self.touches(sung, previous, point) { cost += 0.4 }
                cost += crossing(previous, point, skipping: [index - 1])
                for line in lines where Self.touches(rest, line.a, line.b) { cost += 0.9 }
                // Going straight on makes a chain, and turning right back draws one line over another.
                if index > 1 {
                    let before = points[index - 2]
                    let ahead = Self.cosine(CGPoint(x: previous.x - before.x, y: previous.y - before.y), CGPoint(x: point.x - previous.x, y: point.y - previous.y))
                    if ahead > 0.35 { cost += (ahead - 0.35) * 3.4 }
                    if ahead < -0.90 { cost += (-0.90 - ahead) * 26 }
                }
                // The whole shape stays balanced around the middle.
                let count = CGFloat(index + 1)
                let center = CGPoint(x: (points.reduce(0) { $0 + $1.x } + point.x) / count, y: (points.reduce(0) { $0 + $1.y } + point.y) / count)
                cost += abs(center.x - middle.x) / size.width * 2.6 + abs(center.y - middle.y) / size.height * 2.6
                if cost < choice.cost { choice = (point, cost) }
            }
            if choice.cost == .infinity {
                // Everything nearby is off the screen, so step toward the middle.
                choice = (CGPoint(x: previous.x + (middle.x - previous.x) * 0.6, y: previous.y + (middle.y - previous.y) * 0.6 + unit * 3), 6)
            }
            let star = choice.point, own = box(star, label.rest, Self.restGap)
            trouble += choice.cost
            guard trouble < limit else { return }
            // Most stars also join an older one.
            if index > 1, index == 2 || chance.next() < 0.78 {
                var join = (star: 0, cost: CGFloat(1.5))
                for other in 0..<(index - 1) {
                    let gap = hypot(points[other].x - star.x, points[other].y - star.y) / size.width / stretch
                    let turn = Self.cosine(CGPoint(x: previous.x - star.x, y: previous.y - star.y), CGPoint(x: points[other].x - star.x, y: points[other].y - star.y))
                    var cost = gap * 3 + crossing(star, points[other], skipping: [other, index - 1]) + 0.35 * chance.next()
                    if Self.touches(own, star, points[other]) { cost += 0.35 }
                    if gap > 0.32 { cost += 2 }
                    if turn > 0.90 { cost += 2 }
                    if cost < join.cost { join = (other, cost) }
                }
                if join.cost < 1.5 {
                    extra.append((join.star, index))
                    lines.append((points[join.star], star))
                }
            }
            lines.append((previous, star))
            points.append(star)
            boxes.append(own)
            lastBox = box(star, label.sung, Self.sungGap)
        }
    }

    // The parts of a line that show. It passes behind every word that is there when the line is drawn.
    func pieces(from: Int, to: Int, unit: CGFloat) -> [(a: CGPoint, b: CGPoint)] {
        let a = points[from], b = points[to]
        let hidden = boxes[...max(from, to)].compactMap { box -> (from: CGFloat, to: CGFloat)? in
            // Letters begin a little below the top of their box.
            let letters = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height * 0.8).insetBy(dx: -unit * 0.3, dy: -unit * 0.12)
            return Self.span(letters, a, b)
        }.sorted { $0.from < $1.from }
        var pieces: [(a: CGPoint, b: CGPoint)] = [], start: CGFloat = 0
        func place(_ part: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part) }
        for gap in hidden + [(1, 1)] {
            // A short stub between a star and its own word would look like a stray mark.
            if (gap.from - start) * hypot(b.x - a.x, b.y - a.y) > unit * 1.3 { pieces.append((place(start), place(gap.from))) }
            start = max(start, gap.to)
        }
        return pieces
    }

    private static func cosine(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        (a.x * b.x + a.y * b.y) / max(0.0001, hypot(a.x, a.y) * hypot(b.x, b.y))
    }

    static func distance(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let along = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let square = max(0.0001, along.x * along.x + along.y * along.y)
        let part = min(1, max(0, ((point.x - a.x) * along.x + (point.y - a.y) * along.y) / square))
        return hypot(point.x - a.x - along.x * part, point.y - a.y - along.y * part)
    }

    static func touches(_ box: CGRect, _ a: CGPoint, _ b: CGPoint) -> Bool { span(box, a, b) != nil }

    // The part of a line that lies inside the box, where 0 is its start and 1 its end.
    static func span(_ box: CGRect, _ a: CGPoint, _ b: CGPoint) -> (from: CGFloat, to: CGFloat)? {
        var from: CGFloat = 0, to: CGFloat = 1
        for (start, step, low, high) in [(a.x, b.x - a.x, box.minX, box.maxX), (a.y, b.y - a.y, box.minY, box.maxY)] {
            if abs(step) < 0.0001 {
                if start < low || start > high { return nil }
                continue
            }
            let one = (low - start) / step, two = (high - start) / step
            from = max(from, min(one, two))
            to = min(to, max(one, two))
        }
        return from <= to ? (from, to) : nil
    }
}
