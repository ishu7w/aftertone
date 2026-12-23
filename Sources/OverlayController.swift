import AppKit
import Combine
import IOKit.pwr_mgt
import os
import SwiftUI

final class OverlayPanel: NSPanel {
    var dismiss: (() -> Void)?
    // Keys for the whole window, such as Space for play and pause.
    var pressed: ((NSEvent) -> Bool)?
    // The Island gives the keyboard back while it is closed.
    var takesKeys = true
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        dismiss?()
    }

    override func keyDown(with event: NSEvent) {
        if pressed?(event) != true { super.keyDown(with: event) }
    }

    // Command with an arrow arrives here instead of at keyDown.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        return event.type == .keyDown && event.modifierFlags.contains(.command) && pressed?(event) == true
    }

    // Command-W closes what Escape closes.
    override func performClose(_ sender: Any?) {
        dismiss?()
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(performClose(_:)) ? dismiss != nil : super.validateUserInterfaceItem(item)
    }

    func fadeIn() {
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.25
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    func fadeAway() {
        ignoresMouseEvents = true
        dismiss = nil
        pressed = nil
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.22
            animator().alphaValue = 0
        }, completionHandler: { [self] in MainActor.assumeIsolated { close() } })
    }
}

// Another app is almost always in front, and the first click should still press the button under it.
private class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class IslandHostingView<Content: View>: OverlayHostingView<Content> {
    var pointerChanged: ((Bool) -> Void)?
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerArea == nil else { return }
        // Let AppKit resize the tracking area without replacing it on every spring tick.
        let area = NSTrackingArea(rect: .zero,
                                  options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === pointerArea { pointerChanged?(true) }
        else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === pointerArea { pointerChanged?(false) }
        else { super.mouseExited(with: event) }
    }
}

// Whether the display should stay on while music plays: only for words that can be read, or for the light on the lock screen.
struct KeepAwake {
    // The switch for the lock screen while it is locked, otherwise the one for lyrics.
    var asked: Bool
    var playing: Bool
    var locked = false
    // The song has timed lyrics.
    var hasLyrics = false
    var lyricsWindow = false
    var desktopLyrics = false
    var lockLyrics = false
    var lockGlow = false

    var wanted: Bool {
        guard asked, playing else { return false }
        if locked { return lockGlow || lockLyrics && hasLyrics }
        // Whoever opened the lyrics window is looking at it, also during a song without words.
        return lyricsWindow || desktopLyrics && hasLyrics
    }
}

@MainActor
final class OverlayController {
    private static let lockLog = Logger(subsystem: "io.github.ishu7w.Aftertone", category: "LockLyrics")
    private let media: MediaModel
    private let islandTimer = IslandTimer()
    private let system: SystemFeatures?
    private var island: OverlayPanel?
    private var desktop: OverlayPanel?
    private var stage: OverlayPanel?
    private enum StageContent { case lyrics, lockPreview, lockCard }
    private var stageContent = StageContent.lyrics
    private var lockSurface: OverlayPanel?
    private var lockSurfaceLyrics = false
    private var lockObservers: [NSObjectProtocol] = []
    private var screenLocked = false
    private var islandEventMonitor: Any?
    private var islandOutsideClickMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var mediaObserver: AnyCancellable?
    private var songObserver: AnyCancellable?
    private var expansionObserver: AnyCancellable?
    private var announcer = SongAnnouncer()
    private var announcementTask: Task<Void, Never>?
    private var lyricObserver: AnyCancellable?
    private var timerObserver: AnyCancellable?
    private var headphoneObserver: AnyCancellable?
    private var timerShown = (room: CGFloat(0), finished: false)
    private var stripTask: Task<Void, Never>?
    private var stripFit: (score: LyricScore, limit: CGFloat, width: Prepared<CGFloat>)?
    private var syncWaiting = false
    private var placement = IslandPlacement()
    private var awakeAssertion: IOPMAssertionID = 0
    private var keepingAwake = false
    private var awakeEnd: Task<Void, Never>?
    private var desktopShowsAutomaticLyrics = false
    private var islandMotion: DisplayTicker?
    private var islandAnimatedSize = CGSize.zero
    private var islandTarget: CGRect?
    private var islandVelocity = CGSize.zero
    private var islandSpring = IslandPlacement.peekSpring
    private var islandWasExpanded = false
    private var islandTick = 0.0
    private var lockRefresh: Task<Void, Never>?
    private var lockDisplayWakeObserver: NSObjectProtocol?

    init(media: MediaModel, system: SystemFeatures? = nil) {
        self.media = media
        self.system = system
    }

    func start() {
        guard observers.isEmpty else { return }
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            "islandEnabled": true, "islandShape": "Classic",
            "islandTimer": true, "islandNotes": true, "islandSongName": true, "islandLyrics": true, "islandSwipe": true,
            "lyricsBackground": "Black", "lyricsScatter": 0.35,
            "desktopStyle": "Turntable", "lockRecord": true
        ])
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.syncSoon() } })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.sync() } })
        // Words behind other windows are no reason to keep the display on.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                if let self, let window, window === self.stage || window === self.desktop { self.updateAwake() }
            }
        })
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            screenLocked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        }
        lockDisplayWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.screenLocked else { return }
                self.updateLockState(true)
            }
        }
        if screenLocked { system?.setLocked(true) }
        let lockCenter = DistributedNotificationCenter.default()
        lockObservers.append(lockCenter.addObserver(
            forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateLockState(true)
            }
        })
        lockObservers.append(lockCenter.addObserver(
            forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateLockState(false)
            }
        })
        lockObservers.append(lockCenter.addObserver(
            forName: .init("com.apple.loginwindow.unlockUIDidDismiss"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.screenLocked,
                      let session = CGSessionCopyCurrentDictionary() as? [String: Any],
                      session["CGSSessionScreenIsLocked"] as? Bool != true else { return }
                self.updateLockState(false)
            }
        })
        mediaObserver = media.$track
            .map { PlaybackState(hasTrack: $0 != nil, isPlaying: $0?.isPlaying ?? false,
                                 hasOptions: $0?.source.isBrowser == false) }
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.sync() } }
        songObserver = media.$track.sink { [weak self] track in Task { @MainActor in self?.announce(track) } }
        timerObserver = islandTimer.objectWillChange.sink { [weak self] in Task { @MainActor in self?.followTimer() } }
        headphoneObserver = system?.$usingHeadphones.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor in
                if let self, self.island != nil, let screen = self.preferredScreen { self.placeIsland(on: screen) }
            }
        }
        // New words, a jump in the song or another timing move the live line.
        lyricObserver = Publishers.Merge3(media.$lyrics.map { _ in }, media.$clockRevision.map { _ in }, media.$songTiming.map { _ in })
            .sink { [weak self] in
                Task { @MainActor in
                    self?.followLyrics()
                    self?.updateAwake()
                }
            }
        expansionObserver = placement.$expanded.removeDuplicates().sink { [weak self] expanded in
            self?.media.setOptionsVisible(expanded)
            if expanded {
                self?.clearAnnouncement()
                self?.placement.swipe.rest()
            }
        }
        sync()
        warmIsland()
    }

    // The first opening would wait for every control of the player. Building one unseen while nothing happens saves that time.
    private func warmIsland() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, island != nil, !placement.expanded, media.track != nil else { return }
            let open = IslandPlacement()
            open.expanded = true
            let view = NSHostingView(rootView: IslandSurface(media: media, placement: open, system: system, resize: {}, lyrics: {},
                                                             timer: islandTimer).environment(\.colorScheme, .dark))
            view.frame = CGRect(x: 0, y: 0, width: open.expandedWidth, height: open.expandedHeight)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.layoutSubtreeIfNeeded()
        }
    }

    // Dragging a slider or typing a note changes settings many times a second. One update covers them all.
    private func syncSoon() {
        guard !syncWaiting else { return }
        syncWaiting = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            self?.syncWaiting = false
            if self?.observers.isEmpty == false { self?.sync() }
        }
    }

    private func announce(_ track: MediaTrack?) {
        if track == nil, placement.announcement != nil {
            clearAnnouncement()
            sync()
        }
        let defaults = UserDefaults.standard
        guard let text = announcer.announce(track, enabled: defaults.bool(forKey: "islandSongName")),
              island != nil, !screenLocked, !placement.expanded else { return }
        say(text, for: 3)
    }

    // The time needs its room beside the notch, and more of it from ten minutes and from an hour.
    private func followTimer() {
        let now = (room: islandTimer.compactWidth, finished: islandTimer.finished)
        guard now != timerShown else { return }
        let rings = now.finished && !timerShown.finished
        timerShown = now
        guard let screen = preferredScreen, island != nil else { return }
        if rings, !placement.expanded { say("Time’s Up", for: 6) } else { placeIsland(on: screen) }
    }

    // Shows a few words in the closed Island.
    private func say(_ text: String, for seconds: Double) {
        guard let screen = preferredScreen else { return }
        announcementTask?.cancel()
        setAnnouncement(text)
        placeIsland(on: screen)
        announcementTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.setAnnouncement(nil)
            if let screen = self.preferredScreen { self.placeIsland(on: screen) }
        }
    }

    private func setAnnouncement(_ text: String?) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeInOut(duration: 0.2)) {
            placement.announcement = text
        }
    }

    private func clearAnnouncement() {
        announcementTask?.cancel()
        announcementTask = nil
        if placement.announcement != nil { placement.announcement = nil }
    }

    // Shows and hides the live line as the song goes, and sleeps in between.
    private func followLyrics() {
        stripTask?.cancel()
        stripTask = nil
        let defaults = UserDefaults.standard
        guard island != nil, !screenLocked, defaults.bool(forKey: "islandLyrics"), media.track?.isPlaying == true,
              !media.lyrics.isEmpty, let screen = preferredScreen else { return setStrip(nil) }
        prepareStrip(on: screen)
        let time = media.position + defaults.double(forKey: "lyricsOffset") + media.songTiming
        let state = media.score.strip(at: time)
        setStrip(state.shown ? stripFit?.width.value : nil)
        guard let change = state.change else { return }
        stripTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.02, change - time)), tolerance: .milliseconds(20))
            guard !Task.isCancelled else { return }
            self?.followLyrics()
        }
    }

    // Measuring every line of a song takes a few milliseconds. It is done before the first line needs it.
    private func prepareStrip(on screen: NSScreen) {
        let limit: CGFloat = notchGap(on: screen) > 0 ? 320 : 240, score = media.score
        if let fit = stripFit, fit.limit == limit, fit.score == score { return }
        stripFit = (score, limit, Prepared { StripScene.width(for: score, limit: limit) })
    }

    private func setStrip(_ width: CGFloat?) {
        guard placement.strip != width else { return }
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeInOut(duration: 0.22)) {
            placement.strip = width
        }
        if let screen = preferredScreen { placeIsland(on: screen) }
    }

    // A floating Island hangs below the notch, so the notch covers nothing.
    private func notchGap(on screen: NSScreen) -> CGFloat {
        guard UserDefaults.standard.string(forKey: "islandShape") != "Floating" else { return 0 }
        return max(0, (screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX) - (screen.auxiliaryTopLeftArea?.maxX ?? screen.frame.midX))
    }

    func stop() {
        stripTask?.cancel()
        stripTask = nil
        lyricObserver = nil
        timerObserver = nil
        headphoneObserver = nil
        if let lockDisplayWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(lockDisplayWakeObserver)
            self.lockDisplayWakeObserver = nil
        }
        islandTimer.cancel()
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        for token in lockObservers { DistributedNotificationCenter.default().removeObserver(token) }
        lockObservers.removeAll()
        lockRefresh?.cancel()
        lockSurface?.close()
        lockSurface = nil
        screenLocked = false
        mediaObserver?.cancel()
        mediaObserver = nil
        songObserver = nil
        removeIsland()
        expansionObserver = nil
        desktop?.close()
        desktop = nil
        closeStage()
        letDisplaySleep()
    }

    func toggleIsland() {
        guard !screenLocked, UserDefaults.standard.bool(forKey: "islandEnabled"), let screen = preferredScreen else { return }
        if island == nil { installIsland() }
        placement.setExpanded(!placement.expanded, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        placeIsland(on: screen)
        if placement.expanded { island?.makeKey() }
    }

    func showLyrics() {
        guard let screen = preferredScreen else { return }
        closeStage()
        // The full-screen lyrics stage must be above the Island that opened it.
        let panel = makePanel(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2), allSpaces: false)
        // Windows behind a solid one can rest.
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.setFrame(screen.frame, display: false)
        stage = panel
        renderLyrics(in: panel, dismiss: { [weak self] in self?.closeStage() })
        panel.fadeIn()
        panel.makeKey()
    }

    private func renderLyrics(in panel: OverlayPanel, dismiss: @escaping () -> Void) {
        let screen = LyricsScreen()
        stageContent = .lyrics
        panel.dismiss = { screen.leave(dismiss) }
        panel.pressed = { [media] in screen.press($0, media: media) }
        panel.contentView = OverlayHostingView(rootView:
            LyricsSurface(media: media, fullscreen: true, screen: screen, dismiss: dismiss)
                .environment(\.colorScheme, .dark)
        )
        updateAwake()
    }

    func showLockPreview() {
        guard let screen = preferredScreen else { return }
        closeStage()
        let panel = makePanel(level: .floating, allSpaces: false)
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.setFrame(screen.frame, display: false)
        stage = panel
        renderLockPreview()
        panel.fadeIn()
        panel.makeKey()
    }

    private var preferredScreen: NSScreen? {
        if let id = UserDefaults.standard.string(forKey: "displayID"), !id.isEmpty,
           let chosen = NSScreen.screens.first(where: { $0.aftertoneID == id }) { return chosen }
        // The first screen holds the menu bar. The main one changes with keyboard focus, and the Island would jump after it.
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
    }

    private func sync() {
        // A change that was on its way when everything stopped must not bring the windows back.
        guard !observers.isEmpty else { return }
        DisplayColors.follow(preferredScreen?.colorSpace)
        // A page that was switched off cannot stay open, and its timer must not ring with nothing to see.
        if !placement.page.isEnabled { placement.page = .player }
        if !IslandPage.timer.isEnabled, islandTimer.active || islandTimer.finished { islandTimer.cancel() }
        if !screenLocked, UserDefaults.standard.bool(forKey: "islandEnabled"), let screen = preferredScreen {
            if island == nil { installIsland() }
            placeIsland(on: screen)
        } else {
            removeIsland()
        }
        followLyrics()
        syncDesktop()
        syncLockSurface()
        placeStage()
        updateAwake()
    }

    private func removeIsland() {
        stopIslandMotion()
        system?.setRimIsland(nil)
        island?.close()
        island = nil
        if let islandEventMonitor { NSEvent.removeMonitor(islandEventMonitor) }
        islandEventMonitor = nil
        if let islandOutsideClickMonitor { NSEvent.removeMonitor(islandOutsideClickMonitor) }
        islandOutsideClickMonitor = nil
        placement.expanded = false
        placement.hovered = false
        placement.swipe.rest()
        islandWasExpanded = false
        clearAnnouncement()
    }

    private func installIsland() {
        let panel = makePanel(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        let hosting = IslandHostingView(rootView:
            IslandSurface(
                media: media, placement: placement, system: system,
                resize: { [weak self] in
                    guard let self, let screen = self.preferredScreen else { return }
                    self.placeIsland(on: screen)
                    if self.placement.expanded { self.island?.makeKey() }
                },
                lyrics: { [weak self] in self?.showLyrics() },
                timer: islandTimer
            )
            .environment(\.colorScheme, .dark)
        )
        hosting.sizingOptions = []
        hosting.pointerChanged = { [weak self] inside in
            guard let self, let island = self.island else { return }
            let hovering = inside || island.frame.contains(NSEvent.mouseLocation)
            if self.placement.hovered != hovering { self.placement.hovered = hovering }
        }
        panel.contentView = hosting
        panel.dismiss = { [weak self] in
            guard let self, let screen = self.preferredScreen else { return }
            self.placement.setExpanded(false, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            self.placeIsland(on: screen)
        }
        island = panel
        islandOutsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel] _ in
            guard let self, let panel, self.placement.expanded,
                  !panel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) else { return }
            panel.cancelOperation(nil)
        }
        islandEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseDown, .rightMouseDown]) { [weak self, weak panel] event in
            guard let self, let panel else { return event }
            if event.type == .leftMouseDown, event.windowNumber == panel.windowNumber, !self.placement.expanded {
                self.placement.hovered = true
                self.toggleIsland()
                return nil
            }
            guard self.placement.expanded else {
                guard event.type == .scrollWheel, event.window === panel else { return event }
                self.swipe(event)
                return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                if let window = event.window, window !== panel, window.parent !== panel,
                   window.level == .normal {
                    panel.cancelOperation(nil)
                }
                return event
            }
            if event.type == .keyDown {
                // A nonactivating panel can briefly have no key window during expansion.
                guard event.keyCode == 53, event.window == nil, NSApp.keyWindow == nil else { return event }
                panel.cancelOperation(nil)
                return nil
            }
            guard event.window === panel, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return event }
            if let direction = self.placement.scroll(event) { self.placement.move(by: direction); if let screen = self.preferredScreen { self.placeIsland(on: screen) } }
            return nil
        }
    }

    // Two fingers over the closed Island turn to the next song, or back.
    private func swipe(_ event: NSEvent) {
        guard media.track != nil, UserDefaults.standard.bool(forKey: "islandSwipe") else { return placement.swipe.rest() }
        guard let change = placement.swipe.take(SongSwipe.Step(event)) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        if change > 0 { media.next() } else { media.previous() }
    }

    private func placeIsland(on screen: NSScreen) {
        guard let island else { return }
        let defaults = UserDefaults.standard
        let floating = defaults.string(forKey: "islandShape") == "Floating"
        let big = defaults.string(forKey: "islandSize") == "Big"
        let notchGap = notchGap(on: screen)
        let hasTrack = media.track != nil
        let timerWidth = defaults.bool(forKey: "islandTimer") ? islandTimer.compactWidth : 0
        // The time stands clear of the notch and of the round corner.
        // Headphones stand beside the bars, unless a timer takes that side.
        let headphones = hasTrack && timerWidth == 0 && system?.usingHeadphones == true && defaults.bool(forKey: "headphonesEnabled")
        let sideWidth = headphones ? 40 : timerWidth
        let besideNotch = max(hasTrack ? 84 : 52, sideWidth > 0 ? 2 * (sideWidth + 20) : 0)
        let baseWidth = max(notchGap + besideNotch, hasTrack || timerWidth > 0 ? 184 : 126)
        let extra = CGFloat(min(1, max(0, defaults.double(forKey: "islandWidth")))) * 80
        let restingWidth = (big && hasTrack ? max(baseWidth, 242) : baseWidth) + extra
        let below = notchGap > 0
        if placement.announcementBelow != below { placement.announcementBelow = below }
        // Leave room for the cover and bars beside an inline name, and for the curved corners below a notch.
        let sides: CGFloat = below ? 48 : 110 + max(0, timerWidth - 20)
        let lyricWidth = max(restingWidth, placement.strip.map { $0 + sides } ?? 0)
        let compactWidth = max(lyricWidth, placement.announcement.map {
            SongAnnouncer.width(of: $0, limit: below ? 300 : 260) + sides
        } ?? 0)
        let wordHeight: CGFloat = below && (placement.announcement != nil || placement.strip != nil) ? 22 : 0
        let compactHeight = floating ? 30 : max(29, screen.safeAreaInsets.top)
        system?.setRimIsland(floating ? nil : CGSize(width: lyricWidth, height: compactHeight + (below && placement.strip != nil ? 22 : 0)))
        let open = IslandPlacement.openSize(page: placement.page, source: media.track?.source, big: big,
                                            notch: notchGap, top: compactHeight)
        let expandedWidth = open.width + extra
        let expandedHeight = open.height
        let hover = placement.hovered && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width = placement.expanded ? expandedWidth : compactWidth + (hover ? 10 : 0)
        let height = placement.expanded ? expandedHeight : compactHeight + wordHeight + (hover ? 3 : 0)
        let offset = floating ? screen.safeAreaInsets.top + 6 : 0
        let frame = Self.wholeFrame(middle: screen.frame.midX, top: screen.frame.maxY - offset, width: width, height: ceil(height))
        if placement.compactHeight != compactHeight { placement.compactHeight = compactHeight }
        if placement.expandedWidth != expandedWidth { placement.expandedWidth = expandedWidth }
        if placement.expandedHeight != expandedHeight { placement.expandedHeight = expandedHeight }
        let wasExpanded = islandWasExpanded
        islandWasExpanded = placement.expanded
        island.takesKeys = placement.expanded
        if wasExpanded, !placement.expanded { returnKeyboard(from: island) }
        if !island.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ||
            abs(island.frame.maxY - frame.maxY) > 1 || abs(island.frame.midX - frame.midX) > 1 {
            stopIslandMotion()
            island.setFrame(frame, display: true)
            if !island.isVisible { island.orderFrontRegardless() }
        } else if islandTarget != frame && (islandMotion != nil || island.frame != frame) {
            // A change during closing keeps the calm spring. The lively one would throw the Island past its place.
            if placement.expanded { islandSpring = IslandPlacement.openSpring }
            else if wasExpanded { islandSpring = IslandPlacement.closeSpring }
            else if islandMotion == nil { islandSpring = IslandPlacement.peekSpring }
            islandTarget = frame
            guard islandMotion == nil else { return }
            islandAnimatedSize = island.frame.size
            // Building the open page takes longer than a frame. The spring starts once it is there.
            islandTick = 0
            if let view = island.contentView {
                islandMotion = DisplayTicker(view: view) { [weak self] time in self?.animateIsland(at: time) }
            }
        }
    }

    // macOS moves windows in whole points and rounds each side on its own. Rounding here keeps the middle still.
    private static func wholeFrame(middle: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
        let half = (width / 2).rounded(), tall = height.rounded()
        return NSRect(x: middle - half, y: top - tall, width: half * 2, height: tall)
    }

    // A panel keeps the keyboard until another window takes it. This one takes it and leaves at once.
    private func returnKeyboard(from panel: OverlayPanel) {
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        let relay = makePanel(level: panel.level)
        relay.alphaValue = 0
        relay.ignoresMouseEvents = true
        relay.setFrame(NSRect(x: panel.frame.midX, y: panel.frame.maxY - 1, width: 1, height: 1), display: false)
        relay.orderFrontRegardless()
        relay.makeKey()
        relay.takesKeys = false
        relay.close()
    }

    private func stopIslandMotion() {
        islandMotion?.stop()
        islandMotion = nil
        islandTarget = nil
        islandVelocity = .zero
    }

    private func animateIsland(at now: Double) {
        guard let island, let target = islandTarget else { stopIslandMotion(); return }
        let dt = islandTick == 0 ? 1.0 / 60 : min(1.0 / 30, max(0, now - islandTick))
        islandTick = now
        let frequency = 2 * Double.pi / islandSpring.response
        let drag = frequency * islandSpring.damping
        let oscillation = sqrt(frequency * frequency - drag * drag)
        let decay = exp(-drag * dt)
        let cosine = cos(oscillation * dt)
        let sine = sin(oscillation * dt)
        func step(_ value: CGFloat, _ goal: CGFloat, _ speed: inout CGFloat) -> CGFloat {
            let offset = value - goal
            let slope = (speed + drag * offset) / oscillation
            let nextOffset = offset * cosine + slope * sine
            speed = decay * (oscillation * (slope * cosine - offset * sine) - drag * nextOffset)
            return goal + decay * nextOffset
        }
        let width = max(1, step(islandAnimatedSize.width, target.width, &islandVelocity.width))
        let height = max(1, step(islandAnimatedSize.height, target.height, &islandVelocity.height))
        islandAnimatedSize = CGSize(width: width, height: height)
        if abs(width - target.width) < 0.5 && abs(height - target.height) < 0.5 &&
            abs(islandVelocity.width) < 6 && abs(islandVelocity.height) < 6 {
            island.setFrame(target, display: true)
            stopIslandMotion()
        } else {
            let next = Self.wholeFrame(middle: target.midX, top: target.maxY, width: width, height: height)
            if island.frame != next { island.setFrame(next, display: true) }
        }
    }

    private func updateLockState(_ locked: Bool) {
        guard !observers.isEmpty else { return }
        screenLocked = locked
        system?.setLocked(locked)
        lockRefresh?.cancel()
        if locked && UserDefaults.standard.bool(forKey: "lyricsLocked") {
            media.retryFailedLyrics()
        }
        sync()
        Self.lockLog.notice("Session locked: \(locked, privacy: .public)")
        guard locked else { return }
        // LoginWindow changes spaces after the notification. Reorder once that transition settles.
        lockRefresh = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, self.screenLocked else { return }
            self.syncLockSurface()
            self.lockSurface?.orderFrontRegardless()
            self.system?.restoreLockedGlow()
            guard UserDefaults.standard.bool(forKey: "lyricsLocked") else { return }
            let playing = self.media.track?.isPlaying == true
            let hasLyrics = !self.media.lyrics.isEmpty
            let panelVisible = self.lockSurface?.isVisible == true
            Self.lockLog.notice("Lock lyrics presentation: playing=\(playing, privacy: .public) hasLyrics=\(hasLyrics, privacy: .public) panelVisible=\(panelVisible, privacy: .public)")
        }
    }

    private func syncDesktop() {
        let defaults = UserDefaults.standard
        let automatic = defaults.bool(forKey: "lyricsDesktop") && media.track?.isPlaying == true
        let chosen = defaults.bool(forKey: "desktopShown") && media.track != nil
        guard automatic || chosen, let screen = preferredScreen else {
            desktop?.fadeAway()
            desktop = nil
            return
        }
        if desktop == nil {
            let panel = makePanel(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1))
            panel.ignoresMouseEvents = true
            panel.contentView = nil
            desktop = panel
        }
        let showAutomaticLyrics = automatic && !chosen
        if desktop?.contentView == nil || desktopShowsAutomaticLyrics != showAutomaticLyrics {
            desktopShowsAutomaticLyrics = showAutomaticLyrics
            desktop?.contentView = NSHostingView(rootView:
                DesktopSurface(media: media, automaticLyrics: showAutomaticLyrics).environment(\.colorScheme, .dark))
        }
        if desktop?.frame != screen.frame { desktop?.setFrame(screen.frame, display: true) }
        if desktop?.isVisible == false { desktop?.fadeIn() }
    }

    func showLockLyricsPreview() {
        guard let screen = preferredScreen else { return }
        closeStage()
        let panel = makePanel(level: .floating, allSpaces: false)
        stage = panel
        stageContent = .lockCard
        let dismiss: () -> Void = { [weak self] in self?.closeStage() }
        panel.dismiss = dismiss
        panel.contentView = OverlayHostingView(rootView:
            LockSessionCard(media: media, lyrics: true)
                .overlay(alignment: .topTrailing) {
                    Button(action: dismiss) {
                        Image(systemName: "xmark").padding(8)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .accessibilityLabel("Close lock screen lyrics preview")
                }
                .environment(\.colorScheme, .dark)
        )
        panel.setFrame(lockCardFrame(on: screen, lyrics: true), display: true)
        panel.fadeIn()
        panel.makeKey()
    }

    private func lockCardFrame(on screen: NSScreen, lyrics: Bool) -> CGRect {
        LockSessionCard.frame(in: screen.frame, lyrics: lyrics)
    }

    private func syncLockSurface() {
        let defaults = UserDefaults.standard
        let lyrics = defaults.bool(forKey: "lyricsLocked")
        guard screenLocked, media.track?.isPlaying == true,
              lyrics || defaults.bool(forKey: "lockEnabled"), let screen = preferredScreen else {
            // Nothing of the card may stay on an unlocked screen.
            if screenLocked { lockSurface?.fadeAway() } else { lockSurface?.close() }
            lockSurface = nil
            return
        }
        let frame = lockCardFrame(on: screen, lyrics: lyrics)
        if lockSurface == nil {
            let panel = makePanel(level: .screenSaver)
            panel.canBecomeVisibleWithoutLogin = true
            panel.ignoresMouseEvents = true
            lockSurface = panel
            panel.contentView = nil
        }
        guard let panel = lockSurface else { return }
        if panel.contentView == nil || lockSurfaceLyrics != lyrics {
            lockSurfaceLyrics = lyrics
            panel.contentView = NSHostingView(rootView:
                LockSessionCard(media: media, lyrics: lyrics).environment(\.colorScheme, .dark)
            )
        }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.fadeIn() }
    }

    private func makePanel(level: NSWindow.Level, allSpaces: Bool = true) -> OverlayPanel {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        panel.level = level
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = allSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                                             : [.fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func renderLockPreview() {
        guard let panel = stage else { return }
        stageContent = .lockPreview
        updateAwake()
        panel.pressed = nil
        panel.dismiss = { [weak self] in self?.closeStage() }
        panel.contentView = OverlayHostingView(rootView:
            LockPreview(media: media, onCover: { [weak self, weak panel] in
                guard let self, let panel, self.stage === panel else { return }
                self.renderLyrics(in: panel, dismiss: { [weak self] in self?.renderLockPreview() })
            },
                        dismiss: { [weak self] in self?.closeStage() })
                .environment(\.colorScheme, .dark)
        )
    }

    // A display can change its size or go away while a window is open on it.
    private func placeStage() {
        guard let stage, let screen = preferredScreen else { return }
        let frame = stageContent == .lockCard ? lockCardFrame(on: screen, lyrics: true) : screen.frame
        if stage.frame != frame { stage.setFrame(frame, display: true) }
    }

    func closeStage() {
        stage?.fadeAway()
        stage = nil
        updateAwake()
    }

    private func updateAwake() {
        let defaults = UserDefaults.standard
        func seen(_ window: NSWindow?) -> Bool { window?.occlusionState.contains(.visible) == true }
        let words = desktopShowsAutomaticLyrics || defaults.string(forKey: "desktopStyle") == "Lyrics"
        let need = KeepAwake(asked: defaults.bool(forKey: screenLocked ? "lockEffectsAwake" : "lyricsAwake"),
                             playing: media.track?.isPlaying == true, locked: screenLocked, hasLyrics: !media.lyrics.isEmpty,
                             lyricsWindow: stageContent == .lyrics && seen(stage), desktopLyrics: words && seen(desktop),
                             lockLyrics: defaults.bool(forKey: "lyricsLocked"), lockGlow: defaults.bool(forKey: "glowOnLock"))
        if need.wanted {
            awakeEnd?.cancel()
            awakeEnd = nil
            if !keepingAwake { keepDisplayAwake() }
        } else if keepingAwake, awakeEnd == nil {
            // Between two songs nothing plays for a moment, and the next words are not there yet. Nobody has touched the Mac
            // for a while by then, so the display could go dark in between.
            awakeEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { self?.letDisplaySleep() }
            }
        }
    }

    private func keepDisplayAwake() {
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                  IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                  "Aftertone lyrics" as CFString, &awakeAssertion)
        keepingAwake = result == kIOReturnSuccess
    }

    private func letDisplaySleep() {
        awakeEnd?.cancel()
        awakeEnd = nil
        if keepingAwake { IOPMAssertionRelease(awakeAssertion) }
        keepingAwake = false
    }
}
