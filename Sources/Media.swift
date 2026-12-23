import AppKit
import Combine
import CoreServices
import ImageIO
import UniformTypeIdentifiers

enum MediaSource: String, CaseIterable, Sendable {
    case spotify = "Spotify"
    case music = "Music"
    case chrome = "Chrome"
    case safari = "Safari"

    var bundleIdentifier: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        case .chrome: return "com.google.Chrome"
        case .safari: return "com.apple.Safari"
        }
    }

    var isBrowser: Bool { self == .chrome || self == .safari }

    var eventSuite: String {
        switch self {
        case .spotify: return "spfy"
        case .music: return "hook"
        case .chrome: return "CrSu"
        case .safari: return "sfri"
        }
    }

    // Posted by the player itself when the song or playback state changes.
    var changeSignal: String? {
        switch self {
        case .spotify: return "com.spotify.client.PlaybackStateChanged"
        case .music: return "com.apple.Music.playerInfo"
        case .chrome, .safari: return nil
        }
    }

    var browserEvent: String { self == .chrome ? "ExJa" : "dojs" }
}

struct MediaTrack: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    var position: Double
    let isPlaying: Bool
    let source: MediaSource

    func with(playing: Bool, at position: Double) -> MediaTrack {
        MediaTrack(id: id, title: title, artist: artist, album: album, duration: duration,
                   position: position, isPlaying: playing, source: source)
    }

    // Position moves constantly. Everything else changing means the interface should too.
    func matches(_ other: MediaTrack?) -> Bool {
        guard var other else { return false }
        other.position = position
        return self == other
    }
}

struct LyricLine: Equatable, Identifiable, Sendable, Codable {
    let time: Double
    let text: String
    let id: Int
    var wordOffsets: [Double] = []
}

struct SeekState {
    private(set) var revision = 0
    private var pending: (trackID: String, position: Double)?

    mutating func begin(trackID: String, position: Double) {
        revision += 1
        pending = (trackID, position)
    }

    func position(for id: String) -> Double? {
        pending?.trackID == id ? pending?.position : nil
    }

    mutating func finish(_ token: Int) -> Bool {
        guard token == revision, pending != nil else { return false }
        invalidate()
        return true
    }

    mutating func invalidate() {
        revision += 1
        pending = nil
    }
}

// A play or pause shows at once. Until the player has followed, its old answers do not count.
struct PlayChange {
    private var waiting: (trackID: String, playing: Bool, until: Double)?

    mutating func begin(trackID: String, playing: Bool, at now: Double) { waiting = (trackID, playing, now + 1.2) }
    mutating func cancel() { waiting = nil }

    // How long to wait before asking again, or nil when the answer counts.
    mutating func patience(for answer: MediaTrack?, at now: Double) -> Double? {
        guard let waiting, let answer, answer.id == waiting.trackID, answer.isPlaying != waiting.playing, now < waiting.until else {
            waiting = nil
            return nil
        }
        return waiting.until - now
    }
}

@MainActor
final class MediaModel: ObservableObject {
    static let idleMessage = "Play a song in Spotify or Music."
    static let searchingLyricsMessage = "Looking for lyrics…"
    static let missingLyricsMessage = "No lyrics for this song"
    static let untimedLyricsMessage = "This song's lyrics aren't timed"
    static let failedLyricsMessage = "Lyrics couldn’t load. Aftertone keeps trying."
    static let missedLyricsMessage = "Lyrics couldn’t load. Check your connection, then try again."
    @Published private(set) var track: MediaTrack?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics: [LyricLine] = [] {
        didSet {
            if lyrics != oldValue { score = preparedScore ?? LyricScore(lyrics, duration: track?.duration ?? 0) }
            preparedScore = nil
        }
    }
    private var preparedScore: LyricScore?
    private(set) var score = LyricScore()
    @Published private(set) var connectionMessage: String?
    @Published private(set) var access: PlayerAccess?
    @Published private(set) var lyricsMessage: String?
    @Published private(set) var browserMessage: String?
    @Published private(set) var options: PlayerOptions?
    // Changes only when playback jumps, so views do not redraw for every reading.
    @Published private(set) var clockRevision = 0
    @Published private(set) var songTiming = 0.0

    let shortcuts = PlaybackShortcuts()
    private let playback = PlaybackClient()
    private var pollingTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var lyricsEnabled = false
    private var browserEnabled = false
    private var optionViewers: Set<String> = []
    private var optionsVisible: Bool { !optionViewers.isEmpty }
    private var optionChanges = OptionChanges()
    private var pendingVolume: Int?
    private var volumeTask: Task<Void, Never>?
    private var signalTask: Task<Void, Never>?
    private lazy var signals = PlayerSignals(names: MediaSource.allCases.compactMap(\.changeSignal)) { [weak self] in
        self?.playerChanged()
    }
    private var sampleTime = ProcessInfo.processInfo.systemUptime
    private var clock = PlaybackClock()
    private var refreshRevision = 0
    private var seek = SeekState()
    private var playChange = PlayChange()
    private var displayAsleep = false
    private var macObservers: [NSObjectProtocol] = []
    private let process: (MediaSource) -> pid_t?
    private let lyricStore = LyricStore()
    private var lyricCache = LyricCache()
    private var coverMissing = false
    private let artworkCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    // Checks put a pretend player here.
    init(process: @escaping (MediaSource) -> pid_t? = MediaModel.runningPlayer) { self.process = process }

    var position: Double {
        guard let track else { return 0 }
        let estimated = max(0, clock.reading(at: ProcessInfo.processInfo.systemUptime))
        return track.duration > 0 ? min(track.duration, estimated) : estimated
    }

    var currentLyric: LyricLine? { lyric(at: position) }

    func lyric(at time: Double) -> LyricLine? {
        lyricIndex(at: time).map { lyrics[$0] }
    }

    func lyricIndex(at time: Double) -> Int? {
        var lower = 0
        var upper = lyrics.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if lyrics[middle].time <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > 0 else { return nil }
        return lower - 1
    }

    func start() {
        guard pollingTask == nil else { return }
        signals.start()
        watchMac()
        poll()
    }

    private func watchMac() {
        guard macObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        // Nobody can see a sleeping display, so the checks rest with it.
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            macObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.displayAsleep != asleep else { return }
                    self.displayAsleep = asleep
                    if !asleep { self.poll() }
                }
            })
        }
        // The song of a player that quits leaves at once, and nothing has to look out for one that opens.
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            macObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let id = app?.bundleIdentifier, MediaSource.allCases.contains(where: { $0.bundleIdentifier == id }) else { return }
                MainActor.assumeIsolated { self?.poll() }
            })
        }
    }

    private func poll() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let targets = self?.targets() else { return }
                await self?.sample(targets: targets)
                guard let interval = self?.checkInterval(targets) else { return }
                try? await Task.sleep(for: .milliseconds(interval), tolerance: .milliseconds(interval / 10))
            }
        }
    }

    // Signals carry most changes. Checks catch seeks, browser videos and volume changed elsewhere.
    private func checkInterval(_ targets: [PlaybackTarget]) -> Int {
        // macOS tells when a player opens.
        if targets.isEmpty { return 60_000 }
        let lowPower = PowerSaving.wanted
        if displayAsleep { return 30_000 }
        // A video cannot signal. It only matters while no player is playing.
        let video = track?.source.isBrowser == true || track?.isPlaying != true && targets.contains { $0.source.isBrowser }
        if optionsVisible || video { return lowPower ? 2000 : 1200 }
        // A paused player says so itself when it plays again.
        if track?.isPlaying != true { return lowPower ? 8000 : 5000 }
        return lowPower ? 4000 : 2500
    }

    private func playerChanged() {
        checkNow()
        checkAgainSoon()
    }

    // The regular checks go on from here, at the pace that fits what is found.
    private func checkNow() {
        if pollingTask == nil { refresh() } else { poll() }
    }

    // A player can signal or answer just before its own details settle.
    private func checkAgainSoon() {
        signalTask?.cancel()
        signalTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await sample()
        }
    }

    func stop() {
        signals.stop()
        signalTask?.cancel()
        volumeTask?.cancel()
        refreshRevision += 1
        seek.invalidate()
        pollingTask?.cancel()
        pollingTask = nil
        macObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        macObservers.removeAll()
        artworkTask?.cancel()
        lyricsTask?.cancel()
    }

    func adjustSongTiming(by seconds: Double?) {
        guard let track else { return }
        SongTiming.save(seconds.map { ((songTiming + $0) * 10).rounded() / 10 } ?? 0, for: track.id)
        songTiming = SongTiming.read(track.id)
    }

    func importLyrics() {
        guard let track else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "lrc") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a timed .lrc file for this track."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.importLyrics(from: url, for: track)
        }
    }

    func importLyrics(from url: URL, for track: MediaTrack) {
        guard self.track?.id == track.id else {
            lyricsMessage = "The song changed. Drop the file again for the current song."
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let size = values.fileSize, size <= 512_000 else {
                lyricsMessage = "Choose a timed lyrics file under 512 KB."
                return
            }
            let source = try String(contentsOf: url, encoding: .utf8)
            try lyricStore.save(source, for: track.id)
            updateLyrics(for: track)
            lyricsMessage = "Imported timed lyrics for this song."
        } catch CocoaError.fileReadCorruptFile {
            lyricsMessage = "This file has no usable timed lyrics."
        } catch {
            lyricsMessage = "Couldn’t import lyrics. Choose a UTF-8 .lrc file."
        }
    }

    func refresh() {
        Task { await sample() }
    }

    func connect() {
        // macOS asks only once. After a refusal, the switch in System Settings is the only way back.
        let refused = access?.refused == true
        Task {
            await sample(promptForPermission: true)
            if refused, access?.refused == true { NSWorkspace.shared.open(PlayerAccess.settings) }
        }
    }

    func connectBrowsers() {
        guard browserEnabled else { return }
        Task {
            let browserTargets = targets().filter { $0.source.isBrowser }
            guard !browserTargets.isEmpty else {
                browserMessage = "Open Safari or Chrome to connect browser videos."
                return
            }
            await playback.requestPermission(for: browserTargets)
            await sample()
        }
    }

    func setBrowserEnabled(_ enabled: Bool) {
        guard browserEnabled != enabled else { return }
        browserEnabled = enabled
        if !enabled { browserMessage = nil }
        checkNow()
    }

    func setLyricsEnabled(_ enabled: Bool) {
        guard lyricsEnabled != enabled else { return }
        lyricsEnabled = enabled
        updateLyrics(for: track)
    }

    var canRetryLyrics: Bool {
        lyricsEnabled && track?.source.isBrowser == false && lyrics.isEmpty &&
            lyricsMessage != Self.searchingLyricsMessage
    }

    func retryLyrics() {
        guard canRetryLyrics, let track else { return }
        lyricCache.remove(track.id)
        updateLyrics(for: track)
    }

    // Lyrics on screen stay until the song changes. Imported files are not touched.
    func forgetSavedLyrics() {
        lyricCache = LyricCache()
        lyricStore.forget()
    }

    func retryFailedLyrics() {
        guard lyricsEnabled, [Self.failedLyricsMessage, Self.missedLyricsMessage].contains(lyricsMessage) else { return }
        updateLyrics(for: track)
    }

    // Shows the change at once. The player needs about a tenth of a second to answer.
    func togglePlayback() {
        if let track, playerTarget != nil {
            let now = ProcessInfo.processInfo.systemUptime, playing = !track.isPlaying, place = position
            playChange.begin(trackID: track.id, playing: playing, at: now)
            sampleTime = now
            clock.set(place, at: now, playing: playing)
            clockRevision &+= 1
            self.track = track.with(playing: playing, at: place)
        }
        command("PlPs")
    }

    func previous() { command("Prev") }
    func next() { command("Next") }

    func seek(to seconds: Double) {
        guard seconds.isFinite, let track, track.duration > 0 else { return }
        let position = min(max(0, seconds), track.duration)
        command("setd", position: position)
        // The bar and the words move at once instead of jumping back until the player answers.
        guard seek.position(for: track.id) != nil else { return }
        clock.set(position, at: ProcessInfo.processInfo.systemUptime, playing: track.isPlaying)
        clockRevision &+= 1
    }

    func seek(by seconds: Double) {
        guard let track else { return }
        let base = seek.position(for: track.id) ?? position
        seek(to: base + seconds)
    }

    // The Island and the settings window show the same controls. Each file that does counts for itself,
    // so closing one never stops the other.
    func setOptionsVisible(_ visible: Bool, for viewer: String = #fileID) {
        let before = optionsVisible
        if visible { optionViewers.insert(viewer) } else { optionViewers.remove(viewer) }
        if optionsVisible, !before { checkNow() }
    }

    func change(_ change: PlayerOptionChange) {
        guard let updated = options?.applying(change), let target = playerTarget else { return }
        options = updated
        if case .volume = change {
            pendingVolume = updated.volume
            guard volumeTask == nil else { return }
            optionChanges.begin()
            volumeTask = Task {
                // Dragging outpaces the player. Send only the newest value.
                while let volume = pendingVolume, let target = playerTarget, !Task.isCancelled {
                    pendingVolume = nil
                    try? await playback.apply(.volume(volume), target: target)
                }
                pendingVolume = nil
                volumeTask = nil
                optionChanges.finish()
                await sample()
            }
        } else {
            optionChanges.begin()
            Task {
                try? await playback.apply(change, target: target)
                optionChanges.finish()
                await sample()
            }
        }
    }

    private var playerTarget: PlaybackTarget? {
        guard let source = track?.source, !source.isBrowser else { return nil }
        return targets().first { $0.source == source }
    }

    private func command(_ eventID: String, position: Double? = nil) {
        guard let track else { return }
        guard let target = targets().first(where: { $0.source == track.source }) else { return checkNow() }
        if let position {
            seek.begin(trackID: track.id, position: position)
        }
        let revision = seek.revision
        Task {
            do {
                guard position == nil || revision == seek.revision else { return }
                let applied = try await playback.command(eventID, target: target, position: position, trackID: track.id)
                guard position == nil || seek.finish(revision) else { return }
                if applied, let position, let current = self.track, current.id == track.id {
                    sampleTime = ProcessInfo.processInfo.systemUptime
                    if clock.observe(position, at: sampleTime, playing: current.isPlaying) { clockRevision &+= 1 }
                }
                // Right after a seek a player can still tell its old place. The new one is known anyway.
                if position == nil || !applied { checkNow() }
                checkAgainSoon()
            } catch {
                guard position == nil || seek.finish(revision) else { return }
                playChange.cancel()
                // A reading clears old messages, so this one comes after it.
                await sample()
                guard self.track?.id == track.id else { return }
                if track.source.isBrowser {
                    browserMessage = "Couldn’t control the video. Select its tab and check browser permissions."
                } else {
                    connectionMessage = "Couldn’t control \(track.source.rawValue). Check Automation access in System Settings."
                }
            }
        }
    }

    private func sample(promptForPermission: Bool = false, targets suppliedTargets: [PlaybackTarget]? = nil) async {
        refreshRevision += 1
        let revision = refreshRevision
        let currentTargets = suppliedTargets ?? targets()
        if promptForPermission {
            await playback.requestPermission(for: currentTargets.filter { !$0.source.isBrowser })
        }
        let optionRevision = optionChanges.revision
        let readOptions = optionsVisible
        let result = await playback.sample(currentTargets, options: readOptions)
        guard revision == refreshRevision else { return }
        // A sample taken before an acknowledged seek must not undo its new clock.
        if let snapshot = result.snapshot,
           snapshot.track.id == track?.id, snapshot.sampleTime < sampleTime || seek.position(for: snapshot.track.id) != nil { return }
        if let left = playChange.patience(for: result.snapshot?.track, at: ProcessInfo.processInfo.systemUptime) {
            Task {
                try? await Task.sleep(for: .seconds(left + 0.05))
                await sample()
            }
            return
        }
        if access != result.access { access = result.access }
        let message = result.snapshot == nil ? result.access?.message ?? Self.idleMessage : nil
        if connectionMessage != message { connectionMessage = message }
        let nextBrowserMessage = browserEnabled ? result.browserMessage : nil
        if browserMessage != nextBrowserMessage { browserMessage = nextBrowserMessage }
        let newTrack = result.snapshot?.track
        let changed = newTrack?.id != track?.id
        sampleTime = result.snapshot?.sampleTime ?? ProcessInfo.processInfo.systemUptime
        if let newTrack {
            if changed {
                clock.set(newTrack.position, at: sampleTime, playing: newTrack.isPlaying)
                songTiming = SongTiming.read(newTrack.id)
                clockRevision &+= 1
            } else if clock.observe(newTrack.position, at: sampleTime, playing: newTrack.isPlaying) {
                clockRevision &+= 1
            }
        }
        if newTrack?.source != track?.source { options = nil }
        if let newTrack { if !newTrack.matches(track) { track = newTrack } } else if track != nil { track = nil }
        // One missing answer does not take the controls away.
        if readOptions, optionChanges.accepts(optionRevision), let read = result.options, options != read { options = read }
        if changed {
            seek.invalidate()
            updateArtwork(for: result.snapshot)
            updateLyrics(for: newTrack)
        } else if coverMissing, result.snapshot?.hasCover == true {
            updateArtwork(for: result.snapshot)
        }
    }

    private func targets() -> [PlaybackTarget] {
        MediaSource.allCases.compactMap { source in
            guard browserEnabled || !source.isBrowser else { return nil }
            return process(source).map { PlaybackTarget(source: source, pid: $0) }
        }
    }

    nonisolated static func runningPlayer(_ source: MediaSource) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier).first { !$0.isTerminated }?.processIdentifier
    }

    private func updateArtwork(for snapshot: PlaybackSnapshot?) {
        artworkTask?.cancel()
        coverMissing = snapshot?.hasCover == false
        guard let snapshot else {
            artwork = nil
            return
        }
        let id = snapshot.track.id
        if let cached = artworkCache.object(forKey: id as NSString) {
            artwork = cached
            return
        }
        if let bytes = snapshot.artworkData {
            artworkTask = Task { [weak self] in
                let cover = await CoverPicture.open(bytes)
                guard !Task.isCancelled, let self, self.track?.id == id else { return }
                if let cover { saveArtwork(cover, for: id) } else { artwork = nil }
            }
            return
        }
        guard let url = snapshot.artworkURL, SpotifyArtworkRedirectPolicy.allows(url) else {
            artwork = nil
            return
        }
        artworkTask = Task { [weak self] in
            // Keep the last cover briefly so a quick download crosses over without a blank flash.
            let blank = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                if !Task.isCancelled, self?.track?.id == id { self?.artwork = nil }
            }
            defer { blank.cancel() }
            for attempt in 0..<2 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
                guard !Task.isCancelled else { return }
                if let (data, response) = try? await MediaNetwork.session.data(from: url, delegate: SpotifyArtworkRedirectPolicy.shared),
                   let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                   let cover = await CoverPicture.open(data) {
                    guard !Task.isCancelled, self?.track?.id == id else { return }
                    self?.saveArtwork(cover, for: id)
                    return
                }
            }
            if !Task.isCancelled, self?.track?.id == id { self?.artwork = nil }
        }
    }

    private func saveArtwork(_ cover: CoverPicture, for id: String) {
        rememberPalette(cover.palette, for: cover.image)
        if cover.cost <= artworkCache.totalCostLimit {
            artworkCache.setObject(cover.image, forKey: id as NSString, cost: cover.cost)
        }
        artwork = cover.image
    }

    // Finding the words of a line takes a few milliseconds per song, so it happens away from the interface.
    private struct Words: Sendable {
        let lines: [LyricLine]
        let score: LyricScore

        init(_ lines: [LyricLine], for track: MediaTrack) {
            self.lines = lines
            score = LyricScore(lines, duration: track.duration)
        }
    }

    private func show(_ words: Words) {
        preparedScore = words.score
        lyrics = words.lines
    }

    private func updateLyrics(for track: MediaTrack?) {
        lyricsTask?.cancel()
        lyrics = []
        lyricsMessage = nil
        guard let track else { return }
        let online = lyricsEnabled && !track.source.isBrowser
        let cached = online ? lyricCache.lookup(track.id, now: ProcessInfo.processInfo.systemUptime) : nil
        if online { lyricsMessage = Self.searchingLyricsMessage }
        let store = lyricStore
        lyricsTask = Task { [weak self] in
            // An imported file comes first, then the words of an earlier play.
            let known = await Task.detached(priority: .userInitiated) { () -> Words? in
                if let local = store.read(track.id) { return Words(local, for: track) }
                guard online else { return nil }
                return (cached?.lines ?? store.saved(track.id)).map { Words($0, for: track) }
            }.value
            guard !Task.isCancelled, let self, self.track?.id == track.id else { return }
            if let known, !known.lines.isEmpty || cached != nil {
                show(known)
                // An import leaves its own message.
                if online, lyricsMessage == Self.searchingLyricsMessage {
                    lyricsMessage = known.lines.isEmpty ? (cached?.hasLyrics == true ? Self.untimedLyricsMessage : Self.missingLyricsMessage) : nil
                }
                return
            }
            if online { await fetchLyrics(for: track) }
        }
    }

    private func fetchLyrics(for track: MediaTrack) async {
        // Wi-Fi often drops for a moment, so try again a few times during the same song.
        for pause in [5.0, 15, 45, 120, nil] {
            do {
                let result = try await LyricsClient.fetch(track)
                let store = lyricStore
                let words = await Task.detached(priority: .userInitiated) {
                    if !result.lines.isEmpty { store.keep(result.lines, for: track.id) }
                    return Words(result.lines, for: track)
                }.value
                guard !Task.isCancelled, self.track?.id == track.id else { return }
                lyricCache.store(result, for: track.id, now: ProcessInfo.processInfo.systemUptime)
                show(words)
                lyricsMessage = lyrics.isEmpty ? (result.hasLyrics ? Self.untimedLyricsMessage : Self.missingLyricsMessage) : nil
                return
            } catch {
                guard !Task.isCancelled, self.track?.id == track.id else { return }
                lyricsMessage = pause == nil ? Self.missedLyricsMessage : Self.failedLyricsMessage
            }
            guard let pause else { return }
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
        }
    }
}

// A cover at the size the app can show. Opening one takes up to 25 ms, so it happens away from the interface.
struct CoverPicture: @unchecked Sendable {
    let image: NSImage
    let palette: AlbumPalette?
    let cost: Int

    static func open(_ data: Data) async -> CoverPicture? {
        await Task.detached(priority: .userInitiated) { CoverPicture(data) }.value
    }

    init?(_ data: Data) {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024,
                                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let opened = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let picture = DisplayColors.matched(opened)
        image = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
        palette = AlbumPalette.find(in: opened)
        cost = picture.bytesPerRow * picture.height
    }
}

private final class SpotifyArtworkRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static let shared = SpotifyArtworkRedirectPolicy()

    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "scdn.co" || host.hasSuffix(".scdn.co")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, Self.allows(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
