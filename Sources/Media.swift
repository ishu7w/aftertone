import AppKit
import Combine
import CoreServices
import CryptoKit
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
}

struct LyricLine: Equatable, Identifiable, Sendable {
    let time: Double
    let text: String
    let id: Int
    var wordOffsets: [Double] = []

    func wordTiming(at elapsed: Double, duration: Double) -> (position: Double, duration: Double)? {
        guard !wordOffsets.isEmpty, wordOffsets.last! < duration else { return nil }
        guard let index = wordOffsets.lastIndex(where: { $0 <= elapsed }) else { return (0, duration) }
        let end = index + 1 < wordOffsets.count ? wordOffsets[index + 1] : duration
        let length = end - wordOffsets[index]
        let phase = min(0.999, max(0, (elapsed - wordOffsets[index]) / length))
        return (Double(index) + phase, length)
    }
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
    static let missingLyricsMessage = "No lyrics for this song"
    static let untimedLyricsMessage = "This song's lyrics aren't timed"
    static let failedLyricsMessage = "Lyrics couldn’t load. Try again when you’re online."
    @Published private(set) var track: MediaTrack?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var connectionMessage: String?
    @Published private(set) var lyricsMessage: String?
    @Published private(set) var browserMessage: String?

    private let playback = PlaybackClient()
    private var pollingTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var lyricsEnabled = false
    private var browserEnabled = false
    private var sampleTime = ProcessInfo.processInfo.systemUptime
    private var refreshRevision = 0
    private var seek = SeekState()
    private var lyricCache = LyricCache()
    private let artworkCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    var position: Double {
        guard let track else { return 0 }
        let elapsed = track.isPlaying ? ProcessInfo.processInfo.systemUptime - sampleTime : 0
        let estimated = max(0, track.position + elapsed)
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
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let targets = self?.targets() else { return }
                await self?.sample(targets: targets)
                try? await Task.sleep(for: .milliseconds(targets.isEmpty ? 3000 : 1200))
            }
        }
    }

    func stop() {
        refreshRevision += 1
        seek.invalidate()
        pollingTask?.cancel()
        pollingTask = nil
        artworkTask?.cancel()
        lyricsTask?.cancel()
    }

    func importLyrics() {
        guard let track else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "lrc") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a timed .lrc file for this track."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard let size = values.fileSize, size <= 512_000 else {
                    self.lyricsMessage = "Choose a timed lyrics file under 512 KB."
                    return
                }
                let source = try String(contentsOf: url, encoding: .utf8)
                let lines = LyricsClient.parse(source)
                guard !lines.isEmpty else {
                    self.lyricsMessage = "This file has no timed lyrics."
                    return
                }
                let directory = try self.localLyricsDirectory()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try source.write(to: self.localLyricsURL(for: track, directory: directory), atomically: true, encoding: .utf8)
                if self.track?.id == track.id { self.updateLyrics(for: track) }
            } catch {
                self.lyricsMessage = "Couldn’t import lyrics. Choose a UTF-8 .lrc file."
            }
        }
    }

    private func localLyricsDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Needle Replica/Lyrics", isDirectory: true)
    }

    private func localLyricsURL(for track: MediaTrack, directory: URL) -> URL {
        let key = SHA256.hash(data: Data(track.id.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(key).appendingPathExtension("lrc")
    }

    func refresh() {
        Task { await sample() }
    }

    func connect() {
        Task { await sample(promptForPermission: true) }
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
                if applied, let position, var newTrack = self.track, newTrack.id == track.id {
                    newTrack.position = position
                    sampleTime = ProcessInfo.processInfo.systemUptime
                    self.track = newTrack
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
        let result = await playback.sample(currentTargets)
        guard revision == refreshRevision else { return }
        // A sample taken before an acknowledged seek must not undo its new clock.
        if let snapshot = result.snapshot,
           snapshot.track.id == track?.id, snapshot.sampleTime < sampleTime { return }
        if connectionMessage != result.message { connectionMessage = result.message }
        let nextBrowserMessage = browserEnabled ? result.browserMessage : nil
        if browserMessage != nextBrowserMessage { browserMessage = nextBrowserMessage }
        let newTrack = result.snapshot?.track
        let changed = newTrack?.id != track?.id
        sampleTime = result.snapshot?.sampleTime ?? ProcessInfo.processInfo.systemUptime
        if newTrack != track { track = newTrack }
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
        artwork = nil
        guard let url = snapshot.artworkURL, SpotifyArtworkRedirectPolicy.allows(url) else { return }
        artworkTask = Task { [weak self] in
            guard let (data, response) = try? await MediaNetwork.session.data(from: url, delegate: SpotifyArtworkRedirectPolicy.shared),
                  let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  !Task.isCancelled, self?.track?.id == id,
                  let decoded = NSImage(data: data) else { return }
            self?.saveArtwork(decoded, for: id)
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
        if let directory = try? localLyricsDirectory(),
           let source = try? String(contentsOf: localLyricsURL(for: track, directory: directory), encoding: .utf8) {
            let local = LyricsClient.parse(source)
            if !local.isEmpty {
                lyrics = local
                return
            }
        }
        guard lyricsEnabled, !track.source.isBrowser else { return }
        if let cached = lyricCache.lookup(track.id, now: ProcessInfo.processInfo.systemUptime) {
            lyrics = cached.lines
            if lyrics.isEmpty { lyricsMessage = cached.hasLyrics ? Self.untimedLyricsMessage : Self.missingLyricsMessage }
            return
        }
        lyricsMessage = "Looking for lyrics…"
        lyricsTask = Task { [weak self] in
            do {
                let result = try await LyricsClient.fetch(track)
                guard !Task.isCancelled, let self, self.track?.id == track.id else { return }
                lyricCache.store(result, for: track.id, now: ProcessInfo.processInfo.systemUptime)
                lyrics = result.lines
                lyricsMessage = lyrics.isEmpty ? (result.hasLyrics ? Self.untimedLyricsMessage : Self.missingLyricsMessage) : nil
            } catch {
                guard !Task.isCancelled, self?.track?.id == track.id else { return }
                self?.lyricsMessage = Self.failedLyricsMessage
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

private struct PlaybackTarget: Hashable, Sendable {
    let source: MediaSource
    let pid: pid_t
}

private struct PlaybackSnapshot: Sendable {
    var track: MediaTrack
    let artworkURL: URL?
    let artworkData: Data?
    var sampleTime: Double
}

private actor PlaybackClient {
    private typealias Descriptor = NSAppleEventDescriptor
    private var snapshots: [PlaybackTarget: PlaybackSnapshot] = [:]
    private var previousSource: MediaSource?

    func requestPermission(for targets: [PlaybackTarget]) {
        for target in targets {
            _ = permission(for: target, prompt: true)
        }
    }

    private func permission(for target: PlaybackTarget, prompt: Bool) -> OSStatus? {
        let address = Descriptor(processIdentifier: target.pid)
        let source = target.source
        return address.aeDesc.map {
            AEDeterminePermissionToAutomateTarget(
                $0, code(source.isBrowser ? source.eventSuite : "core"),
                code(source.isBrowser ? source.browserEvent : "getd"), prompt
            )
        }
    }

    func sample(_ targets: [PlaybackTarget]) -> (snapshot: PlaybackSnapshot?, message: String?, browserMessage: String) {
        snapshots = snapshots.filter { targets.contains($0.key) }
        let ordered = targets.sorted { $0.source == previousSource && $1.source != previousSource }
        var found: [PlaybackSnapshot] = []
        var unauthorized = false
        var browserMessage = "Open Safari or Chrome to connect browser videos."
        var browserAvailable = false

        for target in ordered {
            let address = Descriptor(processIdentifier: target.pid)
            let permission = permission(for: target, prompt: false)
            guard permission == noErr else {
                if target.source.isBrowser {
                    if !browserAvailable { browserMessage = "Connect \(target.source.rawValue) to allow browser video controls." }
                } else {
                    unauthorized = unauthorized || permission == Int32(errAEEventWouldRequireUserConsent) || permission == Int32(errAEEventNotPermitted)
                }
                continue
            }
            if target.source.isBrowser {
                do {
                    let video = try readBrowser(target, address)
                    if let video { found.append(video) }
                    browserAvailable = true
                    browserMessage = video == nil ? "Play a video in the selected tab." : "\(target.source.rawValue) video connected."
                } catch {
                    if !browserAvailable {
                        browserMessage = "Enable Allow JavaScript from Apple Events in \(target.source.rawValue) and select a video tab."
                    }
                }
            } else if !found.contains(where: { $0.track.isPlaying }), let snapshot = try? read(target, address) {
                found.append(snapshot)
            }
        }
        let selected = found.first(where: { $0.track.isPlaying }) ?? found.first
        previousSource = selected?.track.source
        let message = unauthorized ? "Connect Spotify or Music to allow playback controls." : "Play a track in Spotify or Music."
        return (selected, selected == nil ? message : nil, browserMessage)
    }

    func command(_ eventID: String, target: PlaybackTarget, position: Double?, trackID: String) throws -> Bool {
        let address = Descriptor(processIdentifier: target.pid)
        if target.source.isBrowser {
            let id = String(trackID.dropFirst(target.source.rawValue.count + 1))
            let expression = BrowserMedia.command(eventID, position: position, trackID: id)
            guard try runBrowserScript(expression, source: target.source, address: address).booleanValue else {
                throw CocoaError(.userCancelled)
            }
        } else if let position {
            guard try currentTrackIdentity(target, address)?.id == trackID else { return false }
            _ = try send(address, suite: "core", event: "setd",
                         object: property("pPos"), data: Descriptor(double: position))
        } else {
            _ = try send(address, suite: target.source.eventSuite, event: eventID)
        }
        return true
    }

    private func readBrowser(_ target: PlaybackTarget, _ address: Descriptor) throws -> PlaybackSnapshot? {
        guard let json = try runBrowserScript(BrowserMedia.snapshot, source: target.source, address: address).stringValue,
              let value = BrowserMedia.decode(json),
              value.playing || snapshots[target]?.track.id == target.source.rawValue + ":" + value.id else {
            snapshots.removeValue(forKey: target)
            return nil
        }
        let track = MediaTrack(id: target.source.rawValue + ":" + value.id, title: value.title,
                               artist: value.artist, album: "", duration: value.duration,
                               position: value.position, isPlaying: value.playing, source: target.source)
        let snapshot = PlaybackSnapshot(track: track, artworkURL: nil, artworkData: nil,
                                        sampleTime: ProcessInfo.processInfo.systemUptime)
        snapshots[target] = snapshot
        return snapshot
    }

    private func runBrowserScript(_ sourceCode: String, source: MediaSource, address: Descriptor) throws -> Descriptor {
        let window = specifier("cwin", form: "indx", key: Descriptor(int32: 1), container: Descriptor.null())
        let script = Descriptor(string: sourceCode)
        if source == .chrome {
            let tab = property("acTa", of: window)
            return try send(address, suite: source.eventSuite, event: source.browserEvent,
                            object: tab, argument: ("JvSc", script))
        }
        let tab = property("cTab", of: window)
        return try send(address, suite: source.eventSuite, event: source.browserEvent,
                        object: script, argument: ("dcnm", tab))
    }

    private func currentTrackIdentity(_ target: PlaybackTarget, _ address: Descriptor) throws -> (id: String, fallbackTitle: String?)? {
        let current = property("pTrk")
        let idProperty = target.source == .spotify ? "ID  " : "pPIS"
        let idDescriptor = try? get(property(idProperty, of: current), from: address)
        var identifier = idDescriptor?.stringValue
        var trackTitle: String?
        if identifier?.isEmpty != false {
            trackTitle = try get(property("pnam", of: current), from: address).stringValue
            identifier = trackTitle
        }
        guard let identifier, !identifier.isEmpty else { return nil }
        return (target.source.rawValue + ":" + identifier, trackTitle)
    }

    private func read(_ target: PlaybackTarget, _ address: Descriptor) throws -> PlaybackSnapshot? {
        let state = try get(property("pPlS"), from: address).enumCodeValue
        guard state == code("kPSP") || state == code("kPSp") else {
            snapshots.removeValue(forKey: target)
            return nil
        }
        let playing = state == code("kPSP")
        let current = property("pTrk")
        guard let (id, trackTitle) = try currentTrackIdentity(target, address) else { return nil }
        let playbackPosition = try get(property("pPos"), from: address).doubleValue
        let position = playbackPosition.isFinite ? max(0, playbackPosition) : 0
        let sampleTime = ProcessInfo.processInfo.systemUptime
        if var cached = snapshots[target], cached.track.id == id {
            let old = cached.track
            cached.track = MediaTrack(id: id, title: old.title, artist: old.artist, album: old.album,
                                      duration: old.duration, position: position, isPlaying: playing, source: target.source)
            cached.sampleTime = sampleTime
            snapshots[target] = cached
            return cached
        }

        let title = try trackTitle ?? get(property("pnam", of: current), from: address).stringValue
        guard let title, !title.isEmpty else { return nil }
        let artist = (try? get(property("pArt", of: current), from: address).stringValue) ?? ""
        let album = (try? get(property("pAlb", of: current), from: address).stringValue) ?? ""
        let rawDuration = (try? get(property("pDur", of: current), from: address).doubleValue) ?? 0
        // Spotify reports milliseconds in its Apple Event reply.
        let duration = rawDuration.isFinite ? max(0, rawDuration / (target.source == .spotify ? 1000 : 1)) : 0
        let track = MediaTrack(id: id, title: title, artist: artist, album: album, duration: duration,
                               position: position, isPlaying: playing, source: target.source)

        let artworkURL: URL?
        let artworkData: Data?
        if target.source == .spotify {
            let value = try? get(property("aUrl", of: current), from: address).stringValue
            artworkURL = value.flatMap(URL.init(string:))
            artworkData = nil
        } else {
            artworkURL = nil
            let firstArtwork = specifier("cArt", form: "indx", key: Descriptor(int32: 1), container: current)
            artworkData = try? get(property("pRaw", of: firstArtwork), from: address).data
        }
        let snapshot = PlaybackSnapshot(track: track, artworkURL: artworkURL, artworkData: artworkData, sampleTime: sampleTime)
        snapshots[target] = snapshot
        return snapshot
    }

    private func get(_ object: Descriptor, from address: Descriptor) throws -> Descriptor {
        try send(address, suite: "core", event: "getd", object: object)
    }

    private func send(_ address: Descriptor, suite: String, event: String,
                      object: Descriptor? = nil, data: Descriptor? = nil,
                      argument: (String, Descriptor)? = nil) throws -> Descriptor {
        let message = Descriptor(eventClass: code(suite), eventID: code(event), targetDescriptor: address,
                                 returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let object { message.setParam(object, forKeyword: code("----")) }
        if let data { message.setParam(data, forKeyword: code("data")) }
        if let (key, value) = argument { message.setParam(value, forKeyword: code(key)) }
        let options = Descriptor.SendOptions(rawValue: UInt(kAEWaitReply | kAEDoNotPromptForUserConsent | kAECanInteract))
        let timeout: TimeInterval = suite == "sfri" || suite == "CrSu" ? 1.2 : 0.8
        let reply = try message.sendEvent(options: options, timeout: timeout)
        if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(number))
        }
        return reply.paramDescriptor(forKeyword: code("----")) ?? Descriptor.null()
    }

    private func property(_ name: String, of object: Descriptor = Descriptor.null()) -> Descriptor {
        specifier("prop", form: "prop", key: Descriptor(typeCode: code(name)), container: object)
    }

    private func specifier(_ desiredClass: String, form: String, key: Descriptor, container: Descriptor) -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code(desiredClass)), forKeyword: code("want"))
        record.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private func code(_ string: String) -> FourCharCode {
        string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
