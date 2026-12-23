import AppKit
import os
import QuartzCore

// Light around the screen. Kicks light the whole figure in the cover's main color, and snares light a part of it
// in the second color. Core Animation draws every flash, so the app only works for a moment at each beat.
final class GlowView: NSView {
    // One color of the light. The shape layers grow and shrink from the screen's edge.
    private struct Figure {
        let light = CALayer()
        var shapes: [(layer: CAGradientLayer, axis: String)] = []
        // Where the bright side of the rim points.
        var angle = 0.0
    }

    private var style = ""
    private var tint = NSColor.clear
    private var companion = NSColor.clear
    private var thickness: CGFloat = -1
    private var resting: Float = -1
    private var body: Float = 0
    private var main = Figure()
    private var accent = Figure()
    // One count for every display and every new window, or a second display or a preview could go past the limit.
    private static var limiter = FlashLimiter()
    private var flashes = 0
    private var settles = 0
    private var built = CGSize.zero
    var physicalNotch = CGSize.zero
    private var notch = CGSize.zero
    private var outlines: [CALayer] = []
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if built != bounds.size { rebuild() }
    }

    func update(style: String, tint: NSColor, companion: NSColor, thickness: CGFloat, resting: CGFloat, island: CGSize?) {
        let notch = physicalNotch.height > 0 ? (island ?? CGSize(width: physicalNotch.width + 14, height: physicalNotch.height)) : .zero
        let level = Float(min(1, max(0, resting)))
        let steadyChanged = (self.resting > 0) != (level > 0)
        let recolor = self.tint != tint || self.companion != companion || (style == "Rim" && steadyChanged)
        self.tint = tint
        self.companion = companion
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let levelChanged = self.resting != level
        self.resting = level
        if style == "Rim", self.style == style, abs(self.thickness - thickness) <= 0.001, self.notch != notch, !recolor {
            self.notch = notch
            followIsland()
        } else if self.style != style || abs(self.thickness - thickness) > 0.001 || (style == "Rim" && self.notch != notch) {
            if self.style == style, self.notch != .zero { layer?.add(CATransition(), forKey: "outline") }
            self.style = style
            self.thickness = thickness
            self.notch = notch
            rebuild()
        } else if recolor {
            // Cross-fade between covers instead of switching at once.
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.7)
            for shape in main.shapes { shape.layer.colors = colors(tint) }
            for shape in accent.shapes { shape.layer.colors = colors(companion) }
            CATransaction.commit()
        }
        if levelChanged {
            body = 0
            settle(over: 0.3)
        }
    }

    // The light moves to the Island's new outline. The outline is drawn away from the interface, and running flashes go on.
    private func followIsland() {
        let rim = Rim(size: bounds.size, notch: notch, thickness: thickness)
        Task { [weak self] in
            guard let picture = await Task.detached(priority: .userInitiated, operation: { rim.picture }).value,
                  let self, self.style == "Rim", rim == Rim(size: self.bounds.size, notch: self.notch, thickness: self.thickness) else { return }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            self.outlines.forEach { $0.contents = picture }
            CATransaction.commit()
        }
    }

    // A faint light between beats that follows the loudness of the song.
    func follow(_ level: Float, brightness: CGFloat) {
        guard resting <= 0 else { return }
        let next = level * level * 0.2 * Float(brightness)
        // Small changes are not worth waking the display for.
        guard abs(next - body) > 0.02 || (next == 0 && body != 0) else { return }
        body = next
        settle(over: 0.5)
    }

    func flash(_ beat: Beat, brightness: CGFloat, after delay: Double = 0) {
        let now = CACurrentMediaTime()
        let wanted = Float(brightness) * (0.34 + 0.66 * beat.strength) * (beat.kind == .snare ? 0.85 : 1)
        var peak = min(1, Self.limiter.limit(wanted, at: now + delay))
        if reduceMotion { peak *= 0.6 }
        let figure = beat.kind == .kick ? main : accent
        // Light fades before the next beat, so fast songs flicker less and slow songs breathe.
        let length = min(1.3, (0.16 + beat.spacing * 0.72) * (beat.drop ? 1.6 : 1) * (reduceMotion ? 1.4 : 1))
        let rise = reduceMotion ? 0.14 : 0.035
        flashes &+= 1
        let start = figure.light.convertTime(now, from: nil) + delay

        let glow = CAKeyframeAnimation(keyPath: "opacity")
        // Written step by step: older compilers give up on this as one expression.
        var levels: [Float] = [0, peak]
        var times: [Double] = [0, rise]
        for step in 1...8 {
            let part = Double(step) / 8
            levels.append(peak * Float(exp(-part * 3.6)))
            times.append(rise + (length - rise) * part * 0.97)
        }
        levels.append(0)
        times.append(length)
        glow.values = levels
        glow.keyTimes = times.map { NSNumber(value: $0 / length) }
        glow.duration = length
        glow.beginTime = start
        // Flashes add to the light already there, so an early beat never cuts the last one off.
        glow.isAdditive = true
        // The whole screen is put together again for every frame of the light, so Low Power Mode uses half as many.
        let frames: Float = PowerSaving.wanted ? 30 : 60
        let pace = CAFrameRateRange(minimum: frames / 2, maximum: frames, preferred: frames)
        glow.preferredFrameRateRange = pace
        figure.light.add(glow, forKey: "flash\(flashes % 4)")
        guard !reduceMotion else { return }

        if style == "Rim" {
            turn(beat.kind, by: beat.drop ? 0.25 : 0.08, over: length, at: start, pace: pace)
        } else {
            let push = CGFloat(0.12 + 0.2 * beat.strength) * (beat.drop ? 1.5 : 1)
            var pushes: [CGFloat] = [0, push]
            var moments: [NSNumber] = [0, 0.05]
            for step in 1...6 {
                let part = Double(step) / 6
                pushes.append(push * CGFloat(exp(-part * 3.4)))
                moments.append(NSNumber(value: 0.05 + 0.93 * part))
            }
            pushes.append(0)
            moments.append(1)
            for shape in figure.shapes {
                let swell = CAKeyframeAnimation(keyPath: shape.axis)
                swell.values = pushes
                swell.keyTimes = moments
                swell.duration = length
                swell.beginTime = start
                swell.isAdditive = true
                swell.preferredFrameRateRange = pace
                shape.layer.add(swell, forKey: "swell\(flashes % 4)")
            }
        }
    }

    // Shows one bar: kick, snare, kick, snare.
    func preview(brightness: CGFloat) {
        for (index, kind) in [Beat.Kind.kick, .snare, .kick, .snare].enumerated() {
            flash(Beat(kind: kind, strength: index == 2 ? 1 : 0.85, spacing: 0.46), brightness: brightness, after: Double(index) * 0.46)
        }
    }

    // The bright side of the rim moves on with each beat.
    private func turn(_ kind: Beat.Kind, by step: Double, over length: Double, at start: Double, pace: CAFrameRateRange) {
        guard let shape = (kind == .kick ? main : accent).shapes.first else { return }
        let from = kind == .kick ? main.angle : accent.angle
        let to = from + step * 2 * .pi
        if kind == .kick { main.angle = to } else { accent.angle = to }
        let turn = CAKeyframeAnimation(keyPath: "endPoint")
        turn.values = (0...8).map { NSValue(point: Self.point(at: from + (to - from) * (1 - pow(1 - Double($0) / 8, 3)))) }
        turn.duration = length
        turn.beginTime = start
        turn.preferredFrameRateRange = pace
        turn.fillMode = .both
        turn.isRemovedOnCompletion = false
        shape.layer.add(turn, forKey: "turn")
    }

    private static func point(at angle: Double) -> CGPoint {
        CGPoint(x: 0.5 + cos(angle) * 0.5, y: 0.5 + sin(angle) * 0.5)
    }

    // A steady rim is one line, so the second color would only cover the first.
    private var accentLevel: Float { resting > 0 ? (style == "Rim" ? 0 : resting) : body * 0.7 }

    private func settle(over duration: Double) {
        for (layer, level) in [(main.light, max(resting, body)), (accent.light, accentLevel)] {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let from = layer.opacity
            layer.opacity = level
            CATransaction.commit()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from - level
            fade.toValue = 0
            fade.isAdditive = true
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            fade.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
            layer.add(fade, forKey: "settle\(settles % 4)")
        }
        settles &+= 1
    }

    private func colors(_ color: NSColor) -> [CGColor] {
        if style == "Rim" {
            // A steady rim is one color. A rim that follows the beat has a bright side.
            let stops: [CGFloat] = resting > 0 ? [1, 1, 1, 1, 1] : [0.2, 0.7, 1, 0.7, 0.2]
            return stops.map { color.withAlphaComponent($0).cgColor }
        }
        // Follow a soft falloff. Three stops leave a visible band across the screen.
        return [1, 0.62, 0.34, 0.15, 0.045, 0].map { color.withAlphaComponent($0).cgColor }
    }

    private func rebuild() {
        guard let layer, bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        main.light.removeFromSuperlayer()
        accent.light.removeFromSuperlayer()
        main = Figure(angle: main.angle)
        accent = Figure(angle: main.angle + .pi)
        built = bounds.size
        outlines = []
        let width = bounds.width
        let height = bounds.height
        // The light is drawn short of its full reach, because each beat pushes it further in.
        let reach = (12 + thickness * 146) * 1.4
        switch style {
        case "Rim":
            let mask = Rim(size: bounds.size, notch: notch, thickness: thickness).picture
            for second in [false, true] {
                let sweep = CAGradientLayer()
                sweep.type = .conic
                sweep.frame = bounds
                sweep.startPoint = CGPoint(x: 0.5, y: 0.5)
                sweep.endPoint = Self.point(at: second ? accent.angle : main.angle)
                sweep.locations = [0, 0.25, 0.5, 0.75, 1]
                sweep.colors = colors(second ? companion : tint)
                let cut = CALayer()
                cut.frame = bounds
                cut.contents = mask
                sweep.mask = cut
                outlines.append(cut)
                if second { accent.shapes.append((sweep, "")) } else { main.shapes.append((sweep, "")) }
            }
        case "Corners":
            let size = reach * 5.6
            for corner in [CGPoint(x: 0, y: 0), CGPoint(x: width, y: 0), CGPoint(x: 0, y: height), CGPoint(x: width, y: height)] {
                main.shapes.append((pool(at: corner, size: CGSize(width: size, height: size), tint), "transform.scale"))
                // The second color answers from the top.
                if corner.y > 0 { accent.shapes.append((pool(at: corner, size: CGSize(width: size, height: size), companion), "transform.scale")) }
            }
        case "Sides":
            for x in [0, width] {
                main.shapes.append((pool(at: CGPoint(x: x, y: height / 2), size: CGSize(width: reach * 1.8, height: height * 0.88), tint), "transform.scale"))
                accent.shapes.append((pool(at: CGPoint(x: x, y: height / 2), size: CGSize(width: reach * 1.9, height: height * 0.46), companion), "transform.scale"))
            }
        default:
            let depth = reach * 0.86
            for vertical in [true, false] {
                for far in [false, true] {
                    main.shapes.append(edge(vertical: vertical, far: far, depth: depth, tint))
                    // The second color answers from the sides.
                    if vertical { accent.shapes.append(edge(vertical: true, far: far, depth: depth, companion)) }
                }
            }
        }
        for figure in [main, accent] {
            figure.light.frame = bounds
            figure.shapes.forEach { figure.light.addSublayer($0.layer) }
            layer.addSublayer(figure.light)
        }
        main.light.opacity = max(resting, body, 0)
        accent.light.opacity = accentLevel
    }

    private func pool(at center: CGPoint, size: CGSize, _ color: NSColor) -> CAGradientLayer {
        let gradient = CAGradientLayer()
        gradient.type = .radial
        gradient.bounds = CGRect(origin: .zero, size: size)
        gradient.position = center
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.colors = colors(color)
        gradient.locations = Self.falloff
        return gradient
    }

    private func edge(vertical: Bool, far: Bool, depth: CGFloat, _ color: NSColor) -> (layer: CAGradientLayer, axis: String) {
        let gradient = CAGradientLayer()
        let near: CGFloat = far ? 1 : 0
        let start = vertical ? CGPoint(x: near, y: 0.5) : CGPoint(x: 0.5, y: near)
        gradient.anchorPoint = start
        gradient.bounds = CGRect(x: 0, y: 0, width: vertical ? depth : bounds.width, height: vertical ? bounds.height : depth)
        gradient.position = CGPoint(x: vertical ? near * bounds.width : bounds.midX, y: vertical ? bounds.midY : near * bounds.height)
        gradient.startPoint = start
        gradient.endPoint = vertical ? CGPoint(x: 1 - near, y: 0.5) : CGPoint(x: 0.5, y: 1 - near)
        gradient.colors = colors(color)
        gradient.locations = Self.falloff
        return (gradient, vertical ? "transform.scale.x" : "transform.scale.y")
    }

    private static let falloff: [NSNumber] = [0, 0.14, 0.32, 0.55, 0.78, 1]
}

// The outline of the screen and the Island as a soft line.
private struct Rim: Hashable, Sendable {
    let size: CGSize
    let notch: CGSize
    let thickness: CGFloat

    // A song switches between two outlines, so the last few are kept.
    private static let known = OSAllocatedUnfairLock<[(rim: Rim, picture: CGImage)]>(uncheckedState: [])

    var picture: CGImage? {
        if let old = Self.known.withLockUnchecked({ $0.first { $0.rim == self }?.picture }) { return old }
        guard let made = draw() else { return nil }
        Self.known.withLockUnchecked { $0 = Array($0.suffix(3)) + [(self, made)] }
        return made
    }

    // The soft outline is drawn once into a picture. Stroking it live cost eleven wide lines on every frame.
    private func draw() -> CGImage? {
        // Half size is enough for a blur. Half floats keep the faint outer part from showing steps.
        let detail = 0.5
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(data: nil, width: Int(size.width * detail), height: Int(size.height * detail),
                                      bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        context.scaleBy(x: detail, y: detail)
        let path = outline
        let scale = 0.72 + thickness * 0.8
        let core = 4.5 * scale, reach = 112 * scale
        var painted = 0.0
        let steps = 44
        for step in 0..<steps {
            // Closer together near the bright line.
            let distance = core + (reach - core) * pow(1 - Double(step) / Double(steps - 1), 1.7)
            let away = distance - core
            let taper = 1 - pow(away / (reach - core), 2)
            let wanted = away <= 0 ? 1 : (0.5 * exp(-away / (6 * scale)) + 0.36 * exp(-away / (30 * scale))) * taper
            guard wanted > painted else { continue }
            context.addPath(path)
            context.setStrokeColor(red: 1, green: 1, blue: 1, alpha: (wanted - painted) / (1 - painted))
            context.setLineWidth(distance * 2)
            context.strokePath()
            painted = wanted
        }
        return context.makeImage()
    }

    private var outline: CGPath {
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
        let radius: CGFloat = 10
        let notchHalf = min(rect.width * 0.20, notch.width / 2)
        let notchDepth = min(rect.height * 0.08, notch.height)
        let shoulder = min(10, notchDepth * 0.25)
        let lowerRadius = min(13 + max(0, notchDepth - 38) / 130 * 15, notchDepth / 2)
        let mid = rect.midX
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        if notchHalf > shoulder + lowerRadius && notchDepth > 0 {
            let left = mid - notchHalf + shoulder
            let right = mid + notchHalf - shoulder
            path.addLine(to: CGPoint(x: mid - notchHalf, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - shoulder),
                              control: CGPoint(x: left, y: rect.maxY))
            path.addLine(to: CGPoint(x: left, y: rect.maxY - notchDepth + lowerRadius))
            path.addQuadCurve(to: CGPoint(x: left + lowerRadius, y: rect.maxY - notchDepth),
                              control: CGPoint(x: left, y: rect.maxY - notchDepth))
            path.addLine(to: CGPoint(x: right - lowerRadius, y: rect.maxY - notchDepth))
            path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - notchDepth + lowerRadius),
                              control: CGPoint(x: right, y: rect.maxY - notchDepth))
            path.addLine(to: CGPoint(x: right, y: rect.maxY - shoulder))
            path.addQuadCurve(to: CGPoint(x: mid + notchHalf, y: rect.maxY),
                              control: CGPoint(x: right, y: rect.maxY))
        }
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.closeSubpath()
        return path
    }
}
