import AppKit
import CoreServices

struct PlaybackTarget: Hashable, Sendable {
    let source: MediaSource
    let pid: pid_t
}

struct PlaybackSnapshot: Sendable {
    var track: MediaTrack
    let artworkURL: URL?
    let artworkData: Data?
    var sampleTime: Double
    var readings = 1

    var hasCover: Bool { artworkURL != nil || artworkData != nil }
    // A player can name a song a moment before it knows the cover or the length. A few more readings ask again.
    var settled: Bool { readings >= 4 || hasCover && track.duration > 0 }
}

actor PlaybackClient {
    private typealias Descriptor = NSAppleEventDescriptor
    private var snapshots: [PlaybackTarget: PlaybackSnapshot] = [:]
    private var previousSource: MediaSource?
    // Asking macOS for permission takes longer than reading the player, so it is asked again only after a failed reading.
    private var allowed: Set<PlaybackTarget> = []
    private var misses: [PlaybackTarget: Int] = [:]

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

    func sample(_ targets: [PlaybackTarget], options: Bool = false)
        -> (snapshot: PlaybackSnapshot?, access: PlayerAccess?, browserMessage: String, options: PlayerOptions?) {
        snapshots = snapshots.filter { targets.contains($0.key) }
        misses = misses.filter { targets.contains($0.key) }
        allowed.formIntersection(targets)
        let ordered = targets.sorted { $0.source == previousSource && $1.source != previousSource }
        var found: [PlaybackSnapshot] = []
        var blocked: [(source: MediaSource, status: OSStatus)] = []
        var browserMessage = "Open Safari or Chrome to connect browser videos."
        var browserAvailable = false

        for target in ordered {
            let address = Descriptor(processIdentifier: target.pid)
            let permission = allowed.contains(target) ? noErr : permission(for: target, prompt: false)
            guard permission == noErr else {
                if target.source.isBrowser {
                    if !browserAvailable { browserMessage = "Connect \(target.source.rawValue) to allow browser video controls." }
                } else {
                    if let permission { blocked.append((target.source, permission)) }
                }
                continue
            }
            allowed.insert(target)
            if target.source.isBrowser {
                do {
                    let video = try readBrowser(target, address)
                    if let video { found.append(video) }
                    browserAvailable = true
                    browserMessage = video == nil ? "Play a video in the selected tab." : "\(target.source.rawValue) video connected."
                } catch {
                    allowed.remove(target)
                    if !browserAvailable {
                        browserMessage = "Enable Allow JavaScript from Apple Events in \(target.source.rawValue) and select a video tab."
                    }
                }
            } else if !found.contains(where: { $0.track.isPlaying }) {
                do {
                    if let snapshot = try read(target, address) { found.append(snapshot) }
                    misses[target] = nil
                } catch {
                    allowed.remove(target)
                    // A busy player still has its song. After three missing answers in a row it counts as gone.
                    misses[target, default: 0] += 1
                    if (error as NSError).code == errAETimeout, misses[target, default: 0] <= 3, let last = snapshots[target] { found.append(last) }
                }
            }
        }
        let selected = found.first(where: { $0.track.isPlaying }) ?? found.first
        previousSource = selected?.track.source
        let target = options ? targets.first { $0.source == selected?.track.source && !$0.source.isBrowser } : nil
        return (selected, selected == nil ? PlayerAccess.problem(blocked) : nil, browserMessage, target.flatMap { try? readOptions($0) })
    }

    private func readOptions(_ target: PlaybackTarget) throws -> PlayerOptions {
        let address = Descriptor(processIdentifier: target.pid)
        let volume = Int(try get(property("pVol"), from: address).int32Value)
        let repeats: RepeatMode
        if target.source == .spotify {
            repeats = try get(property("pRep"), from: address).booleanValue ? .all : .off
        } else {
            switch try get(property("pRpt"), from: address).enumCodeValue {
            case code("kRp1"): repeats = .one
            case code("kAll"): repeats = .all
            default: repeats = .off
            }
        }
        let shuffle = try get(property(target.source == .spotify ? "pShu" : "pShE"), from: address).booleanValue
        return PlayerOptions(volume: min(100, max(0, volume)), shuffle: shuffle, repeats: repeats)
    }

    func apply(_ change: PlayerOptionChange, target: PlaybackTarget) throws {
        guard !target.source.isBrowser else { return }
        let spotify = target.source == .spotify
        let name: String
        let value: Descriptor
        switch change {
        case .volume(let volume):
            name = "pVol"
            value = Descriptor(int32: Int32(volume))
        case .shuffle(let on):
            name = spotify ? "pShu" : "pShE"
            value = Descriptor(boolean: on)
        case .repeats(let mode):
            name = spotify ? "pRep" : "pRpt"
            value = spotify ? Descriptor(boolean: mode != .off)
                : Descriptor(enumCode: code(mode == .off ? "kRpO" : (mode == .one ? "kRp1" : "kAll")))
        }
        _ = try send(Descriptor(processIdentifier: target.pid), suite: "core", event: "setd",
                     object: property(name), data: value)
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
        let asked = ProcessInfo.processInfo.systemUptime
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
                                        sampleTime: (asked + ProcessInfo.processInfo.systemUptime) / 2)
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

    private func read(_ target: PlaybackTarget, _ address: Descriptor, again: Int = 0) throws -> PlaybackSnapshot? {
        guard again < 3 else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAETimeout)) }
        let state = try get(property("pPlS"), from: address).enumCodeValue
        guard state == code("kPSP") || state == code("kPSp") else {
            snapshots.removeValue(forKey: target)
            return nil
        }
        let playing = state == code("kPSP")
        let current = property("pTrk")
        guard let (id, trackTitle) = try currentTrackIdentity(target, address) else { return nil }
        let asked = ProcessInfo.processInfo.systemUptime
        let playbackPosition = try get(property("pPos"), from: address).doubleValue
        let position = playbackPosition.isFinite ? max(0, playbackPosition) : 0
        // The player read its position partway through the round trip, not when the reply arrived.
        let sampleTime = (asked + ProcessInfo.processInfo.systemUptime) / 2
        let known = snapshots[target].flatMap { $0.track.id == id ? $0 : nil }
        if var cached = known, cached.settled {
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
        // The song can change while its details are read. A mix of two songs would save the wrong cover and lyrics.
        guard try currentTrackIdentity(target, address)?.id == id else { return try read(target, address, again: again + 1) }
        let snapshot = PlaybackSnapshot(track: track, artworkURL: artworkURL, artworkData: artworkData, sampleTime: sampleTime,
                                        readings: (known?.readings ?? 0) + 1)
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
