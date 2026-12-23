import AppKit
import QuartzCore
import SwiftUI

// A record drawn once. Core Animation turns the finished picture, so a spinning record costs the app nothing.
struct SpinningRecord: NSViewRepresentable {
    let artwork: NSImage?
    let size: CGFloat
    var label: CGFloat = 0.31
    let turning: Bool

    func makeNSView(context: Context) -> RecordView { RecordView() }

    func updateNSView(_ view: RecordView, context: Context) {
        view.show(artwork, size: size, label: label)
        view.turn(turning)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RecordView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class RecordView: NSView {
    // One turn every 18 seconds.
    private static let period = 18.0
    private let record = CALayer()
    private var artwork: NSImage?
    private var size = 0.0
    private var turning = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        record.contentsGravity = .resizeAspect
        layer?.addSublayer(record)
        setAccessibilityHidden(true)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        record.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        record.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    func show(_ artwork: NSImage?, size: CGFloat, label: CGFloat) {
        guard record.contents == nil || self.artwork !== artwork || self.size != size else { return }
        let changed = record.contents != nil && self.artwork !== artwork
        self.artwork = artwork
        self.size = size
        let renderer = ImageRenderer(content: OverlayRecord(artwork: artwork, size: size, label: label))
        renderer.scale = max(2, window?.backingScaleFactor ?? 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        record.contents = renderer.cgImage.map(DisplayColors.matched)
        CATransaction.commit()
        if changed {
            let fade = CATransition()
            fade.duration = 0.45
            record.add(fade, forKey: "cover")
        }
        needsLayout = true
    }

    func turn(_ turning: Bool) {
        guard self.turning != turning else { return }
        self.turning = turning
        spin()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Layers drop their animations when a view leaves its window.
        if window != nil, turning { spin() }
    }

    private func spin() {
        let key = "transform.rotation.z"
        let angle = (record.presentation()?.value(forKeyPath: key) as? Double) ?? (record.value(forKeyPath: key) as? Double) ?? 0
        // A paused record coasts to a stop like a real platter.
        let end = turning ? angle : angle - 0.12
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        record.setValue(end, forKeyPath: key)
        CATransaction.commit()
        let turn = CABasicAnimation(keyPath: key)
        turn.fromValue = angle
        turn.toValue = turning ? angle - 2 * Double.pi : end
        turn.duration = turning ? Self.period : 0.7
        if turning {
            turn.repeatCount = .infinity
            turn.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        } else {
            turn.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        record.add(turn, forKey: "turn")
    }
}

// Long names glide sideways to show their end, then return.
struct Marquee: NSViewRepresentable {
    let text: String
    let font: NSFont
    var opacity = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> MarqueeView { MarqueeView() }

    func updateNSView(_ view: MarqueeView, context: Context) {
        view.show(text, font: font, color: .white.withAlphaComponent(opacity), still: reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarqueeView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.textWidth, height: ceil(font.ascender - font.descender) + 1)
    }
}

final class MarqueeView: NSView {
    private let field = NSTextField(labelWithString: "")
    private let edge = CAGradientLayer()
    private var still = false
    private var shown: (width: CGFloat, text: String, still: Bool)?
    private(set) var textWidth: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        field.wantsLayer = true
        addSubview(field)
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        edge.colors = Self.fade(start: 1)
    }

    private static func fade(start: CGFloat) -> [CGColor] { [start, 1, 1, 0].map { CGColor(gray: 0, alpha: $0) } }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, font: NSFont, color: NSColor, still: Bool) {
        field.stringValue = text
        field.font = font
        field.textColor = color
        field.lineBreakMode = still ? .byTruncatingTail : .byClipping
        textWidth = ceil(field.intrinsicContentSize.width)
        self.still = still
        setAccessibilityLabel(text)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let extra = textWidth - bounds.width
        let moves = extra > 0 && !still && bounds.width > 0
        field.frame = CGRect(x: 0, y: 0, width: moves ? textWidth : bounds.width, height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.frame = bounds
        let share = 1 / max(60, bounds.width)
        edge.locations = [0, 14 * share, 1 - 22 * share, 1].map { NSNumber(value: $0) }
        layer?.mask = moves ? edge : nil
        CATransaction.commit()
        guard shown?.width != bounds.width || shown?.text != field.stringValue || shown?.still != still else { return }
        shown = (bounds.width, field.stringValue, still)
        glide(moves ? extra + 24 : 0)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        shown = nil
        needsLayout = true
    }

    private func glide(_ distance: CGFloat) {
        field.layer?.removeAnimation(forKey: "glide")
        edge.removeAnimation(forKey: "start")
        guard distance > 0 else { return }
        let travel = max(1.4, distance / 28), rest = 2.2
        let total = 2 * (travel + rest)
        let glide = CAKeyframeAnimation(keyPath: "transform.translation.x")
        glide.values = [0, 0, -distance, -distance, 0]
        glide.keyTimes = [0, rest / total, (rest + travel) / total, (2 * rest + travel) / total, 1].map { NSNumber(value: $0) }
        let ease = CAMediaTimingFunction(name: .easeInEaseOut)
        glide.timingFunctions = [ease, ease, ease, ease]
        glide.duration = total
        glide.repeatCount = .infinity
        glide.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        field.layer?.add(glide, forKey: "glide")
        // The left edge is soft only while part of the name is hidden there.
        let start = CAKeyframeAnimation(keyPath: "colors")
        start.values = [1, 1, 0, 0, 1].map { Self.fade(start: $0) }
        start.keyTimes = [0, rest / total, (rest + 0.4) / total, (total - 0.4) / total, 1].map { NSNumber(value: $0) }
        start.duration = total
        start.repeatCount = .infinity
        edge.add(start, forKey: "start")
    }
}
