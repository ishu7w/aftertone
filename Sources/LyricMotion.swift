import AppKit
import QuartzCore

// Hands every movement to Core Animation, which draws at the display's own rate.
// The app only acts when a word or a line begins.
@MainActor
struct LyricMotion {
    enum Style { case full, reduced, none }
    var style: Style
    var rate = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)

    func spring(_ layer: CALayer, _ key: String, to value: Any, _ duration: Double = 0.5, bounce: CGFloat = 0, delay: Double = 0) {
        guard style == .full else { return Self.set(layer, key, value) }
        let spring = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
        spring.keyPath = key
        spring.duration = spring.settlingDuration
        run(spring, on: layer, key, to: value, delay: delay)
    }

    func ease(_ layer: CALayer, _ key: String, to value: Any, _ duration: Double, delay: Double = 0,
              curve: CAMediaTimingFunctionName = .easeOut) {
        guard style == .full else { return Self.set(layer, key, value) }
        let ease = CABasicAnimation(keyPath: key)
        ease.duration = duration
        ease.timingFunction = CAMediaTimingFunction(name: curve)
        run(ease, on: layer, key, to: value, delay: delay)
    }

    // Fades stay on with Reduce Motion, because nothing travels.
    func fade(_ layer: CALayer, to opacity: Float, _ duration: Double = 0.3, delay: Double = 0) {
        guard style != .none else { return Self.set(layer, "opacity", opacity) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        run(fade, on: layer, "opacity", to: opacity, delay: delay)
    }

    func remove(_ layer: CALayer, after duration: Double) {
        guard style != .none, duration > 0 else { return layer.removeFromSuperlayer() }
        fade(layer, to: 0, duration)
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

    private func run(_ animation: CABasicAnimation, on layer: CALayer, _ key: String, to value: Any, delay: Double) {
        animation.fromValue = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
        animation.toValue = value
        animation.preferredFrameRateRange = rate
        if delay > 0 {
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
            animation.fillMode = .backwards
        }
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

// Text drawn once into a picture, so moving, scaling and fading it costs the app nothing.
struct TextPicture {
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
    @MainActor static func draw(_ text: String, _ font: NSFont, _ color: CGColor, scale: CGFloat, blur: CGFloat = 0) -> TextPicture? {
        let line = line(text, font, color)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        guard width > 0 else { return nil }
        // Leave room for glyphs that reach past their own width.
        let pad = ceil(font.pointSize * 0.14 + blur * 2)
        let size = CGSize(width: ceil(width) + pad * 2, height: ceil(ascent + descent) + pad * 2)
        let scale = min(scale, 8192 / max(size.width, size.height))
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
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
