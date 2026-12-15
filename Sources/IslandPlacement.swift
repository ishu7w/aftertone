import SwiftUI

struct PlaybackState: Equatable {
    let hasTrack: Bool
    let isPlaying: Bool
}

enum IslandPage: String, CaseIterable {
    case player = "Now Playing"
    case weather = "Weather"
    case timer = "Timer"
    case notes = "Notes"
    case calendar = "Calendar"
    case mirror = "Mirror"

    var icon: String {
        switch self {
        case .player: "music.note"
        case .weather: "cloud.sun.fill"
        case .timer: "timer"
        case .notes: "note.text"
        case .calendar: "calendar"
        case .mirror: "camera.fill"
        }
    }

    var isEnabled: Bool {
        switch self {
        case .player: true
        case .weather: UserDefaults.standard.bool(forKey: "islandWeather")
        case .timer: UserDefaults.standard.bool(forKey: "islandTimer")
        case .notes: UserDefaults.standard.bool(forKey: "islandNotes")
        case .calendar: UserDefaults.standard.bool(forKey: "islandCalendar")
        case .mirror: UserDefaults.standard.bool(forKey: "islandMirror")
        }
    }
}

@MainActor
final class IslandPlacement: ObservableObject {
    static let peekSpring = (response: 0.30, damping: 0.68)
    static let openSpring = (response: 0.55, damping: 0.84)
    static let closeSpring = (response: 0.42, damping: 0.90)

    func setExpanded(_ value: Bool, reduceMotion: Bool) {
        let spring = value ? Self.openSpring : Self.closeSpring
        withAnimation(reduceMotion ? nil : .spring(response: spring.response, dampingFraction: spring.damping)) {
            expanded = value
        }
    }

    @Published var expanded = false
    @Published var hovered = false
    @Published var page: IslandPage = .player
    @Published var compactHeight: CGFloat = 29
    @Published var expandedWidth: CGFloat = 358
    @Published var expandedHeight: CGFloat = 214
    private var swipeDistance: CGFloat = 0
    private var lastSwipe = Date.distantPast
    private var lastScroll = Date.distantPast

    func move(by direction: Int) {
        let pages = IslandPage.allCases.filter(\.isEnabled)
        guard let index = pages.firstIndex(of: page) else { page = .player; return }
        let destination = min(max(0, index + direction), pages.count - 1)
        withAnimation(.easeInOut(duration: 0.18)) { page = pages[destination] }
    }

    func scroll(_ event: NSEvent) -> Int? {
        guard event.momentumPhase.isEmpty else { return nil }
        let now = Date()
        if now.timeIntervalSince(lastScroll) > 0.22 || event.phase == .began { swipeDistance = 0 }
        lastScroll = now
        swipeDistance += event.scrollingDeltaX
        guard abs(swipeDistance) > 28, now.timeIntervalSince(lastSwipe) > 0.35 else { return nil }
        let direction = swipeDistance < 0 ? 1 : -1
        swipeDistance = 0
        lastSwipe = now
        return direction
    }
}
