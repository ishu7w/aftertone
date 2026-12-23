import AppKit
import UniformTypeIdentifiers

enum Preferences {
    static let domain = "io.github.ishu7w.Aftertone"
    static let legacyDomain = "local.allmac.needle-replica"
    static let choices: [String: [String]] = [
        "windowLook": ["Album", "Black", "White", "Glass"],
        "islandSize": ["Compact", "Big"], "islandLook": ["Black", "Glass", "Album"],
        "islandCover": ["Big Cover", "Small Vinyl"], "islandShape": ["Classic", "Floating"],
        "lockGlass": ["Liquid", "Frosted", "Dark"], "desktopStyle": ["Turntable", "Sleeve", "Aura", "Lyrics"],
        "lyricsStyle": ["Lines", "Big Words", "Lens", "Stars", "Terminal"],
        "lyricsBackground": ["Black", "White", "Cover", "Aura"],
        "lyricsColor": ["From the Album", "White", "Cyan", "Pink", "Green"],
        "glowStyle": ["Rim", "Edges", "Corners", "Sides"], "glowMotion": ["To the Beat", "Steady"],
        "glowColors": ["From the Album", "My Own"], "keyStyle": ["Office", "Retro"],
        "headphonesStyle": ["360°", "Icon"]
    ]
    static let sliders: [String: ClosedRange<Double>] = [
        "lyricsOffset": -2...2, "lyricsScatter": 0...1, "glowHue": 0...1,
        "glowThickness": 0...1, "glowBrightness": 0...1, "islandWidth": 0...1
    ]
    static let switches = ["islandEnabled", "islandCollapseOnExit", "islandTimer", "islandNotes", "islandWeather",
                           "islandCalendar", "islandMirror", "islandSongName", "islandLyrics", "islandSwipe",
                           "lockRecord", "lyricsCover", "headphonesEnabled", "lowPower"]
    // Migrate private and device-specific state locally. Never include it in portable files.
    static let local = ["islandMemo", "lyricsEnabled", "browserEnabled", "lockEnabled", "lyricsLocked", "glowOnLock",
                        "lockEffectsAwake", "lockSound", "unlockSound", "desktopShown", "lyricsDesktop", "lyricsAwake",
                        "soundEnabled", "spotifyEQEnabled", "glowEnabled", "keysEnabled", "keyBuddy",
                        "needleEQRestorePreset", "needleEQRestoreEnabled", "needleEQRestorePending"] + (0..<5).map { "eqBand\($0)" }

    static func migrate(_ defaults: UserDefaults, from old: String, to new: String) {
        var current = defaults.persistentDomain(forName: new) ?? [:]
        guard current["didMigrate04"] == nil else { return }
        let previous = defaults.persistentDomain(forName: old) ?? [:]
        for key in Array(choices.keys) + Array(sliders.keys) + switches + local where current[key] == nil {
            current[key] = previous[key]
        }
        current["didMigrate04"] = true
        defaults.setPersistentDomain(current, forName: new)
    }

    // The main window introduces the app once. Later launches, including login, stay in the menu bar.
    static func claimFirstWindow(_ defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: "didShowWindow") else { return false }
        defaults.set(true, forKey: "didShowWindow")
        return true
    }

    struct File: Codable {
        var version = 1
        var styles: [String: String]
        var levels: [String: Double]
        var flags: [String: Bool]

        init(_ defaults: UserDefaults) {
            styles = choices.mapValues { $0[0] }
            for key in choices.keys { styles[key] = defaults.string(forKey: key) ?? styles[key] }
            levels = sliders.mapValues { _ in 0 }
            for key in sliders.keys {
                let fallback: Double = ["islandWidth": 0.0, "glowHue": 0.52][key] ?? 0.0
                levels[key] = defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
            }
            flags = Dictionary(uniqueKeysWithValues: switches.map { key in
                (key, defaults.object(forKey: key) == nil ? ["islandCollapseOnExit", "islandSongName", "islandLyrics", "islandSwipe"].contains(key) : defaults.bool(forKey: key))
            })
        }

        func apply(to defaults: UserDefaults) throws {
            guard version == 1, !styles.isEmpty,
                  styles.allSatisfy({ choices[$0.key]?.contains($0.value) == true }),
                  levels.allSatisfy({ sliders[$0.key]?.contains($0.value) == true }),
                  flags.keys.allSatisfy({ switches.contains($0) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for (key, value) in styles { defaults.set(value, forKey: key) }
            for (key, value) in levels { defaults.set(value, forKey: key) }
            for (key, value) in flags { defaults.set(value, forKey: key) }
        }
    }

    @MainActor static func transfer(export: Bool) -> String {
        let panel = export ? NSSavePanel() : NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if export { panel.nameFieldStringValue = "Aftertone.json" }
        guard panel.runModal() == .OK, let url = panel.url else { return "" }
        do {
            if export {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(File(.standard)).write(to: url, options: .atomic)
                return "Settings exported."
            }
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 65536 else {
                return "Choose an Aftertone settings file smaller than 64 KB."
            }
            try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).apply(to: .standard)
            return "Settings imported."
        } catch { return "Couldn’t \(export ? "export" : "import") settings. \(error.localizedDescription)" }
    }
}

extension NSScreen {
    var aftertoneID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
