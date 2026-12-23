import AppKit
import SwiftUI
import Combine
import ServiceManagement

// Avoid requiring the optional SwiftUI macro plugin in Command Line Tools.
typealias StoredViewState<T> = SwiftUI.State<T>

private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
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
            Preferences.migrate(.standard, from: Preferences.legacyDomain, to: Preferences.domain)
        }
        let delegate = AftertoneDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AftertoneDelegate: NSObject, NSApplicationDelegate {
    let media = MediaModel()
    let system = SystemFeatures()
    lazy var overlays = OverlayController(media: media, system: system)
    private var status: NSStatusItem?
    private var window: NSWindow?
    private var artwork: AnyCancellable?
    private var glowPlayback: AnyCancellable?
    private var spotifyPlayback: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            "islandEnabled": true, "islandSize": "Compact", "islandLook": "Black",
            "islandShape": "Classic", "islandCover": "Big Cover", "islandTimer": true,
            "islandNotes": true, "islandSongName": true, "desktopStyle": "Turntable", "lyricsStyle": "Lines",
            "lyricsBackground": "Black", "lyricsColor": "From the Album", "lyricsScatter": 0.35,
            "lockRecord": true, "lockGlass": "Liquid", "glowStyle": "Edges",
            "glowThickness": 0.35, "glowBrightness": 0.6, "glowMotion": "To the Beat",
            "glowColors": "From the Album", "keyStyle": "Office", "windowLook": "Album",
            "headphonesEnabled": true, "headphonesStyle": "360°"
        ])
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "opticaldisc.fill", accessibilityDescription: "Aftertone")
        let menu = NSMenu()
        for (title, selector, key) in [
            ("Open Aftertone", #selector(showSettings), ","),
            ("Toggle Island", #selector(toggleIsland), ""),
            ("Toggle Desktop Scene", #selector(toggleDesktop), ""),
            ("Connect Spotify or Music", #selector(connect), ""),
            ("Open Lyrics", #selector(showLyrics), ""),
            ("Lock Screen Preview", #selector(showLock), ""),
            ("Quit Aftertone", #selector(quit), "q")
        ] {
            let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            entry.target = self
            menu.addItem(entry)
        }
        item.menu = menu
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
        overlays.openSettings = { [weak self] in self?.showSettings() }
        overlays.start()
        system.refresh()
        if Preferences.claimFirstWindow(.standard) { showSettings() }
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
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.contentView = NSHostingView(rootView: SettingsView(media: media, system: system, overlays: overlays, close: { [weak panel] in panel?.orderOut(nil) }))
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc func connect() { media.connect() }
    @objc func toggleIsland() { overlays.toggleIsland() }
    @objc func toggleDesktop() { overlays.toggleDesktop() }
    @objc func showLyrics() { overlays.showLyrics() }
    @objc func showLock() { overlays.showLockPreview() }
    @objc func quit() { NSApp.terminate(nil) }
}
