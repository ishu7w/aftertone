import AppKit
import CoreAudio

// A pretend player inside this program. It answers the same Apple events as Spotify, so no real player is touched.
private final class FakePlayer: NSObject {
    private let lock = NSRecursiveLock()
    private var values: [String: NSAppleEventDescriptor] = [:]
    // Told, but not taken over yet.
    private var arriving: [(name: String, value: NSAppleEventDescriptor?)] = []
    private var questions: [String] = []
    private var failures: [String: Int32] = [:]
    // Runs once, just before the named question is answered.
    private var surprise: (question: String, change: () -> Void)?

    private static func code(_ name: String) -> FourCharCode { name.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
    private static func text(_ value: String) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: value) }

    override init() {
        super.init()
        let manager = NSAppleEventManager.shared()
        manager.setEventHandler(self, andSelector: #selector(tell(_:reply:)), forEventClass: Self.code("core"), andEventID: Self.code("getd"))
        manager.setEventHandler(self, andSelector: #selector(change(_:reply:)), forEventClass: Self.code("core"), andEventID: Self.code("setd"))
        manager.setEventHandler(self, andSelector: #selector(command(_:reply:)), forEventClass: Self.code("spfy"), andEventID: Self.code("PlPs"))
    }

    func play(_ song: String, playing: Bool = true, at position: Double = 10) {
        lock.withLock {
            values = ["pPlS": NSAppleEventDescriptor(enumCode: Self.code(playing ? "kPSP" : "kPSp")), "ID  ": Self.text(song), "pnam": Self.text("Song \(song)"),
                      "pArt": Self.text("Artist"), "pAlb": Self.text("Album"), "pDur": NSAppleEventDescriptor(int32: 200_000),
                      "pPos": NSAppleEventDescriptor(double: position), "aUrl": Self.text("https://example.invalid/\(song)"),
                      "pVol": NSAppleEventDescriptor(int32: 50), "pRep": NSAppleEventDescriptor(boolean: false), "pShu": NSAppleEventDescriptor(boolean: false)]
        }
    }

    func forget(_ names: [String]) { lock.withLock { names.forEach { values[$0] = nil } } }
    func fail(_ list: [String: Int32]) { lock.withLock { failures = list } }
    func before(_ question: String, _ change: @escaping () -> Void) { lock.withLock { surprise = (question, change) } }
    func asked(_ name: String) -> Int { lock.withLock { questions.filter { $0 == name }.count } }
    func startCounting() { lock.withLock { questions = [] } }

    private func subject(_ event: NSAppleEventDescriptor) -> String {
        let key = event.paramDescriptor(forKeyword: Self.code("----"))?.forKeyword(Self.code("seld"))?.typeCodeValue ?? 0
        return String(bytes: [24, 16, 8, 0].map { UInt8((key >> $0) & 255) }, encoding: .macOSRoman) ?? ""
    }

    private func refuse(_ error: Int32, _ reply: NSAppleEventDescriptor) {
        reply.setParam(NSAppleEventDescriptor(int32: error), forKeyword: Self.code("errn"))
    }

    @objc private func tell(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        lock.withLock {
            let name = subject(event)
            questions.append(name)
            if let next = surprise, next.question == name {
                surprise = nil
                next.change()
            }
            if let error = failures[name] { return refuse(error, reply) }
            guard let value = values[name] else { return refuse(-1728, reply) }
            reply.setParam(value, forKeyword: Self.code("----"))
        }
    }

    // Like a real player, it needs a moment before it tells the new value.
    @objc private func change(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        lock.withLock { arriving.append((subject(event), event.paramDescriptor(forKeyword: Self.code("data")))) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            self.lock.withLock {
                let next = self.arriving.removeFirst()
                self.values[next.name] = next.value
            }
        }
    }

    @objc private func command(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        lock.withLock { if let error = failures["command"] { refuse(error, reply) } }
    }
}

private final class FakeApp: NSRunningApplication, @unchecked Sendable {
    override var bundleIdentifier: String? { MediaSource.spotify.bundleIdentifier }
}

// Listens without an error, but hears only what the check gives it.
private final class FakeMeter: AudioLevelMeter, @unchecked Sendable {
    let send: @Sendable (BeatAnalyzer.Reading) -> Void
    private(set) var closed = false
    var hasHeard = false
    init(_ send: @escaping @Sendable (BeatAnalyzer.Reading) -> Void) { self.send = send }
    func setAnalyzing(_ enabled: Bool) {}
    func close() { closed = true }
}

private final class Meters: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [FakeMeter] = []
    var list: [FakeMeter] { lock.withLock { all } }
    func open(_ send: @escaping @Sendable (BeatAnalyzer.Reading) -> Void) -> AudioLevelMeter {
        let meter = FakeMeter(send)
        lock.withLock { all.append(meter) }
        return meter
    }
}

private final class Remains { weak var media: MediaModel? }

@MainActor
func checkCore() async throws {
    func wait(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
    let player = FakePlayer()
    let target = PlaybackTarget(source: .spotify, pid: getpid())

    // The next song starts while the details of the last one are read. The two are never mixed.
    var client = PlaybackClient()
    player.play("A")
    player.before("pnam") { player.play("B") }
    let skipped = await client.sample([target]).snapshot
    precondition(skipped?.track.id == "Spotify:B" && skipped?.track.title == "Song B" && skipped?.artworkURL?.lastPathComponent == "B")

    // A player that is busy for a moment keeps its song. One that never answers loses it.
    player.fail(["pPlS": -1712])
    for _ in 0..<3 {
        let busy = await client.sample([target]).snapshot
        precondition(busy?.track.title == "Song B")
    }
    let silent = await client.sample([target]).snapshot
    precondition(silent == nil)
    player.fail([:])
    let back = await client.sample([target]).snapshot
    precondition(back?.track.title == "Song B")
    // A player that quit has no song, however recently it answered.
    player.fail(["pPlS": -600])
    let gone = await client.sample([target]).snapshot
    precondition(gone == nil)
    player.fail([:])

    // The cover and the length can come after the name. A song without a cover is not asked for one forever.
    client = PlaybackClient()
    player.play("C")
    player.forget(["aUrl", "pDur"])
    let early = await client.sample([target]).snapshot
    precondition(early?.hasCover == false && early?.track.duration == 0)
    player.play("C")
    let late = await client.sample([target]).snapshot
    precondition(late?.hasCover == true && late?.track.duration == 200)
    player.play("D")
    player.forget(["aUrl"])
    player.startCounting()
    for _ in 0..<8 { _ = await client.sample([target]) }
    precondition(player.asked("aUrl") == 4 && player.asked("pPlS") == 8)

    // The whole model with the pretend player.
    var open = true
    var media: MediaModel? = MediaModel { $0 == .spotify && open ? getpid() : nil }
    player.play("A")
    media!.start()
    try await wait(0.3)
    precondition(media!.track?.title == "Song A" && media!.options == nil)

    // The Island and the settings window can both show the volume. It is read until the last one closes.
    media!.setOptionsVisible(true, for: "Island")
    media!.setOptionsVisible(true, for: "Settings")
    try await wait(0.3)
    precondition(media!.options?.volume == 50)
    media!.setOptionsVisible(false, for: "Island")
    player.startCounting()
    media!.refresh()
    try await wait(0.3)
    precondition(player.asked("pVol") > 0)
    // One missing answer does not take the volume away.
    player.fail(["pVol": -1712])
    media!.refresh()
    try await wait(0.3)
    precondition(media!.options?.volume == 50)
    player.fail([:])
    media!.setOptionsVisible(false, for: "Settings")
    try await wait(0.1)
    player.startCounting()
    media!.refresh()
    try await wait(0.3)
    precondition(player.asked("pPlS") > 0 && player.asked("pVol") == 0)

    // After a seek the song never jumps back, even if the player still tells its old place.
    player.play("A", at: 10)
    media!.seek(to: 90)
    for _ in 0..<12 {
        try await wait(0.05)
        precondition(abs(media!.position - 90) < 2, "\(media!.position)")
    }

    // A refused command says so for longer than a blink, and the button goes back.
    player.play("A", at: 90)
    player.fail(["command": -1743])
    media!.togglePlayback()
    precondition(media!.track?.isPlaying == false)
    try await wait(0.4)
    precondition(media!.track?.isPlaying == true && media!.connectionMessage?.hasPrefix("Couldn’t control Spotify") == true)
    player.fail([:])

    // The song of a player that quits leaves at once. Without a player nothing is asked, and one that opens is noticed.
    func post(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: FakeApp()])
    }
    open = false
    media!.togglePlayback()
    precondition(media!.track?.isPlaying == true)
    post(NSWorkspace.didTerminateApplicationNotification)
    try await wait(0.3)
    precondition(media!.track == nil)
    open = true
    post(NSWorkspace.didLaunchApplicationNotification)
    try await wait(0.3)
    precondition(media!.track?.title == "Song A")

    // Nothing keeps a stopped model alive.
    media!.stop()
    let remains = Remains()
    remains.media = media
    media = nil
    try await wait(0.5)
    precondition(remains.media == nil)

    // Audio devices start away from the interface. The newest start wins, and an older one closes what it opened.
    let start = AudioStart<Int>()
    let sound = DispatchSemaphore(value: 0), closed = DispatchSemaphore(value: 0)
    var arrived: [Int] = []
    let began = ProcessInfo.processInfo.systemUptime
    start.begin({ sound.wait(); return 1 }, close: { if $0 == 1 { closed.signal() } }, done: { _ in arrived.append(1) })
    precondition(ProcessInfo.processInfo.systemUptime - began < 0.5 && start.running)
    start.cancel()
    precondition(!start.running)
    start.begin({ 2 }, close: { _ in }, done: { if case .success(let device) = $0 { arrived.append(device) } })
    try await wait(0.2)
    precondition(arrived == [2] && !start.running)
    sound.signal()
    try await wait(0.2)
    precondition(arrived == [2] && closed.wait(timeout: .now()) == .success)

    // Pressing Preview again and again, with two displays, stays within three bright flashes a second.
    let views = [GlowView(frame: CGRect(x: 0, y: 0, width: 600, height: 400)), GlowView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))]
    for view in views {
        view.reduceMotion = false
        view.layoutSubtreeIfNeeded()
        view.update(style: "Edges", tint: .orange, companion: .cyan, thickness: 0.3, resting: 0, island: nil)
    }
    var shown: [[Double]] = [[], []]
    for _ in 0..<8 {
        let now = CACurrentMediaTime()
        for (index, view) in views.enumerated() {
            view.preview(brightness: 0.6)
            for light in view.layer?.sublayers ?? [] {
                for key in light.animationKeys() ?? [] {
                    guard let glow = light.animation(forKey: key) as? CAKeyframeAnimation, glow.keyPath == "opacity",
                          let peak = (glow.values as? [Float])?.max() else { continue }
                    if abs(glow.beginTime - now) < 0.1, peak > FlashLimiter.soft { shown[index].append(now) }
                }
            }
        }
        try await wait(0.2)
    }
    for bright in shown {
        precondition(!bright.isEmpty && bright.allSatisfy { first in bright.filter { $0 >= first && $0 < first + 1 }.count <= 3 })
    }

    // Beat Glow has no windows while the display sleeps. At no brightness it cannot be seen here either.
    let before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    UserDefaults.standard.setVolatileDomain(["glowEnabled": true, "glowMotion": "Steady", "glowBrightness": 0.0, "soundEnabled": false],
                                            forName: UserDefaults.argumentDomain)
    func lights() -> Int { NSApp.windows.filter { $0.isVisible && $0.contentView is GlowView }.count }
    do {
        let system = SystemFeatures()
        system.refresh()
        precondition(lights() == NSScreen.screens.count)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        precondition(lights() == 0)
        system.refresh()
        precondition(lights() == 0)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        precondition(lights() == NSScreen.screens.count)
        system.stop()
        precondition(lights() == 0)
    }

    // Without permission macOS sends silence instead of an error. The light then stays on, and the app says why.
    UserDefaults.standard.setVolatileDomain(["glowEnabled": true, "glowMotion": "To the Beat", "glowBrightness": 0.02, "soundEnabled": false],
                                            forName: UserDefaults.argumentDomain)
    let meters = Meters()
    let deaf = SystemFeatures(hearingTime: 0.4) { meters.open($0) }
    func steady() -> Bool {
        let views = NSApp.windows.compactMap { $0.isVisible ? $0.contentView as? GlowView : nil }
        return !views.isEmpty && views.allSatisfy { ($0.layer?.sublayers ?? []).contains { $0.opacity > 0 } }
    }
    deaf.setMediaPlaying(true)
    try await wait(0.2)
    precondition(meters.list.count == 1 && !deaf.glowHearsNothing)
    try await wait(0.5)
    precondition(deaf.glowHearsNothing && steady() && deaf.glowStatus.contains("hears no sound"))
    // It goes out with the music and comes back with it.
    deaf.setMediaPlaying(false)
    precondition(!steady())
    deaf.setMediaPlaying(true)
    precondition(steady())
    // Coming back to the app listens again. The first sound returns the light to the beat, and later silence is only silence.
    NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    try await wait(0.2)
    precondition(meters.list.count == 2 && meters.list[0].closed && deaf.glowHearsNothing && steady())
    meters.list[1].hasHeard = true
    meters.list[1].send(BeatAnalyzer.Reading(level: 0))
    try await wait(0.1)
    precondition(!deaf.glowHearsNothing && !steady())
    deaf.setMediaPlaying(false)
    deaf.setMediaPlaying(true)
    try await wait(0.6)
    precondition(!deaf.glowHearsNothing && !steady())
    deaf.stop()
    UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain)

    // Ten silent seconds are a long silence. It begins once, ends with the first sound, and short gaps do not count.
    var spell = SilentSpell()
    precondition(spell.hear(false, at: 0) == nil && spell.hear(false, at: 9.9) == nil && spell.hear(true, at: 9.95) == nil && spell.hear(false, at: 11) == nil)
    precondition(spell.hear(false, at: 20.9) == nil && spell.hear(false, at: 21) == true && spell.long && spell.hear(false, at: 40) == nil)
    precondition(spell.hear(true, at: 41) == false && !spell.long && spell.hear(true, at: 42) == nil)
    var listener = BeatAnalyzer(sampleRate: 48_000)
    let still = [Float](repeating: 0, count: 4096)
    let tone: [Float] = (0..<4096).map { (index: Int) -> Float in index % 218 < 109 ? 0.02 : -0.02 }
    _ = listener.process(still, frames: 4096, channels: 1, at: 1)
    precondition(!listener.hears && !listener.heardAnything)
    _ = listener.process(tone, frames: 4096, channels: 1, at: 1.085)
    precondition(listener.hears && listener.heardAnything)

    // Every output gets a picture that this version of macOS has, in any language.
    let builtIn = kAudioDeviceTransportTypeBuiltIn, usb = kAudioDeviceTransportTypeUSB
    let outputs: [(name: String, transport: UInt32?, icon: String)] = [
        ("MacBook Pro Speakers", builtIn, "laptopcomputer"), ("Haut-parleurs MacBook Air", builtIn, "laptopcomputer"), ("iMac Speakers", builtIn, "desktopcomputer"),
        ("Mac mini-Lautsprecher", builtIn, "macmini.fill"), ("Mac Studio Speakers", builtIn, "macstudio.fill"), ("Mac Pro-Lautsprecher", builtIn, "macpro.gen3.fill"),
        ("LG TV", kAudioDeviceTransportTypeHDMI, "display"), ("Studio Display Speakers", usb, "display"), ("Scarlett 2i2", usb, "hifispeaker.fill"),
        ("Living Room", kAudioDeviceTransportTypeAirPlay, "airplayaudio"), ("JBL Flip 6", kAudioDeviceTransportTypeBluetooth, "hifispeaker.fill"),
        ("Multi-Output Device", kAudioDeviceTransportTypeAggregate, "hifispeaker.2.fill"), ("BlackHole 2ch", kAudioDeviceTransportTypeVirtual, "waveform"),
        ("System Output", nil, "hifispeaker.fill")
    ]
    for output in outputs { precondition(Headphones.icon(transport: output.transport, name: output.name) == output.icon, output.name) }
    precondition(Headphones.icon("Max’s AirPods") == "airpods.gen3" && Headphones.icon("Max’s AirPods Pro") == "airpodspro" && Headphones.icon("AirPods Max") == "airpodsmax")
    precondition(!Headphones.matches(name: "Wi-Fi Audio", source: nil, terminal: nil, wireless: false))
    let icons = outputs.map(\.icon) + ["airpods.gen3", "airpodspro", "airpodsmax", "headphones"]
    precondition(icons.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    print("Song changes while reading, busy and closed players, late covers, two viewers, seeking, refused commands, audio start, flash limit of previews, sleeping displays, missing sound permission and output pictures checks passed.")
}
