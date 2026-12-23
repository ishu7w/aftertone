import AppKit
import QuartzCore

// Each phrase becomes a constellation. Words appear as stars, joined by lines that draw themselves.
@MainActor
final class StarScene: LyricScene {
    let layer = CALayer()
    let lead = 0.06
    let followsWords = true
    private let score: LyricScore
    private let look: LyricLook
    private let unit: CGFloat
    private let sky = CALayer()
    private let art: StarArt
    private var starts: [Int] = []
    private var group: Group?
    private var dots: CountdownDots?
    private var turns = 0

    init(_ score: LyricScore, _ look: LyricLook) {
        self.score = score
        self.look = look
        unit = min(look.size.width * 0.011, look.size.height * 0.019)
        art = StarArt(tint: look.tint, unit: unit, scale: look.scale)
        layer.frame.size = look.size
        layer.masksToBounds = true
        // Phrases pair up within a run of lines. A break or a long wait begins a new run.
        var start = 0
        for index in score.lines.indices {
            if index > 0, score.lines[index - 1].isBreak || score.lines[index].start - score.lines[index - 1].start >= 6 { start = index }
            starts.append(start)
        }
        if !look.lowPower {
            sky.frame = layer.bounds.insetBy(dx: -look.size.width * 0.06, dy: -look.size.height * 0.06)
            sky.contents = StarArt.sky(sky.bounds.size, tint: look.tint)
            sky.contentsGravity = .resize
            layer.addSublayer(sky)
        }
    }

    private struct Key: Equatable { let line: Int; let page: Int }

    // Up to 18 words of one or two neighboring lines.
    private func words(near moment: LyricScore.Moment) -> (key: Key, words: [LyricScore.Word], active: Int) {
        let line = moment.line
        let second = !(line - starts[line]).isMultiple(of: 2)
        let first = second ? line - 1 : line
        var words = score.lines[first].words
        let before = second ? words.count : 0
        let partner = first + 1
        if score.lines.indices.contains(partner), !score.lines[partner].isBreak, starts[partner] == starts[first] {
            words += score.lines[partner].words
        }
        let active = before + moment.word
        let page = active / 18
        return (Key(line: first, page: page), Array(words.dropFirst(page * 18).prefix(18)), active - page * 18)
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        guard score.lines.indices.contains(moment.line) else { return }
        let line = score.lines[moment.line]
        guard !line.isBreak else {
            leave(motion)
            guard line.pause == .countdown else { return }
            if dots == nil {
                let dots = CountdownDots(size: unit * 1.3, color: look.tint.cgColor)
                dots.layer.position = CGPoint(x: look.size.width / 2, y: look.size.height * 0.52)
                layer.addSublayer(dots.layer)
                self.dots = dots
            }
            dots?.run(elapsed: time - line.start, length: line.end - line.start, motion: motion)
            return
        }
        dots?.leave(motion)
        dots = nil
        let place = words(near: moment)
        if group?.key != place.key {
            leave(motion)
            let next = Group(key: place.key, words: place.words, look: look, unit: unit, art: art)
            layer.addSublayer(next.layer)
            next.layer.opacity = 0
            motion.fade(next.layer, to: 1, 0.25)
            group = next
            // The sky shifts a little with each phrase, as if looking elsewhere.
            turns += 1
            let angle = Double(turns) * 2.399
            motion.spring(sky, "position.x", to: look.size.width / 2 + cos(angle) * look.size.width * 0.035, 2.4)
            motion.spring(sky, "position.y", to: look.size.height / 2 + sin(angle) * look.size.height * 0.035, 2.4)
        }
        group?.light(place.active, motion: motion)
    }

    private func leave(_ motion: LyricMotion) {
        guard let old = group else { return }
        group = nil
        motion.ease(old.layer, "transform.scale", to: 1.12, 0.7)
        motion.remove(old.layer, after: 0.55)
    }

    // MARK: One constellation

    @MainActor private final class Group {
        let key: Key
        let layer = CALayer()
        private let words: [LyricScore.Word]
        private let unit: CGFloat
        private var stars: [Star] = []
        private var links: [CALayer] = []
        private var diagonals: [(end: Int, link: CALayer)] = []
        private var active = -1

        init(key: Key, words: [LyricScore.Word], look: LyricLook, unit: CGFloat, art: StarArt) {
            self.key = key
            self.words = words
            self.unit = unit
            layer.frame.size = look.size
            let seed = words.first?.text.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) } ?? 0
            let layout = StarLayout.all[(seed &+ key.page) & 15][words.count]
            let spread = 0.69 + min(max(look.scatter, 0), 1) * 0.52
            let points = layout.points.map { point in
                CGPoint(x: look.size.width * (0.5 + point.x * spread), y: look.size.height * (0.54 - point.y * spread))
            }
            func link(_ from: Int, _ to: Int) -> CALayer {
                let path = CGMutablePath()
                path.move(to: points[from])
                path.addLine(to: points[to])
                let link = CALayer()
                // Two strokes stand in for a bloom without a blur pass.
                for (alpha, width) in [(0.12, max(1.8, unit * 0.47)), (0.51, max(0.5, unit * 0.13))] {
                    let stroke = CAShapeLayer()
                    stroke.path = path
                    stroke.fillColor = nil
                    stroke.strokeColor = look.tint.withAlphaComponent(alpha).cgColor
                    stroke.lineWidth = width
                    stroke.lineCap = .round
                    stroke.strokeEnd = 0
                    link.addSublayer(stroke)
                }
                layer.addSublayer(link)
                return link
            }
            if words.count > 1 { links = (1..<words.count).map { link($0 - 1, $0) } }
            diagonals = layout.diagonals.map { ($0.end, link($0.start, $0.end)) }
            stars = zip(points, words).map { point, word in
                let star = Star(word.text, at: point, look: look, unit: unit, art: art)
                layer.addSublayer(star.layer)
                return star
            }
        }

        func light(_ index: Int, motion: LyricMotion) {
            // A jump lands inside a phrase, so earlier stars are already out.
            let motion = index == active + 1 || active < 0 && index == 0 ? motion : LyricMotion(style: motion.style == .none ? .none : .reduced)
            active = index
            let length = words[index].end - words[index].start
            for (number, star) in stars.enumerated() {
                let state: Star.State = number == index ? .current : (number < index ? .past : (number == index + 1 ? .arriving : .hidden))
                star.become(state, length: length, motion: motion)
            }
            for (number, link) in links.enumerated() where number <= index {
                draw(link, min(0.34, length * 0.8), motion, delay: number == index ? min(0.06, length * 0.15) : 0)
            }
            for (end, link) in diagonals where end <= index { draw(link, 0.5, motion) }
        }

        private func draw(_ link: CALayer, _ duration: Double, _ motion: LyricMotion, delay: Double = 0) {
            for case let stroke as CAShapeLayer in link.sublayers ?? [] where stroke.strokeEnd < 1 {
                motion.ease(stroke, "strokeEnd", to: 1, duration, delay: delay)
            }
        }
    }

    // MARK: One star

    @MainActor private final class Star {
        enum State { case hidden, arriving, current, past }
        let layer = CALayer()
        private let glow: CALayer
        private let rays: CALayer
        private let core: CALayer
        private let ring = CAShapeLayer()
        private let label: CALayer
        private let labelScale: CGFloat
        private let unit: CGFloat
        private var state = State.hidden

        init(_ text: String, at point: CGPoint, look: LyricLook, unit: CGFloat, art: StarArt) {
            self.unit = unit
            func part(_ image: CGImage?, _ size: CGFloat) -> CALayer {
                let part = CALayer()
                part.bounds.size = CGSize(width: size, height: size)
                part.contents = image
                part.minificationFilter = .trilinear
                return part
            }
            glow = part(art.glow, unit * 6.8)
            rays = part(art.rays, unit * 36)
            core = part(art.core, unit * 2.3)
            let radius = unit * 3.6
            ring.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
            ring.fillColor = nil
            ring.strokeColor = look.tint.cgColor
            ring.lineWidth = max(0.6, unit * 0.16)
            ring.opacity = 0
            let font = NSFont.systemFont(ofSize: unit * 4.5, weight: .black)
            if let picture = TextPicture.draw(text, font, look.cover == nil ? look.tint.cgColor : .white, scale: look.scale) {
                label = coverFilled(picture, look.cover)
                label.anchorPoint = CGPoint(x: 0.5, y: 1 - (picture.size.height - picture.height) / 2 / picture.size.height)
                // Very long words stay inside the screen.
                labelScale = min(1, look.size.width * 0.5 / picture.width)
            } else { (label, labelScale) = (CALayer(), 1) }
            layer.position = point
            layer.opacity = 0
            for part in [glow, rays, ring, core, label] { layer.addSublayer(part) }
            LyricMotion.set(core, "transform.scale", 0.1)
            LyricMotion.set(rays, "transform.scale", 0.02)
            LyricMotion.set(label, "transform.scale", 0.2 * labelScale)
            LyricMotion.set(label, "position.y", -unit * 0.9)
            glow.opacity = 0
        }

        func become(_ next: State, length: Double, motion: LyricMotion) {
            guard next != state else { return }
            state = next
            let quick = min(0.5, max(0.22, length * 1.2))
            switch next {
            case .hidden:
                motion.fade(layer, to: 0, 0.2)
            case .arriving:
                let wait = min(0.12, length * 0.3)
                motion.fade(layer, to: 1, min(0.3, length * 0.7), delay: wait)
                motion.fade(glow, to: 0.4, 0.3)
                motion.spring(core, "transform.scale", to: 0.43, 0.42, bounce: 0.45, delay: wait)
                motion.spring(rays, "transform.scale", to: 0.075, 0.4, delay: wait)
                motion.spring(label, "transform.scale", to: 0.33 * labelScale, 0.4, bounce: 0.15, delay: wait)
                motion.fade(label, to: 0.6, 0.2)
                motion.spring(label, "position.y", to: -unit * 1.3, 0.4)
            case .current:
                layer.zPosition = 1
                motion.fade(layer, to: 1, 0.08)
                motion.fade(glow, to: 1, 0.12)
                motion.spring(glow, "transform.scale", to: 1.25, quick, bounce: 0.2)
                motion.spring(core, "transform.scale", to: 1, quick, bounce: 0.35)
                motion.spring(rays, "transform.scale", to: 1, quick * 1.1, bounce: 0.1)
                motion.fade(label, to: 1, 0.08)
                motion.spring(label, "transform.scale", to: labelScale, quick, bounce: 0.2)
                motion.spring(label, "position.y", to: -unit * 2.7, quick)
                LyricMotion.set(ring, "transform.scale", 0.35)
                motion.fade(ring, to: 0.8, 0.08)
                motion.spring(ring, "transform.scale", to: 1, quick * 1.2, bounce: 0.1)
            case .past:
                layer.zPosition = 0
                motion.fade(layer, to: 1, 0.1)
                motion.fade(glow, to: 0.5, 0.5)
                motion.spring(glow, "transform.scale", to: 1, 0.5)
                motion.spring(core, "transform.scale", to: 0.43, 0.5)
                motion.spring(rays, "transform.scale", to: 0.075, 0.55)
                motion.fade(label, to: 0.6, 0.35)
                motion.spring(label, "transform.scale", to: 0.33 * labelScale, 0.5)
                motion.spring(label, "position.y", to: -unit * 1.3, 0.5)
                // The ring keeps traveling outward as it fades.
                motion.ease(ring, "transform.scale", to: 1.5, 0.5)
                motion.fade(ring, to: 0, 0.42)
            }
        }
    }
}

// Shared pictures, drawn once per color.
struct StarArt {
    let glow: CGImage?
    let rays: CGImage?
    let core: CGImage?

    @MainActor init(tint: NSColor, unit: CGFloat, scale: CGFloat) {
        func draw(_ points: CGFloat, _ body: (CGContext, CGFloat) -> Void) -> CGImage? {
            let pixels = max(8, min(2048, Int(points * scale)))
            guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.translateBy(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2)
            body(context, CGFloat(pixels) / 2)
            return context.makeImage()
        }
        func gradient(_ stops: [(CGFloat, CGFloat)]) -> CGGradient {
            CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map { tint.withAlphaComponent($0.1).cgColor } as CFArray,
                       locations: stops.map(\.0))!
        }
        glow = draw(unit * 6.8) { context, radius in
            context.drawRadialGradient(gradient([(0, 0.62), (0.25, 0.34), (0.55, 0.10), (1, 0)]), startCenter: .zero, startRadius: 0,
                                       endCenter: .zero, endRadius: radius, options: [])
        }
        rays = draw(unit * 36) { context, radius in
            let across = gradient([(0, 0), (0.30, 0.26), (0.5, 1), (0.70, 0.26), (1, 0)])
            let half = max(0.8, 0.95 * scale)
            for turn in 0..<2 {
                context.saveGState()
                context.rotate(by: CGFloat(turn) * .pi / 2)
                // Taper toward the tips.
                context.move(to: CGPoint(x: -radius, y: 0))
                context.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: 0, y: half * 2))
                context.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: CGPoint(x: 0, y: -half * 2))
                context.clip()
                context.drawLinearGradient(across, start: CGPoint(x: -radius, y: 0), end: CGPoint(x: radius, y: 0), options: [])
                context.restoreGState()
            }
        }
        core = draw(unit * 2.3) { context, radius in
            context.move(to: CGPoint(x: 0, y: radius))
            for (x, y) in [(1.0, 0.0), (0, -1), (-1, 0), (0, 1)] {
                context.addQuadCurve(to: CGPoint(x: radius * x, y: radius * y), control: .zero)
            }
            context.setFillColor(tint.blended(withFraction: 0.35, of: .white)?.cgColor ?? tint.cgColor)
            context.fillPath()
        }
    }

    // Faint distant stars, always in the same places.
    @MainActor static func sky(_ size: CGSize, tint: NSColor) -> CGImage? {
        guard size.width > 0, size.height > 0,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        var seed: UInt32 = 20_260_721
        func random() -> CGFloat {
            seed = seed &* 1664525 &+ 1013904223
            return CGFloat(seed >> 8) / 16_777_216
        }
        for _ in 0..<190 {
            let bright = random()
            let radius = (0.5 + bright * bright * 1.2) * max(0.5, size.height / 1100)
            context.setFillColor(tint.blended(withFraction: random() * 0.8, of: .white)!.withAlphaComponent(0.16 + 0.5 * bright * bright).cgColor)
            context.fillEllipse(in: CGRect(x: random() * size.width, y: random() * size.height, width: radius * 2, height: radius * 2))
        }
        return context.makeImage()
    }
}

// Several fixed patterns, so a phrase keeps its shape while its stars appear.
struct StarLayout {
    let points: [CGPoint]
    let diagonals: [(start: Int, end: Int)]

    static let all: [[StarLayout]] = (0..<16).map { variant in
        (0...18).map { count in
            guard count > 0 else { return StarLayout(points: [], diagonals: []) }
            if count == 1 { return StarLayout(points: [.zero], diagonals: []) }
            var seed = UInt32(variant + 1) &* 747796405 &+ UInt32(count)
            func random() -> CGFloat {
                seed = seed &* 1664525 &+ 1013904223
                return CGFloat(seed >> 8) / 16_777_216
            }
            let width = min(0.59, 0.13 + CGFloat(count) * 0.049)
            let height = min(0.29, 0.13 + CGFloat(count) * 0.016)
            // Assign one point per cell before shuffling nearby points into the lyric order.
            let columns = max(2, (count + 1) / 2)
            let points = (0..<count).map { index in
                let column = index / 2
                let x = (CGFloat(column) + (random() - 0.5) * 0.64) / CGFloat(columns - 1) - 0.5
                let row = index.isMultiple(of: 2) ? -0.5 : 0.5
                let y = row * (0.43 + 0.57 * random())
                return CGPoint(x: x * width, y: y * height)
            }
            var ordered = points
            for index in ordered.indices.dropLast() where random() < 0.56 {
                ordered.swapAt(index, index + 1)
            }
            let centerX = (ordered.map(\.x).min()! + ordered.map(\.x).max()!) / 2
            let centerY = (ordered.map(\.y).min()! + ordered.map(\.y).max()!) / 2
            let centered = ordered.map { CGPoint(x: $0.x - centerX, y: $0.y - centerY) }
            let diagonals: [(start: Int, end: Int)] = (3..<max(3, count)).compactMap { end in
                guard end.isMultiple(of: 2) || end == 3 else { return nil }
                let start = (max(0, end - 4)...(end - 2)).min { lhs, rhs in
                    let left = centered[lhs]
                    let right = centered[rhs]
                    let target = centered[end]
                    return hypot(left.x - target.x, left.y - target.y) < hypot(right.x - target.x, right.y - target.y)
                }!
                return (start, end)
            }
            return StarLayout(points: centered, diagonals: diagonals)
        }
    }
}
