import AppKit
import QuartzCore

// Runs once per screen refresh, so motion stays even on 60 and 120 Hz displays.
@MainActor
final class DisplayTicker: NSObject {
    private var link: CADisplayLink?
    private let handler: (Double) -> Void

    init(view: NSView, handler: @escaping (Double) -> Void) {
        self.handler = handler
        super.init()
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    // Slow movement looks the same with fewer frames.
    func pace(_ frames: Float) {
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, frames), maximum: frames, preferred: frames)
    }

    // The link keeps its target alive until this call.
    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) { handler(link.targetTimestamp) }
}
