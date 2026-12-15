import AppKit
import SwiftUI

@MainActor
func checkInterface() throws {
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
    try FileManager.default.removeItem(at: folder)

    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: ["islandTimer": true, "islandNotes": true])
    let placement = IslandPlacement()
    let media = MediaModel()
    let timer = IslandTimer()
    let surface = IslandSurface(media: media, placement: placement, system: nil, resize: {},
                                desktop: {}, lyrics: {}, timer: timer)
    let host = NSHostingView(rootView: surface)
    for expanded in [false, true, false, true] {
        placement.setExpanded(expanded, reduceMotion: true)
        host.frame = NSRect(x: 0, y: 0, width: expanded ? 358 : 184, height: expanded ? 214 : 29)
        host.layoutSubtreeIfNeeded()
        precondition(host.fittingSize.height >= (expanded ? 200 : 29))
    }
    placement.move(by: 1)
    precondition(placement.page == .timer)
    timer.start()
    precondition(timer.end != nil)
    timer.cancel()
    precondition(timer.end == nil && !timer.finished)
    placement.move(by: -1)
    precondition(placement.page == .player)
    print("Preference migration, safe settings transfer, Island layout, navigation and timer checks passed.")
}
