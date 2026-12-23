import AppKit
import SwiftUI

// Turns scrolling over the closed Island into song changes, and never into more than one for each swipe.
struct SongSwipe {
    // One scroll event. Songs follow two fingers and run against a wheel, so x below zero always leads forward.
    struct Step {
        enum Part { case touch, move, lift, glide, wheel, other }
        let part: Part
        let x, y, time: Double

        init(_ part: Part, dx: Double, dy: Double = 0, inverted: Bool = true, precise: Bool = true, time: Double = 0) {
            self.part = part
            self.time = time
            y = dy
            // Natural scrolling turns the numbers around.
            let side = inverted != (part == .wheel) ? dx : -dx
            // One notch of a wheel is a whole swipe.
            x = !precise && abs(dx) > abs(dy) ? (side < 0 ? -SongSwipe.reach : SongSwipe.reach) : side
        }

        init(_ event: NSEvent) {
            let part: Part
            if !event.momentumPhase.isEmpty { part = .glide }
            else if event.phase.isEmpty { part = .wheel }
            else if event.phase.contains(.began) { part = .touch }
            else if event.phase.contains(.ended) { part = .lift }
            else if event.phase.contains(.cancelled) || event.phase.contains(.mayBegin) { part = .other }
            else { part = .move }
            self.init(part, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice,
                      precise: event.hasPreciseScrollingDeltas, time: event.timestamp)
        }
    }

    // How far a swipe goes before it counts, in points.
    static let reach = 44.0
    private enum State { case rest, touched, sideways, free }
    private var state = State.rest
    private var x = 0.0, y = 0.0
    private var turned = -Double.infinity

    // How much of the way the fingers have gone, from -1 to 1. Nothing once they are gone.
    var way: Double { state == .sideways ? x / Self.reach : 0 }

    // Says 1 for the next song and -1 for the one before.
    mutating func take(_ step: Step) -> Int? {
        switch step.part {
        case .touch: (state, x, y) = (.touched, 0, 0)
        case .move: break
        case .lift:
            // A quick flick is short but glides on. A slow release does not.
            state = state == .sideways && abs(x) >= Self.reach / 2 ? .free : .rest
            return nil
        case .glide: if state != .free { return nil }
        case .wheel:
            guard abs(step.x) > abs(step.y) else { return nil }
            // Notches that follow each other closely are one turn.
            if step.time - turned > 0.4 { (state, x, y) = (.free, 0, 0) }
            turned = step.time
        case .other: state = .rest
        }
        guard state != .rest else { return nil }
        x += step.x
        y += step.y
        // The first few points decide, so scrolling up or down never turns into a song change later.
        if state == .touched, max(abs(x), abs(y)) > 5 { state = abs(x) > abs(y) * 1.5 ? .sideways : .rest }
        guard state == .sideways || state == .free, abs(x) >= Self.reach else { return nil }
        state = .rest
        return x < 0 ? 1 : -1
    }
}

// What the closed Island shows of a swipe.
@MainActor
final class SwipeAnswer: ObservableObject {
    @Published private(set) var way = 0.0
    // The song change just made: 1 forward, -1 back, 0 when there is nothing to show.
    @Published private(set) var change = 0
    @Published private(set) var count = 0
    private var swipe = SongSwipe()
    private var end: Task<Void, Never>?

    func take(_ step: SongSwipe.Step) -> Int? {
        guard let change = swipe.take(step) else {
            follow(swipe.way)
            return nil
        }
        end?.cancel()
        count += 1
        withAnimation(.spring(response: 0.34, dampingFraction: 0.6)) {
            self.change = change
            way = 0
        }
        end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.75))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { self?.change = 0 }
        }
        return change
    }

    func rest() {
        swipe = SongSwipe()
        follow(0)
    }

    private func follow(_ next: Double) {
        guard way != next else { return }
        // The row stays under the fingers and springs back when they let go.
        withAnimation(next == 0 ? .spring(response: 0.34, dampingFraction: 0.6) : nil) { way = next }
    }
}

// The compact row gives way a little, and a symbol comes in where the swipe leads.
struct FollowsSwipe: ViewModifier {
    @ObservedObject var answer: SwipeAnswer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.modifier(Look(back: amount(-1), forward: amount(1), pull: reduceMotion ? 0 : pull,
                              count: reduceMotion ? 0 : answer.count, still: reduceMotion))
    }

    // Like rubber: easy at first, and never more than a few points.
    private var pull: Double { (answer.way < 0 ? -5 : 5) * (1 - exp(-1.6 * abs(answer.way))) }

    // How much of a side belongs to its symbol. The last part comes with the song change.
    private func amount(_ side: Double) -> Double {
        if Double(answer.change) == side { return 1 }
        return reduceMotion ? 0 : 0.7 * min(1, max(0, -answer.way * side))
    }

    private struct Look: ViewModifier, Animatable {
        var back: Double, forward: Double, pull: Double
        let count: Int
        let still: Bool

        var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
            get { AnimatablePair(AnimatablePair(back, forward), pull) }
            set { (back, forward, pull) = (newValue.first.first, newValue.first.second, newValue.second) }
        }

        func body(content: Content) -> some View {
            content
                .environment(\.swipeRoom, SwipeRoom(back: back, forward: forward))
                .offset(x: pull)
                .overlay(alignment: .leading) { symbol("backward.fill", back, from: -9) }
                .overlay(alignment: .trailing) { symbol("forward.fill", forward, from: 9) }
        }

        private func symbol(_ name: String, _ amount: Double, from distance: Double) -> some View {
            Image(systemName: name).font(.system(size: 12, weight: .semibold))
                .symbolEffect(.bounce, options: .speed(1.6), value: count)
                .opacity((amount - 0.3) / 0.7)
                .scaleEffect(still ? 1 : 0.6 + 0.4 * amount)
                .offset(x: still ? 0 : (1 - amount) * distance)
                .frame(width: 24)
                .accessibilityHidden(true)
        }
    }
}

// How much of each side of the row belongs to a symbol.
struct SwipeRoom: Equatable {
    var back = 0.0, forward = 0.0
}

private struct SwipeRoomKey: EnvironmentKey {
    static let defaultValue = SwipeRoom()
}

extension EnvironmentValues {
    var swipeRoom: SwipeRoom {
        get { self[SwipeRoomKey.self] }
        set { self[SwipeRoomKey.self] = newValue }
    }
}

// The record, the bars or the time leave before the symbol is there, so they never lie on top of each other.
struct MakesWay: ViewModifier {
    let side: KeyPath<SwipeRoom, Double>
    @Environment(\.swipeRoom) private var room

    func body(content: Content) -> some View { content.opacity(max(0, 1 - room[keyPath: side] / 0.35)) }
}
