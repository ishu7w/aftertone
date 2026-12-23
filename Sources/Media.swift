import AppKit
import Combine
import CoreServices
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

    // Position moves constantly. Everything else changing means the interface should too.
    func matches(_ other: MediaTrack?) -> Bool {
        guard var other else { return false }
        other.position = position
        return self == other
    }
}

struct LyricLine: Equatable, Identifiable, Sendable {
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

@MainActor
final class MediaModel: ObservableObject {
    static let idleMessage = "Play a song in Spotify or Music."
    static let missingLyricsMessage = "No lyrics for this song"
    static let untimedLyricsMessage = "This song's lyrics aren't timed"
    static let failedLyricsMessage = "Lyrics couldn’t load. Aftertone keeps trying."
    @Published private(set) var track: MediaTrack?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics: [LyricLine] = [] {
        didSet { if lyrics != oldValue { score = LyricScore(lyrics, duration: track?.duration ?? 0) } }
    }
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
    private var optionsVisible = false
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
    private let lyricStore = LyricStore()
    private var lyricCache = LyricCache()
    private let artworkCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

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
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let targets = self?.targets() else { return }
                await self?.sample(targets: targets)
                guard let interval = self?.checkInterval(targets) else { return }
                try? await Task.sleep(for: .milliseconds(interval))
            }
        }
    }

    // Signals carry most changes. Checks catch seeks, browser videos and volume changed elsewhere.
    private func checkInterval(_ targets: [PlaybackTarget]) -> Int {
        if targets.isEmpty { return 3000 }
        let lowPower = UserDefaults.standard.bool(forKey: "lowPower")
        if optionsVisible || targets.contains(where: { $0.source.isBrowser }) { return lowPower ? 2000 : 1200 }
        return lowPower ? 4000 : 2500
    }

    private func playerChanged() {
        signalTask?.cancel()
        signalTask = Task {
            await sample()
            // A player can signal just before its own details settle.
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
        refresh()
    }

    func setLyricsEnabled(_ enabled: Bool) {
        guard lyricsEnabled != enabled else { return }
        lyricsEnabled = enabled
        updateLyrics(for: track)
    }

    var canRetryLyrics: Bool {
        lyricsEnabled && track?.source.isBrowser == false && lyrics.isEmpty &&
            lyricsMessage != "Looking for lyrics…"
    }

    func retryLyrics() {
        guard canRetryLyrics, let track else { return }
        lyricCache.remove(track.id)
        updateLyrics(for: track)
    }

    func retryFailedLyrics() {
        guard lyricsEnabled, lyricsMessage == Self.failedLyricsMessage else { return }
        updateLyrics(for: track)
    }

    func togglePlayback() { command("PlPs") }
    func previous() { command("Prev") }
    func next() { command("Next") }

    func seek(to seconds: Double) {
        guard seconds.isFinite, let track, track.duration > 0 else { return }
        let position = min(max(0, seconds), track.duration)
        command("setd", position: position)
    }

    func seek(by seconds: Double) {
        guard let track else { return }
        let base = seek.position(for: track.id) ?? position
        seek(to: base + seconds)
    }

    func setOptionsVisible(_ visible: Bool) {
        guard optionsVisible != visible else { return }
        optionsVisible = visible
        if visible { refresh() }
    }

    func change(_ change: PlayerOptionChange) {
        guard let updated = options?.applying(change), let target = optionTarget else { return }
        options = updated
        if case .volume = change {
            pendingVolume = updated.volume
            guard volumeTask == nil else { return }
            optionChanges.begin()
            volumeTask = Task {
                // Dragging outpaces the player. Send only the newest value.
                while let volume = pendingVolume, let target = optionTarget, !Task.isCancelled {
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

    private var optionTarget: PlaybackTarget? {
        guard let source = track?.source, !source.isBrowser else { return nil }
        return targets().first { $0.source == source }
    }

    private func command(_ eventID: String, position: Double? = nil) {
        guard let track else { return }
        let sources = targets().filter { $0.source == track.source }
        guard let target = sources.first else { return }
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
                    clock.set(position, at: sampleTime, playing: current.isPlaying)
                    clockRevision &+= 1
                }
                await sample()
            } catch {
                guard position == nil || seek.finish(revision) else { return }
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
           snapshot.track.id == track?.id, snapshot.sampleTime < sampleTime { return }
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
        if readOptions, optionChanges.accepts(optionRevision), options != result.options { options = result.options }
        if changed {
            seek.invalidate()
            updateArtwork(for: result.snapshot)
            updateLyrics(for: newTrack)
        }
    }

    private func targets() -> [PlaybackTarget] {
        MediaSource.allCases.compactMap { source in
            guard browserEnabled || !source.isBrowser else { return nil }
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier)
                .first(where: { !$0.isTerminated }) else { return nil }
            return PlaybackTarget(source: source, pid: app.processIdentifier)
        }
    }

    private func updateArtwork(for snapshot: PlaybackSnapshot?) {
        artworkTask?.cancel()
        guard let snapshot else {
            artwork = nil
            return
        }
        let id = snapshot.track.id
        if let cached = artworkCache.object(forKey: id as NSString) {
            artwork = cached
            return
        }
        if let bytes = snapshot.artworkData, let decoded = NSImage(data: bytes) {
            saveArtwork(decoded, for: id)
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
                   let decoded = NSImage(data: data) {
                    guard !Task.isCancelled, self?.track?.id == id else { return }
                    self?.saveArtwork(decoded, for: id)
                    return
                }
            }
            if !Task.isCancelled, self?.track?.id == id { self?.artwork = nil }
        }
    }

    private func saveArtwork(_ image: NSImage, for id: String) {
        if let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let cost = bitmap.bytesPerRow * bitmap.height
            if cost <= artworkCache.totalCostLimit {
                artworkCache.setObject(image, forKey: id as NSString, cost: cost)
            }
        }
        artwork = image
    }

    private func updateLyrics(for track: MediaTrack?) {
        lyricsTask?.cancel()
        lyrics = []
        lyricsMessage = nil
        guard let track else { return }
        if let local = lyricStore.read(track.id) {
            lyrics = local
            return
        }
        guard lyricsEnabled, !track.source.isBrowser else { return }
        if let cached = lyricCache.lookup(track.id, now: ProcessInfo.processInfo.systemUptime) {
            lyrics = cached.lines
            if lyrics.isEmpty { lyricsMessage = cached.hasLyrics ? Self.untimedLyricsMessage : Self.missingLyricsMessage }
            return
        }
        lyricsMessage = "Looking for lyrics…"
        lyricsTask = Task { [weak self] in
            // Wi-Fi often drops for a moment, so try again a few times during the same song.
            for pause in [5.0, 15, 45, 120, nil] {
                do {
                    let result = try await LyricsClient.fetch(track)
                    guard !Task.isCancelled, let self, self.track?.id == track.id else { return }
                    lyricCache.store(result, for: track.id, now: ProcessInfo.processInfo.systemUptime)
                    lyrics = result.lines
                    lyricsMessage = lyrics.isEmpty ? (result.hasLyrics ? Self.untimedLyricsMessage : Self.missingLyricsMessage) : nil
                    return
                } catch {
                    guard !Task.isCancelled, self?.track?.id == track.id else { return }
                    self?.lyricsMessage = Self.failedLyricsMessage
                }
                guard let pause else { return }
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
            }
        }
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
