import SwiftUI

struct PlaybackState: Equatable {
    let hasTrack: Bool
    let isPlaying: Bool
    let hasOptions: Bool
}

// Decides when the compact Island names a song: once per song, and only while it plays.
struct SongAnnouncer {
    static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private var last: String?

    mutating func announce(_ track: MediaTrack?, enabled: Bool) -> String? {
        guard let track, track.isPlaying, !track.source.isBrowser, track.id != last else { return nil }
        last = track.id
        guard enabled else { return nil }
        return track.artist.isEmpty ? track.title : track.title + " · " + track.artist
    }

    static func width(of text: String, limit: CGFloat) -> CGFloat {
        min(limit, ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2)
    }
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

    static let gap: CGFloat = 8
    // The outline curves in by 10 points at the top, so the sides need more room than the bottom.
    static let margin: CGFloat = 28
    static let bottom: CGFloat = 16

    // The size of the open Island. The top row sits beside the notch, and each page gets only the height it uses.
    static func openSize(page: IslandPage, source: MediaSource?, big: Bool, notch: CGFloat, top: CGFloat) -> CGSize {
        let content: CGFloat = switch page {
        case .player: source == nil ? 150 : (source?.isBrowser == true ? 154 : 184)
        default: 158
        }
        return CGSize(width: max(big ? 430 : 384, notch + 176), height: top + gap + content + (big ? 22 : 0) + bottom)
    }

    func setExpanded(_ value: Bool, reduceMotion: Bool) {
        let spring = value ? Self.openSpring : Self.closeSpring
        withAnimation(reduceMotion ? nil : .spring(response: spring.response, dampingFraction: spring.damping)) {
            expanded = value
        }
    }

    @Published var expanded = false
    @Published var hovered = false
    @Published var announcement: String?
    // A notch hides the middle of the Island, so the song name moves below it.
    @Published var announcementBelow = false
    // The width of the live lyrics, while a line is showing.
    @Published var strip: CGFloat?
    @Published var page: IslandPage = .player
    // Apart from the rest, so only the compact row redraws while two fingers move.
    let swipe = SwipeAnswer()
    // Pages slide in the direction the user moves.
    private(set) var forward = true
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
        open(pages[destination], reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func open(_ next: IslandPage, reduceMotion: Bool) {
        guard next != page else { return }
        let order = IslandPage.allCases
        forward = order.firstIndex(of: next)! > order.firstIndex(of: page)!
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { page = next }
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
