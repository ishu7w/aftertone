import CoreAudio
import Foundation

@MainActor
func checkDailyUse() async throws {
    // Player signals arrive while the app is in the background and stop on request.
    let name = "local.aftertone.test." + UUID().uuidString
    var received = 0
    let signals = PlayerSignals(names: [name]) { received += 1 }
    signals.start()
    signals.start()
    func post() async throws {
        DistributedNotificationCenter.default().postNotificationName(
            .init(name), object: nil, userInfo: nil, deliverImmediately: true)
        for _ in 0..<20 where received == 0 { try await Task.sleep(for: .milliseconds(50)) }
    }
    try await post()
    precondition(received == 1)
    signals.stop()
    received = 0
    try await post()
    precondition(received == 0)

    // The main window opens by itself only once.
    let domain = "local.aftertone.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    precondition(Preferences.claimFirstWindow(defaults))
    precondition(!Preferences.claimFirstWindow(defaults))

    // Song names appear once per song, only during playback.
    func track(_ id: String, playing: Bool = true, artist: String = "Artist", source: MediaSource = .spotify) -> MediaTrack {
        MediaTrack(id: id, title: "Song \(id)", artist: artist, album: "", duration: 100,
                   position: 0, isPlaying: playing, source: source)
    }
    var announcer = SongAnnouncer()
    precondition(announcer.announce(track("1"), enabled: true) == "Song 1 · Artist")
    precondition(announcer.announce(track("1"), enabled: true) == nil)
    precondition(announcer.announce(nil, enabled: true) == nil)
    precondition(announcer.announce(track("1"), enabled: true) == nil)
    precondition(announcer.announce(track("2", playing: false), enabled: true) == nil)
    precondition(announcer.announce(track("2", artist: ""), enabled: true) == "Song 2")
    precondition(announcer.announce(track("3"), enabled: false) == nil)
    precondition(announcer.announce(track("3"), enabled: true) == nil)
    precondition(announcer.announce(track("4", source: .chrome), enabled: true) == nil)
    let short = SongAnnouncer.width(of: "Hi", limit: 260)
    precondition(short > 0 && short < 60)
    precondition(SongAnnouncer.width(of: String(repeating: "Long title ", count: 80), limit: 260) == 260)

    // The switch travels in settings files, and files without it still import.
    var file = Preferences.File(defaults)
    precondition(file.flags["islandSongName"] == true)
    file.flags["islandSongName"] = false
    try file.apply(to: defaults)
    precondition(!defaults.bool(forKey: "islandSongName"))
    file.flags.removeValue(forKey: "islandSongName")
    try file.apply(to: defaults)
    // Words in the notch are a choice. They stay away until they are turned on.
    precondition(file.flags["islandLyrics"] == false)
    file.flags["islandLyrics"] = true
    try file.apply(to: defaults)
    precondition(Preferences.File(defaults).flags["islandLyrics"] == true)

    // Headphones are known by the jack, the device type, the name, or Bluetooth. Speakers are not mistaken for them.
    func worn(_ name: String, source: UInt32? = nil, terminal: UInt32? = nil, wireless: Bool = false) -> Bool {
        Headphones.matches(name: name, source: source, terminal: terminal, wireless: wireless)
    }
    precondition(worn("WH-1000XM5", wireless: true) && worn("My AirPods Pro") && worn("Bose QC45", wireless: true) && worn("Galaxy Buds2"))
    precondition(worn("External Headphones") && worn("MacBook Pro Speakers", source: Headphones.port) && worn("USB Audio", terminal: 0x0302))
    precondition(worn("Rockerz 450", wireless: true) && !worn("Unknown", terminal: UInt32(kAudioStreamTerminalTypeSpeaker), wireless: true))
    for speaker in ["JBL Flip 6", "HomePod", "Bose SoundLink Mini", "Echo Dot-1B2", "My Car", "Living Room Speaker"] {
        precondition(!worn(speaker, wireless: true), speaker)
    }
    precondition(!worn("MacBook Pro Speakers") && !worn("LG UltraFine Display Audio") && !worn("System Output"))
    precondition(Headphones.icon("My AirPods Pro") == "airpodspro" && Headphones.icon("AirPods Max") == "airpodsmax" && Headphones.icon("WH-1000XM5") == "headphones")

    // Repeat follows what each player supports. Volume stays within limits.
    precondition(RepeatMode.off.next(for: .music) == .all)
    precondition(RepeatMode.all.next(for: .music) == .one)
    precondition(RepeatMode.one.next(for: .music) == .off)
    precondition(RepeatMode.off.next(for: .spotify) == .all)
    precondition(RepeatMode.all.next(for: .spotify) == .off)
    let options = PlayerOptions(volume: 50, shuffle: false, repeats: .off)
    precondition(options.applying(.volume(140)).volume == 100)
    precondition(options.applying(.volume(-3)).volume == 0)
    precondition(options.applying(.shuffle(true)) == PlayerOptions(volume: 50, shuffle: true, repeats: .off))
    precondition(options.applying(.repeats(.one)).repeats == .one)

    // A reading that began before a change, or lands during one, is ignored.
    var changes = OptionChanges()
    let before = changes.revision
    changes.begin()
    precondition(!changes.accepts(before) && !changes.accepts(changes.revision))
    changes.begin()
    changes.finish()
    precondition(!changes.accepts(changes.revision))
    changes.finish()
    precondition(changes.accepts(changes.revision) && !changes.accepts(before))
    // After a tap on pause, late answers that still say "playing" are ignored for a moment. Everything else counts.
    var change = PlayChange()
    change.begin(trackID: "1", playing: false, at: 10)
    precondition(abs(change.patience(for: track("1"), at: 10.2)! - 1) < 0.001)
    precondition(change.patience(for: track("1", playing: false), at: 10.3) == nil && change.patience(for: track("1"), at: 10.4) == nil)
    change.begin(trackID: "1", playing: false, at: 20)
    precondition(change.patience(for: track("2"), at: 20.1) == nil)
    change.begin(trackID: "1", playing: false, at: 30)
    precondition(change.patience(for: track("1"), at: 31.3) == nil)
    change.begin(trackID: "1", playing: false, at: 40)
    precondition(change.patience(for: nil, at: 40.1) == nil)
    // Missing access is named, a refusal comes first and browsers never count as a player.
    let ask = OSStatus(errAEEventWouldRequireUserConsent), refused = OSStatus(errAEEventNotPermitted)
    precondition(PlayerAccess.problem([]) == nil)
    precondition(PlayerAccess.problem([(.spotify, OSStatus(procNotFound))]) == nil)
    precondition(PlayerAccess.problem([(.chrome, refused)]) == nil)
    precondition(PlayerAccess.problem([(.spotify, ask)]) == PlayerAccess(source: .spotify, refused: false))
    precondition(PlayerAccess.problem([(.spotify, ask), (.music, refused)]) == PlayerAccess(source: .music, refused: true))
    precondition(PlayerAccess(source: .spotify, refused: true).message.contains("Spotify"))
    print("Player signals, first window, song names, headphones, repeat, volume, play and pause, and stale reading checks passed.")
}
