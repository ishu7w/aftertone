import AppKit
import SwiftUI
import Combine

// Avoid requiring the optional SwiftUI macro plugin in Command Line Tools.
typealias StoredViewState<T> = SwiftUI.State<T>

final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }

    // A menu bar app stays in front after its last window. Typing would go nowhere, and Command-Q would quit Aftertone instead of the app on screen.
    override func close() {
        super.close()
        guard NSApp.isActive, NSApp.keyWindow == nil, let next = Self.appOnTop() else { return }
        NSApp.yieldActivation(to: next)
        next.activate(from: .current)
    }

    // The other app whose window lies highest.
    static func appOnTop() -> NSRunningApplication? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        for window in windows where window[kCGWindowLayer] as? Int == 0 {
            guard let pid = window[kCGWindowOwnerPID] as? pid_t, pid != getpid(),
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
            return app
        }
        return nil
    }
}

#if !AFTERTONE_TEST
@main
#endif
@MainActor
enum Aftertone {
    static func main() {
        let app = NSApplication.shared
        if Bundle.main.bundleIdentifier == Preferences.domain {
            replaceOthers(Preferences.domain)
            Preferences.migrate(.standard, from: Preferences.legacyDomain, to: Preferences.domain)
        }
        let delegate = AftertoneDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    // An older copy left running after an update would put its Island under the new one. The copy opened last stays.
    static func replaceOthers(_ identifier: String) {
        let mine = NSRunningApplication.current.launchDate ?? .now
        // Two copies started together, as at login, must not close each other.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            let theirs = $0.launchDate ?? .distantPast
            return $0.processIdentifier != getpid() && (theirs, $0.processIdentifier) < (mine, getpid())
        }
        others.forEach { $0.terminate() }
        // It puts the equalizer of Music back before it leaves.
        let limit = Date.now + 5
        while others.contains(where: { !$0.isTerminated }), .now < limit { RunLoop.current.run(until: .now + 0.05) }
    }
}

@MainActor
final class AftertoneDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let media = MediaModel()
    let system = SystemFeatures()
    lazy var overlays = OverlayController(media: media, system: system)
    private lazy var statusMenu = StatusMenu(media: media, target: self)
    private var status: NSStatusItem?
    private var songName: AnyCancellable?
    private var window: NSWindow?
    private var artwork: AnyCancellable?
    private var glowPlayback: AnyCancellable?
    private var spotifyPlayback: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            "islandEnabled": true, "islandSize": "Compact", "islandLook": "Black",
            "islandShape": "Classic", "islandCover": "Big Cover", "islandTimer": true,
            "islandNotes": true, "islandSongName": true, "islandLyrics": true, "desktopStyle": "Turntable", "lyricsStyle": "Lines",
            "lyricsBackground": "Black", "lyricsColor": "From the Album", "lyricsScatter": 0.35,
            "lockRecord": true, "lockGlass": "Liquid", "glowStyle": "Edges",
            "glowThickness": 0.35, "glowBrightness": 0.6, "glowMotion": "To the Beat",
            "glowColors": "From the Album", "keyStyle": "Office", "windowLook": "Album",
            "headphonesEnabled": true, "headphonesStyle": "360°"
        ])
        NSApp.mainMenu = makeMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "opticaldisc.fill", accessibilityDescription: "Aftertone")
        item.menu = statusMenu.menu
        songName = media.$track.map(StatusMenu.tip).removeDuplicates().sink { [weak item] in item?.button?.toolTip = $0 }
        status = item
        artwork = media.$artwork.sink { [weak self] image in self?.system.setArtwork(image) }
        glowPlayback = media.$track.map { $0?.isPlaying }.removeDuplicates().sink { [weak self] playing in
            self?.system.setMediaPlaying(playing)
        }
        spotifyPlayback = media.$track.map { $0?.source == .spotify ? $0?.isPlaying : nil }
            .removeDuplicates().sink { [weak self] playing in
                self?.system.setSpotifyPlaying(playing)
            }
        media.setLyricsEnabled(UserDefaults.standard.bool(forKey: "lyricsEnabled"))
        media.setBrowserEnabled(UserDefaults.standard.bool(forKey: "browserEnabled"))
        media.shortcuts.configure(enabled: UserDefaults.standard.bool(forKey: "playbackShortcuts"), media: media)
        media.start()
        overlays.start()
        system.refresh()
        if Preferences.claimFirstWindow(.standard) { showSettings() }
    }

    // A menu bar app shows no menus of its own, but text fields need them for copy, paste and undo, and windows for closing.
    func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(title: String, action: Selector, key: String)]) {
            let menu = NSMenu(title: title)
            for item in items { menu.addItem(withTitle: item.title, action: item.action, keyEquivalent: item.key) }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            bar.addItem(holder)
        }
        add("Aftertone", [("Settings…", #selector(showSettings), ","), ("Quit Aftertone", #selector(quit), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"),
                     ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                     ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }

    // The Island takes typing while another app is in front. There, Command-Q and Command-comma are not meant for Aftertone.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        NSApp.isActive
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await system.restoreMusicBeforeQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        media.shortcuts.stop()
        media.stop()
        overlays.stop()
        system.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    @objc func showSettings() {
        if window == nil {
            let frame = NSRect(x: 0, y: 0, width: 600, height: 480)
            let panel = SettingsWindow(contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            panel.title = "Aftertone"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            // Only the close button. This window does not resize or belong in the Dock.
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            // Settings opened on another desktop come here, instead of taking the person there.
            panel.collectionBehavior = .moveToActiveSpace
            panel.isOpaque = false
            panel.backgroundColor = .clear
            let view = NSHostingView(rootView: SettingsView(media: media, system: system, overlays: overlays, close: { [weak panel] in panel?.close() }))
            // The design fills the window up to its top edge, with the close button on the sidebar.
            view.safeAreaRegions = []
            panel.contentView = view
            panel.center()
            window = panel
        }
        // The full-screen lyrics and previews lie above every window and would hide this one.
        overlays.closeStage()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc func connect() { media.connect() }
    @objc func showLyrics() { overlays.showLyrics() }
    @objc func showLock() { overlays.showLockPreview() }
    @objc func quit() { NSApp.terminate(nil) }
}
