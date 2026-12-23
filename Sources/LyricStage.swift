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
    // The full-screen lyrics ask the words what is under the pointer.
    var screen: LyricsScreen?
    let position: @MainActor () -> Double

    func makeNSView(context: Context) -> StageView { StageView() }
    func updateNSView(_ view: StageView, context: Context) {
        screen?.stage = view
        view.update(self)
    }

    @MainActor final class StageView: NSView {
        private var input: LyricStage?
        private var scene: LyricScene?
        private var drawn: (score: LyricScore, look: LyricLook)?
        private var moment: LyricScore.Moment?
        private var follower: Task<Void, Never>?
        private var coverObserver: NSObjectProtocol?
        private var frozen = false
        // Nobody can see the full-screen lyrics, because another space is in front or the display sleeps.
        private var unseen = false
        private weak var leaving: CALayer?
        private var changed = 0.0
        private var preparedLine: Int?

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
            unseen = false
            restart()
        }

        private var covered: Bool {
            unseen || input?.restsWhenCovered == true && window?.occlusionState.contains(.visible) == false
        }

        private func coverChanged() {
            guard input?.restsWhenCovered == true || input?.screen != nil else { return }
            unseen = window?.occlusionState.contains(.visible) == false
            if covered {
                follower?.cancel()
                follower = nil
            } else if follower == nil { restart() }
        }

        private func restart() {
            follower?.cancel()
            follower = nil
            guard let input, let window, bounds.width > 1, bounds.height > 1, !covered else { return }
            DisplayColors.follow(window.colorSpace)
            var look = input.look
            look.size = bounds.size
            look.scale = window.backingScaleFactor
            guard drawn?.score != input.score || drawn?.look != look else {
                follower = Task { [weak self] in await self?.follow() }
                return
            }
            guard drawn?.score != input.score || drawn?.look.style != look.style, !input.score.lines.isEmpty else {
                build(input.score, look)
                follower = Task { [weak self] in await self?.follow() }
                return
            }
            // The first words of a new song or style are drawn away from the interface. That takes a few milliseconds.
            let score = input.score, soon = max(0, input.position() + input.offset) + (look.style == "Lines" ? 0.2 : 0.06)
            follower = Task { [weak self] in
                let sky = await Task.detached(priority: .userInitiated) { () -> StarScene.Opening? in
                    let place = score.moment(at: soon)
                    TextPicture.prepare(lyricPictures(score, look, near: place))
                    return look.style == "Stars" ? StarScene.opening(score, look, near: place) : nil
                }.value
                guard !Task.isCancelled, let self else { return }
                build(score, look, sky)
                await follow()
            }
        }

        private func build(_ score: LyricScore, _ look: LyricLook, _ sky: StarScene.Opening? = nil) {
            let old = scene?.layer, now = CACurrentMediaTime()
            // While a slider moves, its result shows at once instead of as a pile of fading copies.
            let sliding = drawn?.score == score && now - changed < 0.4
            let next = score.lines.isEmpty ? nil : makeLyricScene(score, look, sky: sky)
            LyricMotion.apply {
                if let next { layer?.addSublayer(next.layer) }
                if sliding {
                    leaving?.removeFromSuperlayer()
                    old?.removeFromSuperlayer()
                } else {
                    // The old words leave first, so two songs never lie on top of each other.
                    if let old {
                        old.resume()
                        LyricMotion(style: .full).remove(old, after: 0.18, curve: .easeOut)
                        leaving = old
                    }
                    // While paused, the new scene stands still, so it cannot fade in.
                    if let next, input?.playing == true {
                        next.layer.opacity = 0
                        LyricMotion(style: .full).fade(next.layer, to: 1, 0.3, delay: leaving?.superlayer == nil ? 0 : 0.12)
                    }
                }
            }
            changed = now
            scene = next
            drawn = (score, look)
            moment = nil
            preparedLine = nil
            frozen = false
            if next == nil { setAccessibilityValue("") }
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
            prepare(after: place)
            if input.score.lines.indices.contains(place.line) {
                let text = input.score.lines[place.line].text
                setAccessibilityValue(text.isEmpty ? "Instrumental" : text)
            }
        }

        // Draws the words that come next while nobody waits for them.
        private func prepare(after place: LyricScore.Moment) {
            guard let drawn, scene?.followsWords == true || preparedLine != place.line,
                  let next = drawn.score.next(after: scene?.followsWords == true ? place : LyricScore.Moment(line: place.line, word: .max - 1)) else { return }
            preparedLine = place.line
            Task.detached(priority: .utility) { [score = drawn.score, look = drawn.look] in
                TextPicture.prepare(lyricPictures(score, look, near: next.moment, stepping: true))
            }
        }

        // Brings the line under the pointer into focus. Says whether there is one.
        func point(at place: CGPoint?) -> Bool {
            guard let input, let scene else { return false }
            let line = place.flatMap { scene.line(at: convert(fromScreenTop: $0)) }
            // Nothing moves on a paused stage, so changes show at once there.
            let style: LyricMotion.Style = frozen ? .none : (input.look.reduced ? .reduced : .full)
            LyricMotion.apply { scene.focus(on: line, motion: LyricMotion(style: style)) }
            return line != nil
        }

        // Where in the song the line under the pointer begins.
        func start(at place: CGPoint) -> Double? {
            guard let input, let line = scene?.line(at: convert(fromScreenTop: place)), input.score.lines.indices.contains(line) else { return nil }
            return max(0, input.score.lines[line].start - input.offset)
        }

        // SwiftUI counts from the top of the window, AppKit from the bottom.
        private func convert(fromScreenTop place: CGPoint) -> CGPoint {
            convert(CGPoint(x: place.x, y: (window?.contentView?.bounds.height ?? 0) - place.y), from: nil)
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
