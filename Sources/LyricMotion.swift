import AppKit
import QuartzCore

// Hands every movement to Core Animation, which draws at the display's own rate.
// The app only acts when a word or a line begins.
@MainActor
struct LyricMotion {
    enum Style { case full, reduced, none }
    var style: Style
    var rate = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)

    // A given start replaces wherever the layer is now.
    func spring(_ layer: CALayer, _ key: String, from start: Any? = nil, to value: Any, _ duration: Double = 0.5, bounce: CGFloat = 0, delay: Double = 0) {
        guard style == .full else { return Self.set(layer, key, value) }
        let spring = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
        spring.keyPath = key
        // Something already moving keeps its speed, so a new target bends the movement instead of restarting it.
        let speed = start == nil ? Self.speed(of: layer, key) : 0
        if speed != 0, let from = Self.number(layer.presentation()?.value(forKeyPath: key)), let to = Self.number(value), abs(to - from) > 0.0001 {
            spring.initialVelocity = min(24, max(-24, speed / (to - from)))
        }
        spring.duration = spring.settlingDuration
        run(spring, on: layer, key, from: start, to: value, delay: speed == 0 ? delay : 0)
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    // How fast a spring is moving this value right now, in its own units per second.
    static func speed(of layer: CALayer, _ key: String) -> Double {
        guard let spring = layer.animation(forKey: key) as? CASpringAnimation,
              let from = number(spring.fromValue), let to = number(spring.toValue) else { return 0 }
        let elapsed = layer.convertTime(CACurrentMediaTime(), from: nil) - spring.beginTime
        guard elapsed > 0, elapsed < spring.duration else { return 0 }
        let step = 0.0005
        return (to - from) * (remaining(elapsed - step, of: spring) - remaining(elapsed + step, of: spring)) / (2 * step)
    }

    // The share of the distance a spring still has to travel. Core Animation uses the same formula.
    static func remaining(_ time: Double, of spring: CASpringAnimation) -> Double {
        let pull = sqrt(spring.stiffness / spring.mass)
        let drag = spring.damping / (2 * sqrt(spring.stiffness * spring.mass))
        let push = Double(spring.initialVelocity)
        guard drag < 0.9999 else { return exp(-pull * time) * (1 + (pull - push) * time) }
        let swing = pull * sqrt(1 - drag * drag)
        let slope = (drag * pull - push) / swing
        return exp(-drag * pull * time) * (cos(swing * time) + slope * sin(swing * time))
    }

    // Plays a prepared movement that belongs to a moment in the song, even one that has already begun.
    func play(_ values: [Any], _ times: [Double], on layer: CALayer, _ key: String, name: String? = nil, from start: Double,
              curve: CAMediaTimingFunctionName = .linear) {
        guard let first = times.first, let last = times.last, last > first else { return }
        let track = CAKeyframeAnimation(keyPath: key)
        track.values = values
        track.keyTimes = times.map { NSNumber(value: ($0 - first) / (last - first)) }
        track.timingFunctions = Array(repeating: CAMediaTimingFunction(name: curve), count: max(0, times.count - 1))
        track.duration = last - first
        track.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + start + first
        track.fillMode = .backwards
        track.preferredFrameRateRange = rate
        layer.add(track, forKey: name ?? key)
    }

    func ease(_ layer: CALayer, _ key: String, from start: Any? = nil, to value: Any, _ duration: Double, delay: Double = 0,
              curve: CAMediaTimingFunctionName = .easeOut) {
        guard style == .full else { return Self.set(layer, key, value) }
        let ease = CABasicAnimation(keyPath: key)
        ease.duration = duration
        ease.timingFunction = CAMediaTimingFunction(name: curve)
        run(ease, on: layer, key, from: start, to: value, delay: delay)
    }

    // Fades stay on with Reduce Motion, because nothing travels.
    func fade(_ layer: CALayer, from start: Float? = nil, to opacity: Float, _ duration: Double = 0.3, delay: Double = 0,
              curve: CAMediaTimingFunctionName = .easeInEaseOut) {
        guard style != .none else { return Self.set(layer, "opacity", opacity) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: curve)
        run(fade, on: layer, "opacity", from: start, to: opacity, delay: delay)
    }

    func remove(_ layer: CALayer, after duration: Double, curve: CAMediaTimingFunctionName = .easeInEaseOut) {
        guard style != .none, duration > 0 else { return layer.removeFromSuperlayer() }
        fade(layer, to: 0, duration, curve: curve)
        Self.discard(layer, after: duration + 0.05)
    }

    // Words that were fading out when the music paused. They stay until it plays again.
    private static let waiting = NSHashTable<CALayer>.weakObjects()

    private static func discard(_ layer: CALayer, after duration: Double) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            // Without apply, Core Animation cross-fades the whole picture each time a word leaves.
            if layer.isHeld { waiting.add(layer) } else { apply { layer.removeFromSuperlayer() } }
        }
    }

    static func resumeFading() {
        let layers = waiting.allObjects
        waiting.removeAllObjects()
        layers.forEach { discard($0, after: 0.6) }
    }

    static func set(_ layer: CALayer, _ key: String, _ value: Any) {
        layer.removeAnimation(forKey: key)
        layer.setValue(value, forKeyPath: key)
    }

    private func run(_ animation: CABasicAnimation, on layer: CALayer, _ key: String, from start: Any? = nil, to value: Any, delay: Double) {
        animation.fromValue = start ?? layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
        animation.toValue = value
        animation.preferredFrameRateRange = rate
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.fillMode = .backwards
        layer.setValue(value, forKeyPath: key)
        layer.add(animation, forKey: key)
    }

    // Groups changes into one commit and stops Core Animation adding movement of its own.
    static func apply(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}

// A curve through every point that never turns back, so light glides from word to word without sudden changes of speed.
struct SmoothPath {
    let times: [Double]
    let values: [Double]
    private let slopes: [Double]

    init(_ times: [Double], _ values: [Double]) {
        self.times = times
        self.values = values
        let count = times.count
        guard count > 1 else { slopes = Array(repeating: 0, count: count); return }
        // Written step by step: older compilers give up on this as one expression.
        let steps: [Double] = (1..<count).map { (index: Int) -> Double in
            let rise: Double = values[index] - values[index - 1]
            let run: Double = times[index] - times[index - 1]
            return rise / max(0.001, run)
        }
        var slopes = [steps[0]]
        for index in 1..<max(1, count - 1) {
            let before = steps[index - 1], after = steps[index]
            // The harmonic mean stays near the slower side, which keeps the curve from overshooting.
            slopes.append(before * after <= 0 ? 0 : 2 * before * after / (before + after))
        }
        if count > 2 { slopes.append(steps[count - 2]) } else { slopes.append(steps[0]) }
        self.slopes = slopes
    }

    func value(at time: Double) -> Double {
        guard let first = times.first, let last = times.last, time > first else { return values.first ?? 0 }
        guard time < last else { return values.last ?? 0 }
        let index = max(1, times.firstIndex { $0 > time } ?? times.count - 1)
        let length = max(0.001, times[index] - times[index - 1])
        let part = (time - times[index - 1]) / length
        let square = part * part
        let cube = square * part
        let start = (2 * cube - 3 * square + 1) * values[index - 1] + (cube - 2 * square + part) * length * slopes[index - 1]
        let end = (3 * square - 2 * cube) * values[index] + (cube - square) * length * slopes[index]
        return start + end
    }

    // Close enough together that straight steps between them look curved.
    func samples(every step: Double = 0.05) -> (times: [Double], values: [Double]) {
        guard let first = times.first, let last = times.last, last > first else { return (times, values) }
        let count = min(240, max(2, Int(((last - first) / step).rounded(.up)) + 1))
        let moments = (0..<count).map { first + (last - first) * Double($0) / Double(count - 1) }
        return (moments, moments.map(value))
    }
}

// Text drawn once into a picture, so moving, scaling and fading it costs the app nothing.
struct TextPicture: @unchecked Sendable {
    // Everything that decides how a picture looks. Pictures needed soon are drawn away from the interface.
    struct Order: @unchecked Sendable {
        let text: String
        let font: NSFont
        let color: CGColor
        let scale: CGFloat
        var blur: CGFloat = 0
        private let space = DisplayColors.space

        init(text: String, font: NSFont, color: CGColor, scale: CGFloat, blur: CGFloat = 0) {
            (self.text, self.font, self.color, self.scale, self.blur) = (text, font, color, scale, blur)
        }

        fileprivate var key: String {
            let shade = (color.components ?? []).map { "\($0)" }.joined(separator: ",")
            return "\(text)|\(font.fontName)|\(font.pointSize)|\(shade)|\(scale)|\(blur)|\(CFHash(space))"
        }
    }

    // Keeps the pictures that were used last. A full NSCache also drops new ones, and then words are drawn while people wait.
    private final class Shelf: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String: (picture: TextPicture, cost: Int, turn: Int)] = [:]
        private var total = 0
        private var turn = 0

        func take(_ key: String) -> TextPicture? {
            lock.withLock {
                turn += 1
                kept[key]?.turn = turn
                return kept[key]?.picture
            }
        }

        func keep(_ picture: TextPicture, _ key: String) {
            let cost = picture.image.bytesPerRow * picture.image.height
            lock.withLock {
                turn += 1
                total += cost - (kept.updateValue((picture, cost, turn), forKey: key)?.cost ?? 0)
                while total > 24 << 20, kept.count > 1, let oldest = kept.min(by: { $0.value.turn < $1.value.turn }) {
                    kept[oldest.key] = nil
                    total -= oldest.value.cost
                }
            }
        }
    }

    private static let ready = Shelf()

    static func prepare(_ orders: [Order]) {
        for order in orders {
            if Task.isCancelled { return }
            _ = draw(order)
        }
    }

    static func draw(_ order: Order) -> TextPicture? {
        let key = order.key
        if let kept = ready.take(key) { return kept }
        guard let picture = make(order) else { return nil }
        ready.keep(picture, key)
        return picture
    }

    static func draw(_ text: String, _ font: NSFont, _ color: CGColor, scale: CGFloat, blur: CGFloat = 0) -> TextPicture? {
        draw(Order(text: text, font: font, color: color, scale: scale, blur: blur))
    }

    let image: CGImage
    let size: CGSize
    let width: CGFloat
    let height: CGFloat

    static func line(_ text: String, _ font: NSFont, _ color: CGColor = .white) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            .kern: font.pointSize > 60 ? -font.pointSize * 0.012 : 0
        ]))
    }

    static func width(of text: String, _ font: NSFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, font), nil, nil, nil))
    }

    // Blur is a Gaussian shadow of the text, without the text itself.
    private static func make(_ order: Order) -> TextPicture? {
        let (font, color, blur) = (order.font, order.color, order.blur)
        let line = line(order.text, font, color)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        guard width > 0 else { return nil }
        // Leave room for glyphs that reach past their own width.
        let pad = ceil(font.pointSize * 0.14 + blur * 2)
        let size = CGSize(width: ceil(width) + pad * 2, height: ceil(ascent + descent) + pad * 2)
        let scale = min(order.scale, 8192 / max(size.width, size.height))
        guard let context = DisplayColors.context(width: Int(size.width * scale), height: Int(size.height * scale)) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.textPosition = CGPoint(x: pad, y: pad + descent)
        if blur > 0 {
            let away = size.height * 2
            context.setShadow(offset: CGSize(width: 0, height: -away * scale), blur: blur * scale * 2, color: color)
            context.textPosition.y += away
        }
        CTLineDraw(line, context)
        return context.makeImage().map { TextPicture(image: $0, size: size, width: width, height: ascent + descent) }
    }

    @MainActor func layer() -> CALayer {
        let layer = CALayer()
        layer.bounds.size = size
        layer.contents = image
        layer.minificationFilter = .trilinear
        layer.magnificationFilter = .linear
        layer.actions = ["contents": NSNull()]
        return layer
    }
}

// Three dots fill in turn and count down to the next line.
@MainActor
final class CountdownDots {
    let layer = CALayer()
    private let dots: [CALayer]

    init(size: CGFloat, color: CGColor) {
        dots = (0..<3).map { index in
            let dot = CALayer()
            dot.bounds.size = CGSize(width: size, height: size)
            dot.cornerRadius = size / 2
            dot.backgroundColor = color
            dot.position.x = CGFloat(index - 1) * size * 1.9
            dot.opacity = 0.22
            return dot
        }
        dots.forEach(layer.addSublayer)
        layer.opacity = 0
    }

    func run(elapsed: Double, length: Double, motion: LyricMotion) {
        motion.fade(layer, to: 1, 0.4)
        let now = layer.convertTime(CACurrentMediaTime(), from: nil) - elapsed
        // Finish a moment early, so the last dot is full before the voice returns.
        let share = max(0.2, (length - 0.6) / 3)
        for (index, dot) in dots.enumerated() {
            for (key, from, to) in [("opacity", 0.22, 1.0), ("transform.scale", 0.86, 1.08)] {
                if motion.style == .reduced, key != "opacity" { continue }
                let fill = CABasicAnimation(keyPath: key)
                fill.fromValue = from
                fill.toValue = to
                fill.beginTime = now + share * Double(index)
                fill.duration = share
                fill.fillMode = .both
                fill.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                dot.setValue(to, forKeyPath: key)
                dot.add(fill, forKey: "fill." + key)
            }
        }
    }

    func leave(_ motion: LyricMotion) {
        motion.spring(layer, "transform.scale", to: 1.35, 0.3)
        motion.remove(layer, after: 0.22)
    }
}

extension CALayer {
    var isHeld: Bool { speed == 0 || superlayer?.isHeld == true }

    // Stops every animation inside the layer exactly where it is.
    func hold() {
        guard speed != 0 else { return }
        timeOffset = convertTime(CACurrentMediaTime(), from: nil)
        speed = 0
    }

    func resume() {
        guard speed == 0 else { return }
        let held = timeOffset
        speed = 1
        timeOffset = 0
        beginTime = 0
        beginTime = convertTime(CACurrentMediaTime(), from: nil) - held
    }
}

// Something worked out in the background before it is needed. Asking early waits for it, or does the work itself.
final class Prepared<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var work: (() -> Value)?
    private var result: Value?

    init(_ work: @escaping () -> Value) {
        self.work = work
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in _ = self?.value }
    }

    var value: Value {
        lock.withLock {
            if let result { return result }
            let made = work!()
            result = made
            work = nil
            return made
        }
    }
}
