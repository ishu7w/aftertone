import AppKit
import CoreAudio
import os

@MainActor
final class SystemFeatures: ObservableObject {
    private static let spotifyRouteLog = Logger(subsystem: "io.github.ishu7w.Aftertone", category: "SpotifyEQ")
    @Published private(set) var glowStatus = ""
    // Music plays, but macOS lets no sound through to Beat Glow.
    @Published private(set) var glowHearsNothing = false
    @Published private(set) var keyStatus = ""
    @Published private(set) var outputName = "System Output"
    @Published private(set) var outputIcon = "laptopcomputer"
    @Published private(set) var usingHeadphones = false

    @Published private(set) var soundStatus = "Uses the equalizer in Music."
    @Published private(set) var spotifyEQStatus = ""

    private let defaults = UserDefaults.standard
    private var glowWindows: [NSWindow] = []
    private var glowViews: [GlowView] = []
    private var previewEnd = 0.0
    private var previewTask: Task<Void, Never>?
    private var rimIsland: CGSize?
    private var meter: AudioLevelMeter?
    private var outputLatency = 0.0
    private let meterStart = AudioStart<AudioLevelMeter>()
    private var meterStartupNotice: Task<Void, Never>?
    private var meterStartupDelayed = false
    private var meterError: String?
    private let openMeter: (@escaping @Sendable (BeatAnalyzer.Reading) -> Void) throws -> AudioLevelMeter
    private let hearingTime: Double
    private var hearingTask: Task<Void, Never>?
    private var hasHeardMusic = false
    private var mediaPlaying: Bool?
    private var outputBusy = false
    private var quietTask: Task<Void, Never>?
    private var refreshWaiting = false
    private var keyAccess: (granted: Bool, asked: Double)?
    private let equalizer = MusicEqualizer()
    private var equalizerUpdate: Task<Void, Never>?
    private var macObservers: [NSObjectProtocol] = []
    private var lastEQSettings: EqualizerSettings?
    private var spotifyEqualizer: SpotifyEqualizerRoute?
    private let spotifyStart = AudioStart<SpotifyEqualizerRoute>()
    private var spotifyWatchdog: Timer?
    private var spotifyRouteFailure: String?
    private var spotifyPlaying: Bool?
    private var spotifyProcess: pid_t?
    private var spotifyBands: [Double]?
    private var spotifyStartedAt = 0.0
    private var spotifyRetries = 0
    private var keyboardLocal: Any?
    private var keyboardGlobal: Any?
    private var keyBuddyWindow: NSWindow?
    private var keyBuddyHide: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var restartListener: AudioObjectPropertyListenerBlock?
    private var sourceListener: AudioObjectPropertyListenerBlock?
    private var observedOutput = AudioObjectID(kAudioObjectUnknown)
    private var locked = false
    private var displayAsleep = false
    private static let defaultTint = NSColor(srgbRed: 0.32, green: 0.77, blue: 1, alpha: 1)
    private var artworkTint = SystemFeatures.defaultTint
    private var artworkCompanion = SystemFeatures.defaultTint.neighbor
    private lazy var keySamples = KeyboardSamples()

    // The checks bring their own listener.
    init(hearingTime: Double = 5, openMeter: @escaping (@escaping @Sendable (BeatAnalyzer.Reading) -> Void) throws -> AudioLevelMeter = SystemFeatures.systemMeter) {
        self.hearingTime = hearingTime
        self.openMeter = openMeter
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.resetGlowWindows() }
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.keyAccess = nil
                self?.meterError = nil
                self?.refresh()
                self?.listenAgain()
                if self?.soundStatus.hasPrefix("Connect Music") == true { self?.updateEqualizer(force: true) }
            }
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon() }
        }
        let mac = NSWorkspace.shared.notificationCenter
        macObservers.append(mac.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if application?.bundleIdentifier == "com.apple.Music" {
                Task { @MainActor in self?.updateEqualizer(force: true) }
            } else if application?.bundleIdentifier == "com.spotify.client" {
                Task { @MainActor in self?.updateSpotifyEqualizer() }
            }
        })
        macObservers.append(mac.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if application?.bundleIdentifier == "com.spotify.client" {
                Task { @MainActor in self?.updateSpotifyEqualizer() }
            }
        })
        // Permission for sound is given in System Settings, so leaving it is the moment to try again.
        macObservers.append(mac.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if application?.bundleIdentifier == "com.apple.systempreferences" {
                MainActor.assumeIsolated { self?.listenAgain() }
            }
        })
        // Nobody sees the light on a sleeping display, so it stops listening as well.
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            macObservers.append(mac.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.displayAsleep != asleep else { return }
                    self.displayAsleep = asleep
                    self.refresh()
                }
            })
        }
        // Reduce Motion counts from the next beat on.
        macObservers.append(mac.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.renderGlow() } })
        outputListener = { [weak self] _, _ in Task { @MainActor in self?.outputChanged() } }
        restartListener = { [weak self] _, _ in Task { @MainActor in self?.audioRestarted() } }
        sourceListener = { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                let busy = self.outputBusy
                self.readOutput()
                if self.outputBusy != busy, self.mediaPlaying == nil { self.refresh() }
            }
        }
        listen()
        readOutput()
    }

    deinit {
        for observer in [screenObserver, activationObserver, defaultsObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        macObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        spotifyWatchdog?.invalidate()
        equalizerUpdate?.cancel()
        if let keyboardLocal { NSEvent.removeMonitor(keyboardLocal) }
        if let keyboardGlobal { NSEvent.removeMonitor(keyboardGlobal) }
        for (address, listener) in [(Self.defaultOutputAddress, outputListener), (Self.restartAddress, restartListener)] {
            var address = address
            if let listener { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener) }
        }
        if let sourceListener, observedOutput != kAudioObjectUnknown {
            for address in Self.watchedAddresses {
                var address = address
                AudioObjectRemovePropertyListenerBlock(observedOutput, &address, .main, sourceListener)
            }
        }
        previewTask?.cancel()
    }

    private func listen() {
        for (address, listener) in [(Self.defaultOutputAddress, outputListener), (Self.restartAddress, restartListener)] {
            var address = address
            guard let listener else { continue }
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
        // Listening to the music is no reason to keep the Mac awake.
        var sleeping = Self.defaultOutputAddress
        sleeping.mSelector = kAudioHardwarePropertySleepingIsAllowed
        var allowed: UInt32 = 1
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &sleeping, 0, nil, UInt32(MemoryLayout<UInt32>.size), &allowed)
    }

    // A new audio service knows nothing of the old one's listeners, settings and devices.
    private func audioRestarted() {
        meterStart.cancel()
        endMeterNotice()
        closeMeter()
        listen()
        watchOutput(AudioObjectID(kAudioObjectUnknown))
        outputChanged()
    }

    // A new output is worth another try after an error.
    private func outputChanged() {
        readOutput()
        closeSpotifyRoute()
        spotifyRouteFailure = nil
        meterError = nil
        refresh()
    }

    func setLocked(_ locked: Bool) {
        guard self.locked != locked else { return }
        self.locked = locked
        if defaults.bool(forKey: locked ? "lockSound" : "unlockSound") { previewLockSound(unlock: !locked) }
        refresh()
    }

    private var glowEnabledForSession: Bool {
        if displayAsleep { return false }
        if locked { return defaults.bool(forKey: "glowOnLock") && mediaPlaying == true }
        return defaults.bool(forKey: "glowEnabled")
    }

    // Dragging a slider or typing a note changes settings many times a second. One update covers them all.
    private func refreshSoon() {
        guard !refreshWaiting else { return }
        refreshWaiting = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            self?.refreshWaiting = false
            self?.refresh()
        }
    }

    // Without a known player, any sound from this Mac counts.
    private var wantsSound: Bool { mediaPlaying ?? outputBusy }

    // Listening costs power and keeps the Mac awake, so it ends soon after the music does.
    private func endListeningSoon() {
        guard meter != nil, quietTask == nil else { return }
        quietTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.quietTask = nil
            if !self.wantsSound { self.closeMeter() }
        }
    }

    private func closeMeter() {
        quietTask?.cancel()
        quietTask = nil
        hearingTask?.cancel()
        hearingTask = nil
        meter?.close()
        meter = nil
    }

    // Without permission macOS reports no error. It sends pure silence, so music that plays unheard is the only sign.
    private func checkHearing() {
        hearingTask?.cancel()
        hearingTask = nil
        guard meter != nil, mediaPlaying == true, !hasHeardMusic else { return }
        hearingTask = Task { [weak self, hearingTime] in
            try? await Task.sleep(for: .seconds(hearingTime))
            guard !Task.isCancelled, let self else { return }
            self.hearingTask = nil
            guard let meter = self.meter, !meter.hasHeard, !self.glowHearsNothing else { return }
            self.glowHearsNothing = true
            self.refresh()
        }
    }

    private func listenAgain() {
        guard glowHearsNothing, !meterStart.running else { return }
        closeMeter()
        refresh()
    }

    func refresh() {
        updateKeyboard()
        updateEqualizer()
        updateSpotifyEqualizer()
        let enabled = defaults.bool(forKey: "glowEnabled")
        let visible = glowEnabledForSession
        let isPreview = previewEnd > ProcessInfo.processInfo.systemUptime
        let reactive = defaults.string(forKey: "glowMotion") != "Steady"
        if visible && reactive {
            if #available(macOS 14.2, *) {
                if !wantsSound {
                    endListeningSoon()
                } else {
                    quietTask?.cancel()
                    quietTask = nil
                    if meter == nil && meterError == nil && !meterStart.running { startGlowMeter() }
                }
            } else {
                meterError = "Audio response requires macOS 14.2 or later."
            }
        } else {
            closeMeter()
            meterError = nil
        }
        let status: String
        if !enabled && !visible { status = "" }
        else if let meterError { status = "Steady glow · \(meterError)" }
        else if reactive && glowHearsNothing { status = "The light stays steady because Aftertone hears no sound from this Mac." }
        else if reactive && meterStart.running {
            status = meterStartupDelayed ? "Steady glow · Still waiting for system audio." : "Connecting to system audio…"
        }
        else if reactive { status = "Reacts to system audio when macOS grants audio access." }
        else { status = "Steady glow" }
        if glowStatus != status { glowStatus = status }

        if visible || isPreview {
            let level: NSWindow.Level = locked ? .screenSaver : .statusBar
            if glowWindows.isEmpty { createGlowWindows(level: level) }
            glowWindows.forEach { if $0.level != level { $0.level = level } }
            renderGlow()
        } else {
            closeGlowWindows()
        }
    }

    nonisolated private static func systemMeter(_ onReading: @escaping @Sendable (BeatAnalyzer.Reading) -> Void) throws -> AudioLevelMeter {
        guard #available(macOS 14.2, *) else { throw CocoaError(.featureUnsupported) }
        return try SystemAudioMeter(onReading: onReading)
    }

    @available(macOS 14.2, *)
    private func startGlowMeter() {
        meterStartupNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.meterStartupDelayed = true
            self.refresh()
        }
        meterStart.begin({ [weak self, openMeter] in
            try openMeter { reading in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.light(reading) } }
            }
        }, close: { $0.close() }, done: { [weak self] result in
            guard let self else { return }
            self.endMeterNotice()
            if self.glowEnabledForSession, self.wantsSound, self.defaults.string(forKey: "glowMotion") != "Steady" {
                switch result {
                case .success(let meter):
                    meter.setAnalyzing(self.mediaPlaying != false)
                    self.meter = meter
                    self.checkHearing()
                case .failure(let error): self.meterError = error.localizedDescription
                }
            } else if case .success(let meter) = result {
                meter.close()
            }
            self.refresh()
        })
    }

    private func endMeterNotice() {
        meterStartupNotice?.cancel()
        meterStartupNotice = nil
        meterStartupDelayed = false
    }

    func previewGlow() {
        previewEnd = ProcessInfo.processInfo.systemUptime + 2
        refresh()
        let brightness = max(0.42, setting("glowBrightness", fallback: 0.6))
        glowViews.forEach { $0.preview(brightness: brightness) }
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.05))
            guard !Task.isCancelled, let self else { return }
            self.previewEnd = 0
            self.refresh()
        }
    }

    private func light(_ reading: BeatAnalyzer.Reading) {
        guard meter != nil, glowEnabledForSession, mediaPlaying != false,
              previewEnd <= ProcessInfo.processInfo.systemUptime else { return }
        if !hasHeardMusic, meter?.hasHeard == true {
            hasHeardMusic = true
            if glowHearsNothing {
                glowHearsNothing = false
                refresh()
            }
        }
        let brightness = setting("glowBrightness", fallback: 0.6)
        // The beat is known before it is heard. Finding and drawing it takes about 25 ms of that time.
        let delay = max(0, outputLatency - 0.025)
        for view in glowViews {
            reading.beats.forEach { view.flash($0, brightness: brightness, after: delay) }
            if let level = reading.level { view.follow(level, brightness: brightness) }
        }
    }

    func setMediaPlaying(_ playing: Bool?) {
        guard mediaPlaying != playing else { return }
        mediaPlaying = playing
        meter?.setAnalyzing(playing != false)
        if playing == false { glowViews.forEach { $0.follow(0, brightness: 0) } }
        if locked || (defaults.bool(forKey: "glowEnabled") && defaults.string(forKey: "glowMotion") != "Steady") {
            refresh()
        }
        checkHearing()
    }

    func setArtwork(_ image: NSImage?) {
        if let palette = albumPalette(image) {
            artworkTint = palette.primary.asLight()
            artworkCompanion = palette.companion.asLight()
        } else {
            // A cover is often missing for a moment between songs. Keep the light steady until the next one.
            guard mediaPlaying != true else { return }
            artworkTint = Self.defaultTint
            artworkCompanion = Self.defaultTint.neighbor
        }
        if !glowViews.isEmpty { renderGlow() }
    }

    func requestKeyAccess() {
        _ = CGRequestListenEventAccess()
        keyAccess = nil
        updateKeyboard()
    }

    func previewLockSound(unlock: Bool) {
        keySamples.play(style: unlock ? "Office" : "Retro", variant: unlock ? 1 : 0)
        if unlock {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.085) { [weak self] in
                self?.keySamples.play(style: "Office", variant: 2)
            }
        }
    }

    func retryEqualizer() { updateEqualizer(force: true) }

    func retrySpotifyEqualizer() {
        spotifyRetries = 0
        closeSpotifyRoute()
        spotifyRouteFailure = nil
        updateSpotifyEqualizer()
    }

    private var quitting = false

    func restoreMusicBeforeQuit() async {
        quitting = true
        equalizerUpdate?.cancel()
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first?.processIdentifier
        soundStatus = await equalizer.apply(EqualizerSettings(enabled: false, bands: []), to: pid)
    }

    func stop() {
        // Spotify gets its own output back before the app leaves.
        spotifyEqualizer?.stop()
        closeSpotifyRoute()
        meterStart.cancel()
        endMeterNotice()
        previewTask?.cancel()
        closeMeter()
        closeGlowWindows()
    }

    func setSpotifyPlaying(_ playing: Bool?) {
        guard spotifyPlaying != playing else { return }
        spotifyPlaying = playing
        // The next song is worth another try after an error.
        if playing == true {
            spotifyRouteFailure = nil
            spotifyRetries = 0
        }
        updateSpotifyEqualizer()
    }

    private func updateSpotifyEqualizer() {
        let enabled = defaults.bool(forKey: "soundEnabled") && defaults.bool(forKey: "spotifyEQEnabled")
        guard enabled else {
            closeSpotifyRoute()
            spotifyRouteFailure = nil
            setSpotifyStatus(defaults.bool(forKey: "spotifyEQEnabled") ? "Turn on Equalizer above to use this." : "")
            return
        }
        guard #available(macOS 14.2, *) else {
            setSpotifyStatus("Spotify equalization requires macOS 14.2 or later.")
            return
        }
        if let spotifyRouteFailure {
            setSpotifyStatus(spotifyRouteFailure)
            return
        }
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first?.processIdentifier else {
            closeSpotifyRoute()
            setSpotifyStatus("Open Spotify to use its equalizer.")
            return
        }
        guard spotifyPlaying == true else {
            closeSpotifyRoute()
            setSpotifyStatus("Play a song in Spotify to start its equalizer.")
            return
        }
        let bands = (0..<5).map { defaults.double(forKey: "eqBand\($0)") }
        if pid != spotifyProcess { closeSpotifyRoute() }
        if let spotifyEqualizer {
            if bands != spotifyBands {
                spotifyEqualizer.configure(bands)
                spotifyBands = bands
            }
            return
        }
        guard !spotifyStart.running else { return }
        spotifyProcess = pid
        setSpotifyStatus("Play Spotify and allow system audio access.")
        spotifyStart.begin({ try SpotifyEqualizer(pid: pid, bands: bands) }, close: { $0.stop() }, done: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let route):
                self.spotifyEqualizer = route
                self.spotifyBands = bands
                self.spotifyStartedAt = ProcessInfo.processInfo.systemUptime
                let watchdog = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.checkSpotifyRoute() }
                }
                RunLoop.main.add(watchdog, forMode: .common)
                self.spotifyWatchdog = watchdog
                // The levels may have moved in the meantime.
                self.updateSpotifyEqualizer()
            case .failure(SpotifyEqualizer.Error.unavailable):
                self.setSpotifyStatus(self.spotifyRetries < 3 ? "Waiting for Spotify’s audio stream." : "Play a song in Spotify, then retry.")
                self.retrySpotifySoon()
            case .failure(let error):
                self.stopSpotifyAfterFailure(error.localizedDescription)
            }
        })
    }

    private func retrySpotifySoon() {
        guard spotifyRetries < 3 else { return }
        spotifyRetries += 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.updateSpotifyEqualizer()
        }
    }

    @available(macOS 14.2, *)
    private func checkSpotifyRoute() {
        guard let spotifyEqualizer else { return }
        do {
            if try spotifyEqualizer.updateRoute() {
                setSpotifyStatus("Equalizer active in Spotify.")
            } else if ProcessInfo.processInfo.systemUptime - spotifyStartedAt > 22 {
                stopSpotifyAfterFailure("No Spotify audio received. Play a song, check macOS audio access, then retry.")
            }
        } catch SpotifyEqualizer.Error.suspended {
            closeSpotifyRoute()
            setSpotifyStatus("Spotify returned to its normal audio output.")
            retrySpotifySoon()
        } catch {
            stopSpotifyAfterFailure(error.localizedDescription)
        }
    }

    private func setSpotifyStatus(_ status: String) {
        guard spotifyEQStatus != status else { return }
        spotifyEQStatus = status
        if !status.isEmpty {
            Self.spotifyRouteLog.notice("\(status, privacy: .public)")
        }
    }

    private func stopSpotifyAfterFailure(_ message: String) {
        closeSpotifyRoute()
        spotifyRouteFailure = message
        setSpotifyStatus(message)
    }

    // Closing an audio device can take a while, so it happens away from the interface.
    private func closeSpotifyRoute() {
        spotifyStart.cancel()
        spotifyWatchdog?.invalidate()
        spotifyWatchdog = nil
        if let spotifyEqualizer { DispatchQueue.global(qos: .userInitiated).async { spotifyEqualizer.stop() } }
        spotifyEqualizer = nil
        spotifyProcess = nil
        spotifyBands = nil
    }

    private func updateEqualizer(force: Bool = false) {
        guard !quitting else { return }
        let settings = EqualizerSettings(enabled: defaults.bool(forKey: "soundEnabled"),
                                         bands: (0..<5).map { defaults.double(forKey: "eqBand\($0)") })
        guard force || settings != lastEQSettings else { return }
        lastEQSettings = settings
        equalizerUpdate?.cancel()
        let process = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first
        let pid = process?.processIdentifier
        equalizerUpdate = Task { [weak self, equalizer] in
            do { try await Task.sleep(nanoseconds: 200_000_000) }
            catch { return }
            let status = await equalizer.apply(settings, to: pid)
            guard !Task.isCancelled, let self, self.soundStatus != status else { return }
            self.soundStatus = status
        }
    }

    func previewKey() {
        keySamples.play(style: defaults.string(forKey: "keyStyle") ?? "Office", variant: 0)
    }

    // Asking macOS takes about 20 ms. A refusal can change in System Settings, so it is asked again now and then.
    private func canReadKeys() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let keyAccess, keyAccess.granted || now - keyAccess.asked < 3 { return keyAccess.granted }
        let granted = CGPreflightListenEventAccess()
        keyAccess = (granted, now)
        return granted
    }

    private func updateKeyboard() {
        let enabled = !locked && (defaults.bool(forKey: "keysEnabled") || defaults.bool(forKey: "keyBuddy"))
        if !defaults.bool(forKey: "keyBuddy") { keyBuddyWindow?.orderOut(nil) }
        let allowed = enabled && canReadKeys()
        if enabled && keyboardLocal == nil {
            keyboardLocal = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if !event.isARepeat && event.modifierFlags.intersection([.command, .control]).isEmpty {
                    self?.playKeystroke()
                }
                return event
            }
        } else if !enabled, let keyboardLocal {
            NSEvent.removeMonitor(keyboardLocal)
            self.keyboardLocal = nil
        }
        if enabled && allowed && keyboardGlobal == nil {
            keyboardGlobal = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard !event.isARepeat && event.modifierFlags.intersection([.command, .control]).isEmpty else { return }
                Task { @MainActor in self?.playKeystroke() }
            }
        } else if (!enabled || !allowed), let keyboardGlobal {
            NSEvent.removeMonitor(keyboardGlobal)
            self.keyboardGlobal = nil
        }
        let status = !enabled ? "" : keyboardGlobal == nil ? "Allow Input Monitoring to use Keys in other apps." : "Keys are active."
        if keyStatus != status { keyStatus = status }
    }

    private func playKeystroke() {
        guard !locked else { return }
        if defaults.bool(forKey: "keysEnabled") {
            keySamples.play(style: defaults.string(forKey: "keyStyle") ?? "Office", variant: Int.random(in: 0..<4))
        }
        if defaults.bool(forKey: "keyBuddy") { flashKeyBuddy() }
    }

    private func flashKeyBuddy() {
        guard !locked, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let frame = CGRect(x: screen.visibleFrame.maxX - 88, y: screen.visibleFrame.minY + 20, width: 62, height: 54)
        if keyBuddyWindow == nil {
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.hasShadow = true
            window.backgroundColor = .clear
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.level = .floating
            let keycap = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
            keycap.material = .hudWindow
            keycap.state = .active
            keycap.blendingMode = .behindWindow
            keycap.wantsLayer = true
            keycap.layer?.cornerRadius = 13
            keycap.layer?.masksToBounds = true
            keycap.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
            keycap.layer?.borderWidth = 1
            let face = NSTextField(labelWithString: "⌨")
            face.textColor = .white
            face.font = .systemFont(ofSize: 24, weight: .semibold)
            face.alignment = .center
            face.frame = CGRect(x: 0, y: 10, width: 62, height: 32)
            face.setAccessibilityLabel("Typing buddy")
            keycap.addSubview(face)
            window.contentView = keycap
            keyBuddyWindow = window
        }
        guard let window = keyBuddyWindow else { return }
        if window.frame != frame { window.setFrame(frame, display: false) }
        if !window.isVisible {
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        window.animator().alphaValue = 1
        keyBuddyHide?.cancel()
        let hide = DispatchWorkItem { [weak window] in
            NSAnimationContext.runAnimationGroup({ _ in window?.animator().alphaValue = 0 }, completionHandler: {
                // Another key may have brought it back.
                MainActor.assumeIsolated { if window?.alphaValue == 0 { window?.orderOut(nil) } }
            })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: hide)
        keyBuddyHide = hide
    }

    func restoreLockedGlow() {
        if locked && glowEnabledForSession { glowWindows.forEach { $0.orderFrontRegardless() } }
    }

    private func createGlowWindows(level: NSWindow.Level) {
        for screen in NSScreen.screens {
            let view = GlowView(frame: CGRect(origin: .zero, size: screen.frame.size))
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                view.physicalNotch = CGSize(width: max(0, right.minX - left.maxX), height: screen.safeAreaInsets.top)
            }
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
            window.setFrame(screen.frame, display: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.canBecomeVisibleWithoutLogin = true
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.level = level
            window.contentView = view
            window.orderFrontRegardless()
            glowWindows.append(window)
            glowViews.append(view)
        }
    }

    func setRimIsland(_ size: CGSize?) {
        guard rimIsland != size else { return }
        rimIsland = size
        if !glowViews.isEmpty { renderGlow() }
    }

    private func closeGlowWindows() {
        glowWindows.forEach { $0.close() }
        glowWindows.removeAll()
        glowViews.removeAll()
    }

    private func resetGlowWindows() {
        closeGlowWindows()
        refresh()
    }

    private func renderGlow() {
        let brightness = setting("glowBrightness", fallback: 0.6)
        let reactive = defaults.string(forKey: "glowMotion") != "Steady"
        // Between beats the light is off. Without audio access it stays on at a steady level.
        let resting: CGFloat
        if !glowEnabledForSession { resting = 0 }
        else if reactive, !wantsSound || (!glowHearsNothing && (meter != nil || (meterStart.running && !meterStartupDelayed))) { resting = 0 }
        else { resting = brightness * 0.68 }
        let own = defaults.string(forKey: "glowColors") == "My Own"
        let tint = own ? NSColor(hue: setting("glowHue", fallback: 0.52), saturation: 0.68, brightness: 1, alpha: 1).inRGB : artworkTint
        for view in glowViews {
            view.update(style: defaults.string(forKey: "glowStyle") ?? "Edges", tint: tint,
                        companion: own ? tint.neighbor : artworkCompanion,
                        thickness: setting("glowThickness", fallback: 0.35), resting: resting, island: rimIsland)
        }
    }

    private func setting(_ key: String, fallback: Double) -> CGFloat {
        guard defaults.object(forKey: key) != nil else { return fallback }
        return max(0, min(1, defaults.double(forKey: key)))
    }

    nonisolated private static var defaultOutputAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
              mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static var restartAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioHardwarePropertyServiceRestarted, mScope: kAudioObjectPropertyScopeGlobal,
              mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static var outputSourceAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput,
              mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static var outputBusyAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal,
              mElement: kAudioObjectPropertyElementMain)
    }

    // The delay of an output depends on its sample rate, which changes when headphones start a call.
    nonisolated private static var watchedAddresses: [AudioObjectPropertyAddress] {
        let rate = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        return [outputSourceAddress, outputBusyAddress, rate]
    }

    struct AudioOutput: Identifiable {
        let id: AudioObjectID
        let name: String
        let icon: String
        let selected: Bool
    }

    func audioOutputs() -> [AudioOutput] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioObjectID>.stride else { return [] }
        var devices = [AudioObjectID](repeating: kAudioObjectUnknown,
                                     count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        let status = devices.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let storage = buffer.baseAddress else { return kAudioHardwareBadPropertySizeError }
            return AudioObjectGetPropertyData(system, &address, 0, nil, &size, storage)
        }
        guard status == noErr else { return [] }
        let current = defaultOutput()
        address.mSelector = kAudioDevicePropertyStreams
        address.mScope = kAudioDevicePropertyScopeOutput
        return devices.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride).compactMap { device in
            var streamBytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &streamBytes) == noErr,
                  streamBytes > 0, let name = audioName(device) else { return nil }
            return AudioOutput(id: device, name: name, icon: Headphones.icon(of: device, name: name), selected: device == current)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    func selectAudioOutput(_ id: AudioObjectID) -> Bool {
        guard let output = audioOutputs().first(where: { $0.id == id }) else { return false }
        if output.selected { return true }
        var address = Self.defaultOutputAddress
        var device = id
        guard AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         UInt32(MemoryLayout<AudioObjectID>.size), &device) == noErr else { return false }
        readOutput()
        return true
    }

    private func defaultOutput() -> AudioObjectID {
        var address = Self.defaultOutputAddress
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return kAudioObjectUnknown
        }
        return device
    }

    private func audioName(_ device: AudioObjectID) -> String? {
        var address = Self.defaultOutputAddress
        address.mSelector = kAudioObjectPropertyName
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var name: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private func watchOutput(_ device: AudioObjectID) {
        guard let sourceListener, device != observedOutput else { return }
        for address in Self.watchedAddresses {
            var address = address
            if observedOutput != kAudioObjectUnknown {
                AudioObjectRemovePropertyListenerBlock(observedOutput, &address, .main, sourceListener)
            }
            if device != kAudioObjectUnknown, AudioObjectHasProperty(device, &address) {
                AudioObjectAddPropertyListenerBlock(device, &address, .main, sourceListener)
            }
        }
        observedOutput = device
    }

    private func readOutput() {
        let device = defaultOutput()
        watchOutput(device)
        outputBusy = isBusy(device)
        let name = audioName(device) ?? "System Output"
        let headphones = device != kAudioObjectUnknown && Headphones.matches(device, name: name)
        if outputName != name { outputName = name }
        if usingHeadphones != headphones { usingHeadphones = headphones }
        let icon = Headphones.icon(of: device, name: name)
        if outputIcon != icon { outputIcon = icon }
        outputLatency = device == kAudioObjectUnknown ? 0 : outputDelay(of: device)
    }

    private func isBusy(_ device: AudioObjectID) -> Bool {
        guard device != kAudioObjectUnknown else { return false }
        var address = Self.outputBusyAddress
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }
}
