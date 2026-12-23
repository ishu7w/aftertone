import QuartzCore
import SwiftUI

// Core Animation repeats the wave on its own. The app does no work per frame while music plays.
struct PlaybackBars: NSViewRepresentable {
    let playing: Bool
    let tint: Color
    let lowPower: Bool

    func makeNSView(context: Context) -> BarsView { BarsView() }

    func updateNSView(_ view: BarsView, context: Context) {
        view.update(playing: playing, tint: NSColor(tint).cgColor, lowPower: lowPower)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BarsView, context: Context) -> CGSize? {
        CGSize(width: 20, height: 15)
    }

    final class BarsView: NSView {
        private var bars: [CALayer] = []
        private var state: (playing: Bool, lowPower: Bool)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars = (0..<5).map { index in
                let bar = CALayer()
                bar.bounds = CGRect(x: 0, y: 0, width: 2.3, height: 7.5)
                bar.position = CGPoint(x: 1.75 + Double(index) * 4.3, y: 7.5)
                bar.cornerRadius = 1.15
                layer?.addSublayer(bar)
                return bar
            }
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Layers drop their animations when a view leaves its window.
            if window != nil, let state { animate(playing: state.playing, lowPower: state.lowPower) }
        }

        func update(playing: Bool, tint: CGColor, lowPower: Bool) {
            for bar in bars where bar.backgroundColor != tint { bar.backgroundColor = tint }
            guard state?.playing != playing || state?.lowPower != lowPower else { return }
            state = (playing, lowPower)
            animate(playing: playing, lowPower: lowPower)
        }

        private func animate(playing: Bool, lowPower: Bool) {
            for (index, bar) in bars.enumerated() {
                let height = bar.presentation()?.bounds.height ?? 7.5
                bar.removeAllAnimations()
                func glide(to end: Double) {
                    let glide = CABasicAnimation(keyPath: "bounds.size.height")
                    glide.fromValue = height
                    glide.toValue = end
                    glide.duration = 0.25
                    glide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    bar.add(glide, forKey: "glide")
                }
                guard playing else {
                    glide(to: 7.5)
                    continue
                }
                let wave = CAKeyframeAnimation(keyPath: "bounds.size.height")
                wave.values = (0...24).map { (step: Int) -> Double in
                    let turn: Double = Double(step) / 24 * 2 * Double.pi
                    let lift: Double = (sin(turn + Double(index) * 1.9) + 1) / 2
                    return 4 + 10 * sqrt(lift)
                }
                // Each bar rises to its place in the wave before it starts to move with it.
                glide(to: 4 + 10 * sqrt((sin(Double(index) * 1.9) + 1) / 2))
                wave.beginTime = bar.convertTime(CACurrentMediaTime(), from: nil) + 0.25
                wave.duration = 2 * .pi / Double(8 + index)
                wave.repeatCount = .infinity
                wave.preferredFrameRateRange = lowPower ? CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
                    : CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
                bar.add(wave, forKey: "wave")
            }
        }
    }
}
