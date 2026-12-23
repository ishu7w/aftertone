import AppKit

// The menu of the menu bar icon.
@MainActor
func checkMenu() {
    let domain = "local.aftertone.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let media = MediaModel(), delegate = AftertoneDelegate()
    let status = StatusMenu(media: media, target: delegate, defaults: defaults), menu = status.menu
    func shown() -> [String] { menu.items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "-" : $0.title } }
    func checked() -> [String] { menu.items.filter { $0.state == .on }.map(\.title) }
    func track(playing: Bool, title: String = "Golden Hour") -> MediaTrack {
        MediaTrack(id: "1", title: title, artist: "Nova Lane", album: "", duration: 200, position: 50, isPlaying: playing, source: .spotify)
    }
    let rest = ["-", "Open Lyrics", "Lock Screen Preview", "-", "Notch Island", "Beat Glow", "Desktop Scene", "-", "Settings…", "Quit Aftertone"]

    // Without a song there is one quiet line. A player that needs permission says so and offers the way out.
    status.show(nil, cover: nil, access: nil, position: 0)
    precondition(shown() == ["Nothing Playing"] + rest)
    let access = PlayerAccess(source: .music, refused: true)
    status.show(nil, cover: nil, access: access, position: 0)
    precondition(shown() == ["Not Connected", "Connect"] + rest && status.note.text == access.message)
    precondition(status.note.frame.width == SongHeader.width && status.note.frame.height > 30)
    status.show(track(playing: true), cover: nil, access: access, position: 50)
    precondition(shown() == ["Now Playing"] + rest)
    // Nothing in the menu is a dead end.
    for item in menu.items where item.isEnabled && !item.isSeparatorItem {
        precondition(item.target?.responds(to: item.action) == true, item.title)
    }
    precondition(menu.items.filter { !$0.keyEquivalent.isEmpty }.map { $0.title + $0.keyEquivalent } == ["Settings…,", "Quit Aftertoneq"])

    // Check marks show what is on now, and choosing an item changes the setting itself.
    defaults.set(true, forKey: "islandEnabled")
    defaults.set(false, forKey: "glowEnabled")
    defaults.set(true, forKey: "desktopShown")
    status.menuNeedsUpdate(menu)
    precondition(checked() == ["Notch Island", "Desktop Scene"])
    for title in ["Notch Island", "Beat Glow"] { menu.performActionForItem(at: menu.indexOfItem(withTitle: title)) }
    precondition(!defaults.bool(forKey: "islandEnabled") && defaults.bool(forKey: "glowEnabled"))
    status.menuNeedsUpdate(menu)
    precondition(checked() == ["Beat Glow", "Desktop Scene"])

    // The song, and a button that says what it will do.
    var pressed: [String] = []
    let header = SongHeader(back: { pressed.append("back") }, play: { pressed.append("play") }, forward: { pressed.append("forward") })
    let width = header.frame.width
    header.show(track(playing: true, title: String(repeating: "Long title ", count: 40)), cover: nil, position: 50, moving: true, shortcuts: true)
    precondition(header.play.accessibilityLabel() == "Pause" && header.play.toolTip == "Pause  ⌃⌥⌘Space" && header.artist.stringValue == "Nova Lane")
    precondition(header.frame.width == width && header.title.frame.maxX <= width)
    header.show(track(playing: false), cover: nil, position: 50, moving: false, shortcuts: false)
    precondition(header.play.accessibilityLabel() == "Play" && header.play.toolTip == "Play" && header.title.stringValue == "Golden Hour")
    [header.back, header.play, header.forward].forEach { $0.performClick(nil) }
    precondition(pressed == ["back", "play", "forward"])

    // The line stands where the song is, moves only in an open menu and stays put when the menu closes.
    let line = header.line
    precondition(line.accessibilityValue() as? String == "0:50" && abs(line.fill.position.x + 0.75 * line.bounds.width) < 0.01)
    header.show(track(playing: true), cover: nil, position: 50, moving: true, shortcuts: false)
    precondition(line.fill.animation(forKey: "play")?.duration == 150)
    header.rest()
    precondition(line.fill.animationKeys() == nil && abs(line.fill.position.x + 0.75 * line.bounds.width) < 1)

    // A closed menu follows nothing.
    precondition(status.watch == nil)
    status.menuWillOpen(menu)
    precondition(status.watch != nil && shown().first == "Nothing Playing")
    status.show(track(playing: true), cover: nil, access: nil, position: 50)
    precondition(status.header.line.fill.animationKeys() != nil)
    status.menuDidClose(menu)
    precondition(status.watch == nil && status.header.line.fill.animationKeys() == nil)
    status.show(track(playing: true), cover: nil, access: nil, position: 50)
    precondition(status.header.line.fill.animationKeys() == nil)

    // Settings give the keyboard back to an app a person can see, never to Aftertone itself.
    precondition(SettingsWindow.appOnTop()?.processIdentifier != getpid())
    precondition(StatusMenu.tip(nil) == "Aftertone" && StatusMenu.tip(track(playing: true)) == "Golden Hour · Nova Lane")
    precondition(NSImage(systemSymbolName: "opticaldisc.fill", accessibilityDescription: "Aftertone")?.isTemplate == true)
    print("Menu items, check marks, song, buttons and resting checks passed.")
}
