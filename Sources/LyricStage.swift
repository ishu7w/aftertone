import AppKit
import SwiftUI

// Follows playback and tells a lyric scene when each line or word begins.
struct LyricStage: NSViewRepresentable {
    let score: LyricScore
    let look: LyricLook
    let playing: Bool
    // Changes when playback jumps, so the stage finds its place again.
    let clock: Int
    let offset: Double
    let restsWhenCovered: Bool
    let position: @MainActor () -> Double

    func makeNSView(context: Context) -> StageView { StageView() }
    func updateNSView(_ view: StageView, context: Context) { view.update(self) }

    @MainActor final class StageView: NSView {
        private var input: LyricStage?
        private var scene: LyricScene?
        private var drawn: (score: LyricScore, look: LyricLook)?
        private var moment: LyricScore.Moment?
        private var follower: Task<Void, Never>?
        private var coverObserver: NSObjectProtocol?
        private var frozen = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel("Lyrics")
        }

        required init?(coder: NSCoder) { nil }

        deinit {
            follower?.cancel()
            if let coverObserver { NotificationCenter.default.removeObserver(coverObserver) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(_ next: LyricStage) {
            let before = input
            input = next
            guard before?.score != next.score || before?.look != next.look || before?.playing != next.playing
                    || before?.clock != next.clock || before?.offset != next.offset || follower == nil else { return }
            restart()
        }

        override func setFrameSize(_ size: NSSize) {
            let changed = size != frame.size
            super.setFrameSize(size)
            if changed { restart() }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            restart()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let coverObserver { NotificationCenter.default.removeObserver(coverObserver) }
            coverObserver = nil
            guard let window else {
                follower?.cancel()
                follower = nil
                return
            }
            coverObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.coverChanged() } }
            // Layers lose their animations when a view changes window.
            moment = nil
            restart()
        }

        private var covered: Bool {
            input?.restsWhenCovered == true && window?.occlusionState.contains(.visible) == false
        }

        private func coverChanged() {
            guard input?.restsWhenCovered == true else { return }
            if covered {
                follower?.cancel()
                follower = nil
            } else if follower == nil { restart() }
        }

        private func restart() {
            follower?.cancel()
            follower = nil
            guard let input, let window, bounds.width > 1, bounds.height > 1, !covered else { return }
            var look = input.look
            look.size = bounds.size
            look.scale = window.backingScaleFactor
            if drawn?.score != input.score || drawn?.look != look || scene == nil {
                let old = scene?.layer
                let next = makeLyricScene(input.score, look)
                LyricMotion.apply {
                    layer?.addSublayer(next.layer)
                    if let old {
                        // Cross over from the old look or song.
                        next.layer.opacity = 0
                        LyricMotion(style: .full).fade(next.layer, to: 1, 0.35)
                        LyricMotion(style: .full).remove(old, after: 0.3)
                    }
                }
                scene = next
                drawn = (input.score, look)
                moment = nil
                frozen = false
            }
            follower = Task { [weak self] in await self?.follow() }
        }

        private func follow() async {
            while !Task.isCancelled {
                guard let input, let scene else { return }
                let time = max(0, input.position() + input.offset)
                let ahead = time + scene.lead
                var place = input.score.moment(at: ahead)
                if !scene.followsWords { place.word = 0 }
                show(place, at: time)
                if !input.playing { return freeze() }
                guard let next = following(place, input.score, words: scene.followsWords) else { return }
                do { try await Task.sleep(for: .seconds(max(0.003, min(30, next - ahead))), tolerance: .milliseconds(1)) }
                catch { return }
            }
        }

        private func following(_ place: LyricScore.Moment, _ score: LyricScore, words: Bool) -> Double? {
            words ? score.next(after: place)?.time : (place.line + 1 < score.lines.count ? score.lines[place.line + 1].start : nil)
        }

        private func show(_ place: LyricScore.Moment, at time: Double) {
            guard let input, let scene else { return }
            let first = moment == nil
            // After a pause or seek, light and typing restart from the right place inside the line.
            guard first || place != moment || frozen || !scene.followsWords else { return }
            let next = moment.flatMap { old -> LyricScore.Moment? in
                scene.followsWords ? input.score.next(after: old)?.moment : LyricScore.Moment(line: old.line + 1, word: 0)
            }
            let step = place == next || place == moment
            LyricMotion.apply {
                thaw()
                var motion = LyricMotion(style: input.look.reduced ? .reduced : (step ? .full : .none))
                if input.look.lowPower { motion.rate = CAFrameRateRange(minimum: 24, maximum: 40, preferred: 30) }
                scene.show(place, at: time, motion: motion)
                // A paused scene stands still, so it would stop halfway through a transition.
                if !step, !first, input.playing {
                    let cross = CATransition()
                    cross.duration = 0.22
                    scene.layer.add(cross, forKey: "jump")
                }
            }
            moment = place
            if input.score.lines.indices.contains(place.line) {
                let text = input.score.lines[place.line].text
                setAccessibilityValue(text.isEmpty ? "Instrumental" : text)
            }
        }

        // Hold every running animation exactly where it is while music is paused.
        private func freeze() {
            guard !frozen, let layer = scene?.layer else { return }
            LyricMotion.apply { layer.hold() }
            frozen = true
        }

        private func thaw() {
            guard frozen, let layer = scene?.layer else { return }
            layer.resume()
            LyricMotion.resumeFading()
            frozen = false
        }
    }
}
