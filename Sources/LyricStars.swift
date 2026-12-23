import AppKit
import QuartzCore

// Words appear as stars and join into a constellation. A spark carries each line to the next word,
// the held words grow large, and a finished constellation fades while the next one begins.
@MainActor
final class StarScene: LyricScene {
    let layer = CALayer()
    let lead = 0.06
    let followsWords = true
    private let score: LyricScore
    private let look: LyricLook
    private let unit: CGFloat
    private let art: StarArt
    private let groups: StarGroups
    private var sky: Sky?
    private var number = -1
    private var coming: (group: Int, plan: Prepared<StarSky>)?
    private var dots: CountdownDots?

    // The first sky of a song, worked out before the scene opens.
    typealias Opening = (group: Int, plan: StarSky)

    nonisolated static func opening(_ score: LyricScore, _ look: LyricLook, near place: LyricScore.Moment) -> Opening? {
        let groups = StarGroups(score)
        guard let group = groups.place(place)?.group else { return nil }
        return (group, StarPlan.make(entries(group, groups, score), look, unit(look), after: nil))
    }

    nonisolated private static func unit(_ look: LyricLook) -> CGFloat { min(look.size.width * 0.011, look.size.height * 0.019) }

    nonisolated private static func entries(_ group: Int, _ groups: StarGroups, _ score: LyricScore) -> [StarPlan.Entry] {
        groups.groups[group].map { StarPlan.Entry(word: $0.word, line: score.lines[$0.line]) }
    }

    init(_ score: LyricScore, _ look: LyricLook, opening: Opening? = nil) {
        self.score = score
        self.look = look
        unit = Self.unit(look)
        coming = opening.map { opening in (opening.group, Prepared { opening.plan }) }
        art = StarArt(tint: look.tint, light: look.ink, unit: unit, scale: look.scale)
        groups = StarGroups(score)
        layer.frame.size = look.size
        layer.masksToBounds = true
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        guard score.lines.indices.contains(moment.line) else { return }
        let line = score.lines[moment.line]
        guard let place = groups.place(moment) else {
            leave(motion, 0.8)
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
        if number != place.group || sky == nil {
            let plan = coming?.group == place.group ? coming!.plan.value
                : StarPlan.make(entries(place.group), look, unit, after: nil)
            leave(motion, 0.36)
            let next = Sky(entries(place.group), plan, look: look, unit: unit, art: art)
            layer.addSublayer(next.layer)
            sky = next
            number = place.group
            prepare(place.group + 1, after: plan)
        }
        sky?.light(place.star, at: time, lead: lead, motion: motion)
    }

    private func entries(_ group: Int) -> [StarPlan.Entry] { Self.entries(group, groups, score) }

    // The next sky is worked out while this one is on screen.
    private func prepare(_ group: Int, after plan: StarSky) {
        guard groups.groups.indices.contains(group) else { return coming = nil }
        let entries = entries(group), look = look, unit = unit
        coming = (group, Prepared { StarPlan.make(entries, look, unit, after: plan) })
    }

    private func leave(_ motion: LyricMotion, _ duration: Double) {
        guard let old = sky else { return }
        sky = nil
        motion.remove(old.layer, after: duration, curve: .easeOut)
    }

    // MARK: One constellation

    @MainActor private final class Sky {
        let layer = CALayer()
        let plan: StarSky
        private let words: [LyricScore.Word]
        private let look: LyricLook
        private let unit: CGFloat
        private var stars: [Star] = []
        private var links: [Link] = []
        private let spark = CALayer()
        private var active = -1

        private struct Link {
            let from: Int
            let to: Int
            // The main path joins the words in order. Other lines close the triangles.
            let main: Bool
            let layer: CALayer
        }

        init(_ entries: [StarPlan.Entry], _ plan: StarSky, look: LyricLook, unit: CGFloat, art: StarArt) {
            self.look = look
            self.unit = unit
            self.plan = plan
            words = entries.map(\.content)
            layer.frame.size = look.size
            stars = zip(words, StarPlan.sizes(entries)).map { Star($0.text, $1, look: look, unit: unit, art: art) }
            for index in plan.points.indices.dropFirst() { links.append(link(index - 1, index, main: true)) }
            for (from, to) in plan.extra { links.append(link(from, to, main: false)) }
            for (star, point) in zip(stars, plan.points) {
                star.layer.position = point
                layer.addSublayer(star.layer)
            }
            spark.bounds.size = CGSize(width: unit * 1.7, height: unit * 1.7)
            spark.contents = art.spark
            spark.opacity = 0
            layer.addSublayer(spark)
        }

        private func link(_ from: Int, _ to: Int, main: Bool) -> Link {
            let path = CGMutablePath()
            // The path runs toward the next word, and the other lines grow out of the new star.
            for piece in plan.pieces(from: main ? from : to, to: main ? to : from, unit: unit) {
                path.move(to: piece.a)
                path.addLine(to: piece.b)
            }
            let link = CALayer()
            link.opacity = 0
            // Two strokes stand in for a bloom without a blur pass.
            for (alpha, width) in [(0.16, max(1.8, unit * 0.34)), (0.9, max(0.75, unit * 0.075))] {
                let stroke = CAShapeLayer()
                stroke.path = path
                stroke.fillColor = nil
                stroke.strokeColor = look.tint.withAlphaComponent(alpha).cgColor
                stroke.lineWidth = width
                stroke.lineCap = .round
                link.addSublayer(stroke)
            }
            layer.addSublayer(link)
            return Link(from: from, to: to, main: main, layer: link)
        }

        // Lines and words grow quieter in a few steps. Changing them a little with every word would keep the whole sky redrawing.
        private static func level(_ age: Int) -> Float { age < 3 ? 0.5 : (age < 7 ? 0.40 : 0.30) }

        func light(_ index: Int, at time: Double, lead: Double, motion full: LyricMotion) {
            guard index != active else { return }
            // A jump lands inside a phrase, so earlier stars are already out.
            let step = index == active + 1
            let motion = step ? full : LyricMotion(style: full.style == .none ? .none : .reduced)
            active = index
            let word = words[index]
            for (number, star) in stars.enumerated() where number <= index || star.state != .hidden {
                star.become(number == index ? .sung : (number < index ? .past(index - number < 3 ? 0 : (index - number < 7 ? 1 : 2)) : .hidden),
                            for: max(0.08, word.end - word.start), motion: motion)
            }
            for link in links {
                // A line that was about to be drawn is already there after a jump.
                if !step { link.layer.sublayers?.forEach { $0.removeAnimation(forKey: "strokeEnd") } }
                guard link.to <= index else { LyricMotion.set(link.layer, "opacity", Float(0)); continue }
                let age = index - link.to
                if age > 0 {
                    if !step || Self.level(age) != Self.level(age - 1) { motion.fade(link.layer, to: Self.level(age), 0.7) }
                } else if motion.style != .full {
                    motion.fade(link.layer, to: Self.level(0), 0.2)
                } else if !link.main || link.layer.opacity == 0 {
                    // The path is already here. The other line follows the landing.
                    draw(link, from: link.main ? 0 : 0.05, 0.30, motion)
                }
            }
            LyricMotion.set(spark, "opacity", Float(0))
            guard full.style == .full, words.indices.contains(index + 1) else { return }
            stars[index + 1].draw()
            fly(to: index + 1, landing: words[index + 1].start - time - lead, motion: full)
        }

        // The spark leaves before the next word and lands as it is sung, so the eye is already there.
        private func fly(to index: Int, landing: Double, motion: LyricMotion) {
            guard landing > 0.03, landing < 30, let link = links.first(where: { $0.main && $0.to == index }) else { return }
            let reach = min(0.30, max(0.05, landing * 0.72)), start = landing - reach
            let from = plan.points[index - 1], to = plan.points[index]
            draw(link, from: start, reach, motion)
            motion.ease(spark, "position", from: NSValue(point: from), to: NSValue(point: to), reach, delay: start, curve: .easeIn)
            motion.ease(spark, "transform.rotation.z", from: 0.0, to: Double.pi * (to.x > from.x ? -1.25 : 1.25), reach, delay: start, curve: .easeIn)
            motion.play([0, 1, 1, 0], [0, min(0.05, reach * 0.3), reach, reach + 0.06], on: spark, "opacity", from: start)
        }

        // New lines arrive bright and calm down.
        private func draw(_ link: Link, from start: Double, _ reach: Double, _ motion: LyricMotion) {
            link.layer.opacity = Self.level(0)
            motion.play([0, 1, 1, Self.level(0)], [0, 0.02, reach, reach + 0.9], on: link.layer, "opacity", from: start)
            for stroke in link.layer.sublayers ?? [] { motion.ease(stroke, "strokeEnd", from: 0, to: 1, reach, delay: start, curve: link.main ? .easeIn : .easeOut) }
        }
    }

    // MARK: One star

    @MainActor private final class Star {
        enum State: Equatable { case hidden, sung, past(Int) }
        let layer = CALayer()
        private(set) var state = State.hidden
        private let rays = [CAGradientLayer(), CAGradientLayer()]
        private let glow = CALayer()
        private let spark = CALayer()
        private let ring = CALayer()
        // Holds the letters and their glow, and swells while a word is held.
        private let body = CALayer()
        private let label = CALayer()
        private let halo = CALayer()
        private let small: CGFloat
        private let look: LyricLook
        private let unit: CGFloat
        private let text: String
        private let font: NSFont

        // In star steps.
        private static let ringSize = 2.65

        init(_ text: String, _ size: StarSize, look: LyricLook, unit: CGFloat, art: StarArt) {
            self.look = look
            self.unit = unit
            self.text = text
            font = StarPlan.font(text, size, look, unit)
            small = min(1, unit * size.rest / font.pointSize)
            layer.opacity = 0
            for (part, image, side) in [(glow, art.glow, 6.0), (spark, art.spark, 2.0)] {
                part.bounds.size = CGSize(width: unit * side, height: unit * side)
                part.contents = image
                part.minificationFilter = .trilinear
            }
            for (index, ray) in rays.enumerated() {
                ray.colors = [0, 0.10, 0.9, 0.10, 0].map { look.tint.withAlphaComponent($0).cgColor }
                ray.locations = [0, 0.28, 0.5, 0.72, 1]
                ray.startPoint = index == 0 ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
                ray.endPoint = index == 0 ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
                let long = unit * 15, thin = max(0.9, unit * 0.07)
                ray.bounds.size = index == 0 ? CGSize(width: long, height: thin) : CGSize(width: thin, height: long)
                ray.opacity = 0
            }
            let radius = unit * Self.ringSize
            let circle = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
            for (alpha, width) in [(0.16, max(1.6, unit * 0.32)), (1, max(0.9, unit * 0.09))] {
                let stroke = CAShapeLayer()
                stroke.path = circle
                stroke.fillColor = nil
                stroke.strokeColor = look.tint.withAlphaComponent(alpha).cgColor
                stroke.lineWidth = width
                ring.addSublayer(stroke)
            }
            ring.opacity = 0
            for part in [halo, label] { body.addSublayer(part) }
            for part in [ring, glow] + rays + [spark, body] { layer.addSublayer(part) }
        }

        // Words are drawn one step ahead, not all at once.
        func draw() {
            guard label.sublayers == nil else { return }
            let color = look.cover == nil ? look.tint.cgColor : NSColor.white.cgColor
            func hang(_ picture: TextPicture, _ content: CALayer, on parent: CALayer) {
                // A word hangs from its star by its top edge.
                content.anchorPoint = CGPoint(x: 0.5, y: 1 - (picture.size.height - picture.height) / 2 / picture.size.height)
                content.position = .zero
                parent.addSublayer(content)
            }
            if let picture = TextPicture.draw(text, font, color, scale: look.scale) { hang(picture, coverFilled(picture, look.cover), on: label) }
            if let soft = TextPicture.draw(text, font, look.tint.cgColor, scale: 1, blur: font.pointSize * 0.09) { hang(soft, soft.layer(), on: halo) }
        }

        // Past words fall back in three steps.
        private static let levels: [Float] = [0.84, 0.70, 0.56]

        func become(_ next: State, for length: Double, motion: LyricMotion) {
            guard next != state else { return }
            let before = state
            state = next
            draw()
            switch next {
            case .hidden:
                LyricMotion.set(layer, "opacity", Float(0))
            case .sung:
                motion.fade(layer, from: 0.35, to: 1, 0.06)
                // The spark lands and the star answers with a flash.
                motion.spring(spark, "transform.scale", from: 0.8, to: 1.05, 0.34, bounce: 0.42)
                motion.spring(glow, "transform.scale", from: 0.5, to: 1.05, 0.4)
                LyricMotion.set(glow, "opacity", Float(0.5))
                // The ring opens, and long rays flash and draw back.
                motion.spring(ring, "transform.scale", from: 0.4, to: 1, 0.42, bounce: 0.22)
                let moves = motion.style == .full
                LyricMotion.set(ring, "opacity", Float(0.55))
                if moves {
                    motion.play([1, 1, 0.55], [0, 0.25, 0.9], on: ring, "opacity", from: 0)
                    motion.play([1, 0.5], [0, 0.5], on: glow, "opacity", from: 0, curve: .easeOut)
                }
                for (index, ray) in rays.enumerated() {
                    let long = index == 0 ? "transform.scale.x" : "transform.scale.y"
                    LyricMotion.set(ray, "opacity", Float(0.75))
                    LyricMotion.set(ray, long, 0.44)
                    guard moves else { continue }
                    motion.play([0, 1, 0.75], [0, 0.09, 0.7], on: ray, "opacity", from: 0)
                    motion.play([0.3, 1, 0.44], [0, 0.11, 0.62], on: ray, long, from: 0, curve: .easeOut)
                }
                // The word comes into focus as it rises to its star.
                let place = -unit * StarSky.sungGap
                for part in [label, halo] {
                    motion.spring(part, "position.y", from: place - unit * 0.75, to: place, 0.36, bounce: 0.12)
                    motion.spring(part, "transform.scale", from: 0.86, to: 1, 0.36, bounce: 0.18)
                }
                motion.fade(label, from: 0, to: 1, 0.16, delay: 0.03)
                LyricMotion.set(halo, "opacity", Float(0.42))
                if moves { motion.play([0, 1, 0.42], [0, 0.10, 0.85], on: halo, "opacity", from: 0) }
                // A held word keeps growing a little, so the sky never stands still.
                LyricMotion.set(body, "transform.scale", 1)
                if moves, length > 0.45 {
                    let hold = min(4, length)
                    motion.ease(body, "transform.scale", from: 1, to: 1 + 0.045 * min(1.6, hold), hold + 0.1, delay: 0.12, curve: .linear)
                }
            case .past(let step):
                let level = Self.levels[min(step, Self.levels.count - 1)]
                guard before == .sung || before == .hidden else { return motion.fade(label, to: level, 0.6) }
                let pace = before == .sung ? 0.34 : 0
                if before == .hidden { LyricMotion.set(layer, "opacity", Float(1)) }
                motion.fade(ring, to: 0, 0.16)
                motion.ease(ring, "transform.scale", to: 1.18, 0.16)
                motion.spring(spark, "transform.scale", to: 0.44, pace + 0.01)
                motion.spring(glow, "transform.scale", to: 0.5, pace + 0.01)
                motion.fade(glow, to: 0.3, 0.3)
                for ray in rays { motion.fade(ray, to: 0, 0.2) }
                motion.fade(halo, to: 0, 0.2)
                // The glow shrinks together with its word.
                for part in [label, halo] {
                    motion.spring(part, "position.y", to: -unit * StarSky.restGap, pace + 0.01)
                    motion.spring(part, "transform.scale", to: small, pace + 0.01)
                }
                motion.spring(body, "transform.scale", to: 1, pace + 0.01)
                motion.fade(label, to: level, 0.26)
            }
        }
    }
}

// What a constellation needs to know about its words before any of them is drawn.
enum StarPlan {
    struct Entry: @unchecked Sendable {
        let word: Int
        let line: LyricScore.Line
        var content: LyricScore.Word { line.words[word] }
    }

    static func sizes(_ entries: [Entry]) -> [StarSize] {
        var sizes: [StarSize] = []
        for (index, entry) in entries.enumerated() where index == 0 || entry.line != entries[index - 1].line {
            sizes += StarSize.of(entry.line.words).dropFirst(entry.word)
        }
        return Array(sizes.prefix(entries.count))
    }

    // Very long words stay inside the screen.
    static func font(_ text: String, _ size: StarSize, _ look: LyricLook, _ unit: CGFloat) -> NSFont {
        let wanted = NSFont.systemFont(ofSize: unit * size.sung, weight: .heavy)
        let fit = look.size.width * 0.42 / max(1, TextPicture.width(of: text, wanted))
        return fit < 1 ? NSFont.systemFont(ofSize: wanted.pointSize * fit, weight: .heavy) : wanted
    }

    static func make(_ entries: [Entry], _ look: LyricLook, _ unit: CGFloat, after last: StarSky?) -> StarSky {
        let labels = zip(entries, sizes(entries)).map { entry, size -> StarSky.Label in
            let font = font(entry.content.text, size, look, unit)
            let small = min(1, unit * size.rest / font.pointSize)
            let sung = CGSize(width: TextPicture.width(of: entry.content.text, font), height: font.pointSize * 0.98)
            return StarSky.Label(sung: sung, rest: CGSize(width: sung.width * small, height: sung.height * small))
        }
        // Settings let people choose how far the stars spread.
        return StarSky.make(labels, in: look.size, unit: unit, spread: min(max(look.scatter, 0), 1), seed: entries.map(\.content.text), after: last)
    }
}

// Shared pictures, drawn once per color.
struct StarArt {
    let glow: CGImage?
    let spark: CGImage?

    // Stars have a bright center on dark backgrounds and a dark one on white.
    @MainActor init(tint: NSColor, light: NSColor, unit: CGFloat, scale: CGFloat) {
        func draw(_ points: CGFloat, _ body: (CGContext, CGFloat) -> Void) -> CGImage? {
            let pixels = max(8, min(2048, Int(points * scale)))
            guard let context = DisplayColors.context(width: pixels, height: pixels) else { return nil }
            context.translateBy(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2)
            body(context, CGFloat(pixels) / 2)
            return context.makeImage()
        }
        // Both pictures show a star whose radius is one step.
        glow = draw(unit * 6 * 1.15) { context, radius in
            let colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: DisplayColors.standard, colors: colors, locations: [0, 1]) else { return }
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
        }
        spark = draw(unit * 2 * 1.15) { context, radius in
            context.move(to: CGPoint(x: 0, y: radius))
            for (x, y) in [(1.0, 0.0), (0, -1), (-1, 0), (0, 1)] {
                context.addQuadCurve(to: CGPoint(x: radius * x, y: radius * y), control: .zero)
            }
            context.setFillColor(tint.blended(withFraction: 0.55, of: light)?.cgColor ?? tint.cgColor)
            context.fillPath()
        }
    }
}
