import AppKit
import SwiftUI

@MainActor
func checkInterface() async throws {
    let old = "local.aftertone.test." + UUID().uuidString
    let new = "local.aftertone.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: new)!
    defer {
        defaults.removePersistentDomain(forName: old)
        defaults.removePersistentDomain(forName: new)
    }
    defaults.setPersistentDomain(["islandMemo": "private", "islandSize": "Big", "lyricsOffset": 1.5,
                                  "lyricsEnabled": true, "unrelated": "ignored"], forName: old)
    defaults.set("Compact", forKey: "islandSize")
    Preferences.migrate(defaults, from: old, to: new)
    precondition(defaults.string(forKey: "islandMemo") == "private")
    precondition(defaults.string(forKey: "islandSize") == "Compact")
    precondition(defaults.object(forKey: "unrelated") == nil)
    defaults.removeObject(forKey: "islandMemo")
    Preferences.migrate(defaults, from: old, to: new)
    precondition(defaults.object(forKey: "islandMemo") == nil)
    defaults.set("private", forKey: "islandMemo")
    let data = try JSONEncoder().encode(Preferences.File(defaults))
    let json = String(decoding: data, as: UTF8.self)
    precondition(!json.contains("islandMemo") && !json.contains("lyricsEnabled"))
    var file = try JSONDecoder().decode(Preferences.File.self, from: data)
    defaults.set(0, forKey: "lyricsOffset")
    try file.apply(to: defaults)
    precondition(defaults.double(forKey: "lyricsOffset") == 1.5)
    file.flags["keysEnabled"] = true
    file.styles["islandSize"] = "Big"
    do {
        try file.apply(to: defaults)
        preconditionFailure("Invalid setting accepted")
    } catch CocoaError.fileReadCorruptFile {}
    precondition(defaults.string(forKey: "islandSize") == "Compact")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = LyricStore(support: folder)
    try store.save("[00:01]Older import", for: "test")
    try FileManager.default.moveItem(at: folder.appendingPathComponent("Aftertone"),
                                     to: folder.appendingPathComponent("Needle Replica"))
    precondition(store.read("test")?.first?.text == "Older import")
    try store.save("[00:02]New import", for: "test")
    do {
        try store.save("No timing", for: "test")
        preconditionFailure("Untimed lyrics replaced a valid import")
    } catch CocoaError.fileReadCorruptFile {}
    precondition(store.read("test")?.first?.text == "New import" && store.read("other") == nil)
    // Lyrics found online are saved apart from imports, and the ones not played for longest make room.
    let caches = LyricStore(support: folder, caches: folder.appendingPathComponent("Caches"))
    let found = [LyricLine(time: 1.5, text: "Found online", id: 0, wordOffsets: [0, 0.4]), LyricLine(time: 4, text: "", id: 1)]
    precondition(caches.saved("online") == nil)
    caches.keep(found, for: "online")
    precondition(caches.saved("online") == found && caches.read("online") == nil && caches.read("test") != nil)
    for index in 0..<12 {
        caches.keep(found, for: "song \(index)", limit: 10)
        let name = try FileManager.default.contentsOfDirectory(at: caches.caches.appendingPathComponent("Aftertone/Lyrics"), includingPropertiesForKeys: nil)
        precondition(name.count <= 10)
        try await Task.sleep(for: .milliseconds(3))
    }
    precondition(caches.saved("online") == nil && caches.saved("song 11") == found)
    caches.forget()
    precondition(caches.saved("song 11") == nil && caches.read("test") != nil)
    try FileManager.default.removeItem(at: folder)

    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: ["islandTimer": true, "islandNotes": true])
    let placement = IslandPlacement()
    let media = MediaModel()
    let timer = IslandTimer()
    let surface = IslandSurface(media: media, placement: placement, system: nil, resize: {},
                                lyrics: {}, timer: timer)
    let host = NSHostingView(rootView: surface)
    for expanded in [false, true, false, true] {
        placement.setExpanded(expanded, reduceMotion: true)
        host.frame = NSRect(x: 0, y: 0, width: expanded ? 358 : 184, height: expanded ? 214 : 29)
        host.layoutSubtreeIfNeeded()
        // The open page follows its window, so it never asks for more room than it gets while the Island grows.
        precondition(expanded ? host.fittingSize.height <= 214 : host.fittingSize.height == 29)
    }
    placement.move(by: 1)
    precondition(placement.page == .timer)
    timer.start()
    precondition(timer.end != nil)
    timer.cancel()
    precondition(timer.end == nil && !timer.finished)
    placement.move(by: -1)
    precondition(placement.page == .player)
    // Text fields and windows get their usual shortcuts, even though the app shows no menus.
    let delegate = AftertoneDelegate()
    let menu = delegate.makeMenu()
    let keys = menu.items.flatMap { $0.submenu?.items ?? [] }.map { $0.keyEquivalent }
    precondition(keys == [",", "q", "z", "Z", "x", "c", "v", "a", "w"])
    var closed = 0
    let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    let close = menu.items.last!.submenu!.items[0]
    precondition(!panel.validateUserInterfaceItem(close))
    panel.dismiss = { closed += 1 }
    precondition(panel.validateUserInterfaceItem(close))
    panel.performClose(nil)
    precondition(closed == 1)
    print("Preference migration, saved lyrics, shortcuts, safe settings transfer, Island layout, navigation and timer checks passed.")
}
