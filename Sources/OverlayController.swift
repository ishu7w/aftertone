import AppKit
import Combine
import IOKit.pwr_mgt
import os
import SwiftUI

final class OverlayPanel: NSPanel {
    var dismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        dismiss?()
    }
}

private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var pointerChanged: ((Bool) -> Void)?
    private var pointerArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

@MainActor
final class OverlayController {
    private static let lockLog = Logger(subsystem: "io.github.ishu7w.Aftertone", category: "LockLyrics")
    private let media: MediaModel
    private let islandTimer = IslandTimer()
    private let system: SystemFeatures?
    private var island: OverlayPanel?
    private var desktop: OverlayPanel?
    private var stage: OverlayPanel?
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
    private var placement = IslandPlacement()
    private var awakeAssertion: IOPMAssertionID = 0
    private var keepingAwake = false
    private var desktopRequested = false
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
    var openSettings: (() -> Void)?

    init(media: MediaModel, system: SystemFeatures? = nil) {
        self.media = media
        self.system = system
    }

    func start() {
        guard observers.isEmpty else { return }
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            "islandEnabled": true, "islandShape": "Classic",
            "islandTimer": true, "islandNotes": true, "islandSongName": true,
            "lyricsBackground": "Black", "lyricsScatter": 0.35,
            "desktopStyle": "Turntable", "lockRecord": true
        ])
        observers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.sync() } })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.sync() } })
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
        expansionObserver = placement.$expanded.removeDuplicates().sink { [weak self] expanded in
            self?.media.setOptionsVisible(expanded)
            if expanded { self?.clearAnnouncement() }
        }
        sync()
    }

    private func announce(_ track: MediaTrack?) {
        if track == nil, placement.announcement != nil {
            clearAnnouncement()
            sync()
        }
        let defaults = UserDefaults.standard
        guard let text = announcer.announce(track, enabled: defaults.bool(forKey: "islandSongName")),
              let screen = preferredScreen, island != nil, !screenLocked, !placement.expanded else { return }
        let timerShown = defaults.bool(forKey: "islandTimer") && (islandTimer.end != nil || islandTimer.finished)
        guard !timerShown else { return }
        announcementTask?.cancel()
        setAnnouncement(text)
        placeIsland(on: screen)
        announcementTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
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

    func stop() {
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
        expansionObserver = nil
        clearAnnouncement()
        if let islandEventMonitor { NSEvent.removeMonitor(islandEventMonitor) }
        islandEventMonitor = nil
        if let islandOutsideClickMonitor { NSEvent.removeMonitor(islandOutsideClickMonitor) }
        islandOutsideClickMonitor = nil
        stopIslandMotion()
        island?.close()
        island = nil
        desktopRequested = false
        desktop?.close()
        desktop = nil
        closeStage()
        setAwake(false)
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
        panel.setFrame(screen.frame, display: false)
        stage = panel
        renderLyrics(in: panel, dismiss: { [weak self] in self?.closeStage() })
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
    }

    private func renderLyrics(in panel: OverlayPanel, dismiss: @escaping () -> Void) {
        panel.dismiss = dismiss
        panel.contentView = NSHostingView(rootView:
            LyricsSurface(media: media, fullscreen: true, dismiss: dismiss)
                .environment(\.colorScheme, .dark)
        )
    }

    func showLockPreview() {
        guard let screen = preferredScreen else { return }
        closeStage()
        let panel = makePanel(level: .floating, allSpaces: false)
        panel.setFrame(screen.frame, display: false)
        stage = panel
        renderLockPreview()
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
    }

    func showDesktop() {
        guard UserDefaults.standard.bool(forKey: "desktopEnabled") else {
            openSettings?()
            return
        }
        desktopRequested = true
        syncDesktop()
    }

    func hideDesktop() {
        desktopRequested = false
        syncDesktop()
    }

    func toggleDesktop() {
        if desktopRequested {
            hideDesktop()
        } else {
            showDesktop()
        }
    }

    private var preferredScreen: NSScreen? {
        if let id = UserDefaults.standard.string(forKey: "displayID"), !id.isEmpty,
           let chosen = NSScreen.screens.first(where: { $0.aftertoneID == id }) { return chosen }
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
    }

    private func sync() {
        if !screenLocked, UserDefaults.standard.bool(forKey: "islandEnabled"), let screen = preferredScreen {
            if island == nil { installIsland() }
            placeIsland(on: screen)
        } else {
            stopIslandMotion()
            system?.setRimIslandWidth(nil)
            island?.close()
            island = nil
            if let islandEventMonitor { NSEvent.removeMonitor(islandEventMonitor) }
            islandEventMonitor = nil
            if let islandOutsideClickMonitor { NSEvent.removeMonitor(islandOutsideClickMonitor) }
            islandOutsideClickMonitor = nil
            placement.expanded = false
            placement.hovered = false
            clearAnnouncement()
        }
        syncDesktop()
        syncLockSurface()
        let defaults = UserDefaults.standard
        let lockEffects = defaults.bool(forKey: "lyricsLocked") || defaults.bool(forKey: "glowOnLock")
        let keepAwake = screenLocked ? lockEffects && defaults.bool(forKey: "lockEffectsAwake") : defaults.bool(forKey: "lyricsAwake")
        setAwake(keepAwake && media.track?.isPlaying == true)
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
                desktop: { [weak self] in self?.showDesktop() },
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
            guard self.placement.expanded else { return event }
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

    private func placeIsland(on screen: NSScreen) {
        guard let island else { return }
        let defaults = UserDefaults.standard
        let floating = defaults.string(forKey: "islandShape") == "Floating"
        let big = defaults.string(forKey: "islandSize") == "Big"
        let physicalGap = max(0, (screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX) -
                                 (screen.auxiliaryTopLeftArea?.maxX ?? screen.frame.midX))
        let notchGap = floating ? 0 : physicalGap
        let hasTrack = media.track != nil
        let baseWidth = max(notchGap + (hasTrack ? 84 : 52), hasTrack ? 184 : 126)
        let extra = CGFloat(min(1, max(0, defaults.double(forKey: "islandWidth")))) * 80
        let restingWidth = (big && hasTrack ? max(baseWidth, 242) : baseWidth) + extra
        system?.setRimIslandWidth(floating ? nil : restingWidth)
        let below = notchGap > 0
        if placement.announcementBelow != below { placement.announcementBelow = below }
        // Leave room for the cover and bars beside an inline name, and for the curved corners below a notch.
        let compactWidth = max(restingWidth, placement.announcement.map {
            SongAnnouncer.width(of: $0, limit: below ? 300 : 260) + (below ? 48 : 110)
        } ?? 0)
        let announcementHeight: CGFloat = below && placement.announcement != nil ? 22 : 0
        let compactHeight = floating ? 30 : max(29, screen.safeAreaInsets.top)
        let open = IslandPlacement.openSize(page: placement.page, source: media.track?.source, big: big,
                                            notch: notchGap, top: compactHeight)
        let expandedWidth = open.width + extra
        let expandedHeight = open.height
        let hover = placement.hovered && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width = placement.expanded ? expandedWidth : compactWidth + (hover ? 10 : 0)
        let height = placement.expanded ? expandedHeight : compactHeight + announcementHeight + (hover ? 3 : 0)
        let offset = floating ? screen.safeAreaInsets.top + 6 : 0
        let frame = NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height - offset,
                           width: width, height: height)
        if placement.compactHeight != compactHeight { placement.compactHeight = compactHeight }
        if placement.expandedWidth != expandedWidth { placement.expandedWidth = expandedWidth }
        if placement.expandedHeight != expandedHeight { placement.expandedHeight = expandedHeight }
        let wasExpanded = islandWasExpanded
        islandWasExpanded = placement.expanded
        if !island.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ||
            abs(island.frame.maxY - frame.maxY) > 1 || abs(island.frame.midX - frame.midX) > 1 {
            stopIslandMotion()
            island.setFrame(frame, display: true)
            if !island.isVisible { island.orderFrontRegardless() }
        } else if islandTarget != frame && (islandMotion != nil || island.frame != frame) {
            islandSpring = placement.expanded ? IslandPlacement.openSpring
                : (wasExpanded ? IslandPlacement.closeSpring : IslandPlacement.peekSpring)
            islandTarget = frame
            guard islandMotion == nil else { return }
            islandAnimatedSize = island.frame.size
            islandTick = CACurrentMediaTime()
            if let view = island.contentView {
                islandMotion = DisplayTicker(view: view) { [weak self] time in self?.animateIsland(at: time) }
            }
        }
    }

    private func stopIslandMotion() {
        islandMotion?.stop()
        islandMotion = nil
        islandTarget = nil
        islandVelocity = .zero
    }

    private func animateIsland(at now: Double) {
        guard let island, let target = islandTarget else { stopIslandMotion(); return }
        let dt = min(0.05, max(0, now - islandTick))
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
        if abs(width - target.width) < 0.75 && abs(height - target.height) < 0.75 &&
            abs(islandVelocity.width) < 8 && abs(islandVelocity.height) < 8 {
            island.setFrame(target, display: true)
            stopIslandMotion()
        } else {
            island.setFrame(CGRect(x: target.midX - width / 2, y: target.maxY - height,
                                   width: width, height: height), display: true)
        }
    }

    private func updateLockState(_ locked: Bool) {
        screenLocked = locked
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
        let manuallyEnabled = defaults.bool(forKey: "desktopEnabled") && desktopRequested
        guard (automatic || manuallyEnabled), let screen = preferredScreen else {
            desktop?.close()
            desktop = nil
            return
        }
        if desktop == nil {
            let panel = makePanel(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1))
            panel.ignoresMouseEvents = true
            panel.contentView = nil
            desktop = panel
        }
        let showAutomaticLyrics = automatic && !manuallyEnabled
        if desktop?.contentView == nil || desktopShowsAutomaticLyrics != showAutomaticLyrics {
            desktopShowsAutomaticLyrics = showAutomaticLyrics
            desktop?.contentView = NSHostingView(rootView:
                DesktopSurface(media: media, automaticLyrics: showAutomaticLyrics).environment(\.colorScheme, .dark))
        }
        if desktop?.frame != screen.frame { desktop?.setFrame(screen.frame, display: true) }
        if desktop?.isVisible == false { desktop?.orderFrontRegardless() }
    }

    func showLockLyricsPreview() {
        guard let screen = preferredScreen else { return }
        closeStage()
        let panel = makePanel(level: .floating, allSpaces: false)
        stage = panel
        let dismiss: () -> Void = { [weak self] in self?.closeStage() }
        panel.dismiss = dismiss
        panel.contentView = NSHostingView(rootView:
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
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func lockCardFrame(on screen: NSScreen, lyrics: Bool) -> CGRect {
        let width = min(lyrics ? 600 : 390, screen.frame.width * 0.72)
        let height = min(lyrics ? 270 : 230, screen.frame.height * 0.3)
        return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.minY + 38,
                      width: width, height: height)
    }

    private func syncLockSurface() {
        let defaults = UserDefaults.standard
        let lyrics = defaults.bool(forKey: "lyricsLocked")
        guard screenLocked, media.track?.isPlaying == true,
              lyrics || defaults.bool(forKey: "lockEnabled"), let screen = preferredScreen else {
            lockSurface?.close()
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
        if !panel.isVisible { panel.orderFrontRegardless() }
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
        panel.dismiss = { [weak self] in self?.closeStage() }
        panel.contentView = NSHostingView(rootView:
            LockPreview(media: media, onCover: { [weak self, weak panel] in
                guard let self, let panel, self.stage === panel else { return }
                self.renderLyrics(in: panel, dismiss: { [weak self] in self?.renderLockPreview() })
            },
                        dismiss: { [weak self] in self?.closeStage() })
                .environment(\.colorScheme, .dark)
        )
    }

    private func closeStage() {
        stage?.close()
        stage = nil
    }

    private func setAwake(_ awake: Bool) {
        guard awake != keepingAwake else { return }
        if awake {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                      IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                      "Aftertone lyrics" as CFString, &awakeAssertion)
            keepingAwake = result == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(awakeAssertion)
            keepingAwake = false
        }
    }
}
