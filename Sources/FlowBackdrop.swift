import AppKit
import QuartzCore
import SwiftUI

// Four soft copies of the cover drift behind everything. Core Animation moves them, so the app stays idle.
struct FlowLayers: NSViewRepresentable {
    let texture: CGImage
    let moving: Bool

    func makeNSView(context: Context) -> FlowView { FlowView() }

    func updateNSView(_ view: FlowView, context: Context) {
        view.show(texture)
        view.move(moving)
    }
}

final class FlowView: NSView {
    // Sizes, turns and paths that never line up, so the pattern does not repeat visibly.
    private struct Path {
        let size: Double, start: Double, turn: Double
        let x: (reach: Double, period: Double, phase: Double), y: (reach: Double, period: Double, phase: Double)
    }
    private static let paths = [
        Path(size: 1.5, start: 0, turn: 120, x: (0.06, 71, 0), y: (0.05, 53, 1.57)),
        Path(size: 1.15, start: 90, turn: -72, x: (0.28, 41, 1), y: (0.24, 59, 3.27)),
        Path(size: 0.95, start: 200, turn: 51.4, x: (0.30, 37, 2.6), y: (0.26, 31, 5.99)),
        Path(size: 0.75, start: 40, turn: -40, x: (0.26, 29, 4.1), y: (0.30, 43, 8.54))
    ]
    private let blobs = paths.map { _ in CALayer() }
    private let group = CALayer()
    private var texture: CGImage?
    private var moving = false
    private var laidOut = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(group)
        blobs.forEach {
            $0.contentsGravity = .resizeAspectFill
            $0.masksToBounds = true
            group.addSublayer($0)
        }
        group.speed = 0
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ next: CGImage) {
        guard texture !== next else { return }
        let fades = texture != nil
        texture = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for blob in blobs {
            if fades {
                let fade = CABasicAnimation(keyPath: "contents")
                fade.fromValue = blob.contents
                fade.duration = 0.75
                // The group may be paused, and a paused layer would never finish its fade.
                if moving { blob.add(fade, forKey: "contents") }
            }
            blob.contents = next
        }
        CATransaction.commit()
    }

    func move(_ moving: Bool) {
        guard self.moving != moving else { return }
        self.moving = moving
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if moving { group.resume() } else { group.hold() }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        guard laidOut != bounds.size, bounds.width > 0 else { return }
        laidOut = bounds.size
        start()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Layers drop their animations when a view leaves its window.
        if window != nil, laidOut != .zero { start() }
    }

    private func start() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        group.frame = bounds
        let side = max(bounds.width, bounds.height)
        for (blob, path) in zip(blobs, Self.paths) {
            blob.bounds = CGRect(x: 0, y: 0, width: side * path.size, height: side * path.size)
            blob.position = CGPoint(x: bounds.midX, y: bounds.midY)
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = path.start * .pi / 180
            turn.toValue = path.start * .pi / 180 - (path.turn > 0 ? 2 : -2) * .pi
            add(turn, to: blob, every: abs(path.turn))
            for (key, wave, length) in [("position.x", path.x, bounds.width), ("position.y", path.y, bounds.height)] {
                let drift = CAKeyframeAnimation(keyPath: key)
                drift.values = (0...32).map { length * (0.5 + wave.reach * sin(Double($0) / 32 * 2 * .pi + wave.phase)) }
                drift.calculationMode = .linear
                add(drift, to: blob, every: wave.period)
            }
        }
    }

    private func add(_ animation: CAPropertyAnimation, to layer: CALayer, every period: Double) {
        animation.duration = period
        animation.repeatCount = .infinity
        // The movement is slow enough that more frames would look the same.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        layer.add(animation, forKey: animation.keyPath)
    }
}
