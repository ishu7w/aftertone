import AppKit
import Combine

// The menu of the menu bar icon. It follows the music only while it is open.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    let header: SongHeader
    let note = MenuNote()
    private(set) var watch: AnyCancellable?
    private let media: MediaModel
    private let defaults: UserDefaults
    private let song = NSMenuItem(title: "Now Playing", action: nil, keyEquivalent: "")
    private let nothing = NSMenuItem(title: "Nothing Playing", action: nil, keyEquivalent: "")
    private let blocked = NSMenuItem(title: "Not Connected", action: nil, keyEquivalent: "")
    private let words = NSMenuItem(title: "Lyrics in the Notch", action: nil, keyEquivalent: "")
    private let connect = NSMenuItem(title: "Connect", action: #selector(AftertoneDelegate.connect), keyEquivalent: "")

    init(media: MediaModel, target: AnyObject, defaults: UserDefaults = .standard) {
        self.media = media
        self.defaults = defaults
        header = SongHeader(back: media.previous, play: media.togglePlayback, forward: media.next)
        super.init()
        func command(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        func option(_ title: String, _ key: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(flip), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            return item
        }
        words.target = self
        words.action = #selector(flip)
        words.representedObject = "islandLyrics"
        words.indentationLevel = 1
        song.view = header
        blocked.view = note
        connect.target = target
        // The arrow keys pass over these. The buttons in the song still answer to clicks.
        [song, nothing, blocked].forEach { $0.isEnabled = false }
        menu.autoenablesItems = false
        menu.delegate = self
        menu.items = [
            song, nothing, blocked, connect,
            .separator(),
            command("Open Lyrics", #selector(AftertoneDelegate.showLyrics)),
            command("Lock Screen Preview", #selector(AftertoneDelegate.showLock)),
            .separator(),
            option("Notch Island", "islandEnabled"),
            words,
            option("Beat Glow", "glowEnabled"),
            option("Desktop Scene", "desktopShown"),
            .separator(),
            command("Settings…", #selector(AftertoneDelegate.showSettings), ","),
            command("Quit Aftertone", #selector(AftertoneDelegate.quit), "q")
        ]
    }

    // What the pointer reads on the menu bar icon.
    static func tip(_ track: MediaTrack?) -> String {
        guard let track else { return "Aftertone" }
        return track.artist.isEmpty ? track.title : track.title + " · " + track.artist
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            if let key = item.representedObject as? String { item.state = defaults.bool(forKey: key) ? .on : .off }
        }
        words.isEnabled = defaults.bool(forKey: "islandEnabled")
        words.toolTip = defaults.bool(forKey: "lyricsEnabled") ? nil : "For the words of online songs, turn on Find Lyrics Online in Lyrics settings."
        update()
    }

    func menuWillOpen(_ menu: NSMenu) {
        // The model announces a change just before it happens.
        watch = media.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in if self?.watch != nil { self?.update() } }
        }
        update()
    }

    func menuDidClose(_ menu: NSMenu) {
        watch = nil
        header.rest()
    }

    private func update() {
        show(media.track, cover: media.artwork, access: media.access, position: media.position)
    }

    func show(_ track: MediaTrack?, cover: NSImage?, access: PlayerAccess?, position: Double) {
        if let track {
            let shortcuts = defaults.bool(forKey: "playbackShortcuts") && media.shortcuts.message.isEmpty
            header.show(track, cover: cover, position: position, moving: track.isPlaying && watch != nil, shortcuts: shortcuts)
        } else if let access {
            note.text = access.message
        }
        // Hiding an item that is hidden already would still lay the open menu out again.
        for (item, shown) in [(song, track != nil), (nothing, track == nil && access == nil),
                              (blocked, track == nil && access != nil), (connect, track == nil && access != nil)] where item.isHidden == shown {
            item.isHidden = !shown
        }
    }

    @objc private func flip(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        defaults.set(!defaults.bool(forKey: key), forKey: key)
    }
}

// The song at the top of the menu. AppKit controls answer to clicks here while the menu stays open.
@MainActor
final class SongHeader: NSView {
    static let width: CGFloat = 288, margin: CGFloat = 16
    let title = NSTextField(labelWithString: "")
    let artist = NSTextField(labelWithString: "")
    let back: MenuButton
    let play: MenuButton
    let forward: MenuButton
    let line = SongLine(frame: NSRect(x: words, y: 48, width: width - margin - words, height: 3))
    private static let words = margin + 70 + 12
    private let cover = MenuCover(frame: NSRect(x: margin, y: 9, width: 70, height: 70))

    override var isFlipped: Bool { true }

    init(back: @escaping () -> Void, play: @escaping () -> Void, forward: @escaping () -> Void) {
        self.back = MenuButton("backward.fill", 13, press: back)
        self.play = MenuButton("play.fill", 17, press: play)
        self.forward = MenuButton("forward.fill", 13, press: forward)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 88))
        for (label, top, font, color) in [(title, CGFloat(7), NSFont.systemFont(ofSize: 13, weight: .semibold), NSColor.labelColor),
                                          (artist, CGFloat(24), NSFont.systemFont(ofSize: 12), NSColor.secondaryLabelColor)] {
            label.font = font
            label.textColor = color
            label.lineBreakMode = .byTruncatingTail
            label.allowsExpansionToolTips = true
            label.frame = NSRect(x: line.frame.minX - 2, y: top, width: line.frame.width + 4, height: 17)
        }
        for (index, button) in [self.back, self.play, self.forward].enumerated() {
            button.frame = NSRect(x: line.frame.midX - 14 + CGFloat(index - 1) * 44, y: 54, width: 28, height: 28)
        }
        subviews = [cover, title, artist, self.back, self.play, self.forward, line]
    }

    required init?(coder: NSCoder) { nil }

    func show(_ track: MediaTrack, cover artwork: NSImage?, position: Double, moving: Bool, shortcuts: Bool) {
        title.stringValue = track.title
        artist.stringValue = track.artist
        cover.artwork = artwork
        play.icon = track.isPlaying ? "pause.fill" : "play.fill"
        for (button, name, keys) in [(back, "Back", "←"), (play, track.isPlaying ? "Pause" : "Play", "Space"), (forward, "Forward", "→")] {
            button.setAccessibilityLabel(name)
            button.toolTip = shortcuts ? "\(name)  ⌃⌥⌘\(keys)" : name
        }
        line.show(position, of: track.duration, moving: moving)
    }

    // Nothing moves in a closed menu, and the pointer leaves no mark for the next time.
    func rest() {
        line.rest()
        [back, play, forward].forEach { $0.near = false }
    }
}

// Lines of text that wrap instead of making the menu wide.
@MainActor
final class MenuNote: NSView {
    private let label = NSTextField(wrappingLabelWithString: "")

    var text: String {
        get { label.stringValue }
        set {
            guard newValue != text else { return }
            label.stringValue = newValue
            let width = SongHeader.width - 2 * SongHeader.margin
            let height = ceil(label.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height)
            label.frame = NSRect(x: SongHeader.margin - 2, y: 6, width: width, height: height)
            setFrameSize(NSSize(width: SongHeader.width, height: height + 12))
        }
    }

    init() {
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }
}

@MainActor
final class MenuButton: NSButton {
    var icon: String { didSet { if icon != oldValue { drawIcon() } } }
    var near = false { didSet { if near != oldValue { needsDisplay = true } } }
    private let points: CGFloat
    private let press: () -> Void

    init(_ icon: String, _ points: CGFloat, press: @escaping () -> Void) {
        self.icon = icon
        self.points = points
        self.press = press
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        contentTintColor = .labelColor
        target = self
        action = #selector(pressed)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        drawIcon()
    }

    required init?(coder: NSCoder) { nil }

    private func drawIcon() {
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: points, weight: .semibold))
    }

    @objc private func pressed() { press() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { near = true }
    override func mouseExited(with event: NSEvent) { near = false }

    override func draw(_ dirtyRect: NSRect) {
        if near {
            NSColor.menuInk(0.12).setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        super.draw(dirtyRect)
    }
}

@MainActor
private final class MenuCover: NSView {
    var artwork: NSImage? { didSet { if artwork !== oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).addClip()
        if let artwork, artwork.size.width > 0, artwork.size.height > 0 {
            NSGraphicsContext.current?.imageInterpolation = .high
            let scale = max(bounds.width / artwork.size.width, bounds.height / artwork.size.height)
            let size = NSSize(width: artwork.size.width * scale, height: artwork.size.height * scale)
            artwork.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
        } else {
            NSColor.menuInk(0.1).setFill()
            bounds.fill()
            let look = NSImage.SymbolConfiguration(pointSize: 21, weight: .semibold).applying(.init(paletteColors: [.menuInk(0.5)]))
            if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.withSymbolConfiguration(look) {
                note.draw(in: NSRect(x: bounds.midX - note.size.width / 2, y: bounds.midY - note.size.height / 2,
                                     width: note.size.width, height: note.size.height))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        // Keeps a dark cover apart from a dark menu.
        NSColor.menuInk(0.15).setStroke()
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 8.75, yRadius: 8.75)
        edge.lineWidth = 0.5
        edge.stroke()
    }
}

private extension NSColor {
    // The quieter system colors are made for text on glass and come out reversed in drawings. This one does not.
    @MainActor static func menuInk(_ strength: CGFloat) -> NSColor {
        labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? min(1, strength * 2) : strength)
    }
}

// How far the song is. Core Animation moves it, so the app does nothing meanwhile.
@MainActor
final class SongLine: NSView {
    let fill = CALayer()
    private var start = 0.0
    private var since = 0.0
    private var duration = 0.0
    private var moving = false

    private var position: Double {
        min(duration, start + (moving ? ProcessInfo.processInfo.systemUptime - since : 0))
    }

    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = frame.height / 2
        layer?.masksToBounds = true
        fill.anchorPoint = .zero
        fill.bounds = bounds
        fill.cornerRadius = frame.height / 2
        layer?.addSublayer(fill)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Playback position")
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor.menuInk(0.16).cgColor
        fill.backgroundColor = NSColor.menuInk(0.6).cgColor
        CATransaction.commit()
    }

    override func accessibilityValue() -> Any? { overlayTime(position) }

    // The line slides in from the left, so its rounded end keeps its shape.
    func show(_ position: Double, of duration: Double, moving: Bool) {
        start = min(max(0, position), max(0, duration))
        since = ProcessInfo.processInfo.systemUptime
        self.duration = max(0, duration)
        self.moving = moving
        isHidden = duration <= 0
        guard duration > 0 else { return fill.removeAllAnimations() }
        let place = (start / duration - 1) * bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.removeAllAnimations()
        fill.position.x = moving ? 0 : place
        if moving {
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = place
            slide.duration = max(0.01, duration - start)
            slide.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
            fill.add(slide, forKey: "play")
        }
        CATransaction.commit()
    }

    func rest() { show(position, of: duration, moving: false) }
}
