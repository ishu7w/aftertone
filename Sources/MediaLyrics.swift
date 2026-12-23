import Foundation

struct LyricCache {
    typealias Result = (lines: [LyricLine], hasLyrics: Bool)
    private var entries: [String: (result: Result, storedAt: TimeInterval)] = [:]

    mutating func lookup(_ id: String, now: TimeInterval) -> Result? {
        guard let entry = entries[id] else { return nil }
        if entry.result.lines.isEmpty && now - entry.storedAt >= 300 {
            entries.removeValue(forKey: id)
            return nil
        }
        return entry.result
    }

    mutating func store(_ result: Result, for id: String, now: TimeInterval) {
        if entries[id] == nil, entries.count >= 64,
           let oldest = entries.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
            entries.removeValue(forKey: oldest)
        }
        entries[id] = (result, now)
    }

    mutating func remove(_ id: String) {
        entries.removeValue(forKey: id)
    }
}

// Playback and location queries should not leave a persistent HTTP cache.
enum MediaNetwork {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()
}

enum LyricsClient {
    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    private struct Found: Sendable {
        var lines: [LyricLine] = []
        var hasLyrics = false
        var certain = false
    }

    private static let tags = try! NSRegularExpression(pattern: #"\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"(?im)^\[offset:([+-]?\d+)\]"#)

    private static let featuredArtist = try! NSRegularExpression(
        pattern: #"(?i)\s*(?:\(\s*(?:feat\.?|ft\.?|featuring)\s+[^)]+\)|\[\s*(?:feat\.?|ft\.?|featuring)\s+[^\]]+\]|\s+(?:feat\.?|ft\.?|featuring)\s+[^–—-]+)"#
    )

    static func fetch(_ track: MediaTrack, session: URLSession = MediaNetwork.session) async throws -> (lines: [LyricLine], hasLyrics: Bool) {
        guard !track.title.isEmpty, !track.artist.isEmpty else { return ([], false) }
        let query = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        let title = withoutFeaturedArtist(track.title)
        let song = songName(track.title)
        let key = matchKey(song)
        let artist = normalized(track.artist)
        let credits = artistTokens(artist)
        let primaryArtist = track.artist.components(separatedBy: CharacterSet(charactersIn: ",;"))
            .first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? track.artist
        let fallback = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: primaryArtist.isEmpty ? track.artist : primaryArtist)
        ]
        // A remaster or radio edit is usually listed under the plain song name.
        let plain = [URLQueryItem(name: "track_name", value: song), fallback[1]]
        var searches = [query]
        for search in [fallback, plain] where !searches.contains(search) { searches.append(search) }
        let searchRecords = { (search: [URLQueryItem]) async throws -> Found in
            guard let data = try await request("search", query: search, session: session) else { return Found() }
            let candidates = try JSONDecoder().decode([Record].self, from: data)
            let matches = candidates.filter { candidate in
                guard matchKey(songName(candidate.trackName ?? "")) == key else { return false }
                let candidateArtist = normalized(candidate.artistName ?? "")
                guard candidateArtist == artist || !artistTokens(candidateArtist).isDisjoint(with: credits) else { return false }
                return track.duration == 0 || abs((candidate.duration ?? 0) - track.duration) <= 4
            }.sorted {
                let leftExact = normalized($0.artistName ?? "") == artist
                let rightExact = normalized($1.artistName ?? "") == artist
                if leftExact != rightExact { return leftExact }
                return abs(($0.duration ?? 0) - track.duration) < abs(($1.duration ?? 0) - track.duration)
            }
            var found = Found()
            for match in matches {
                found.lines = usableLines(match)
                if !found.lines.isEmpty {
                    // The same artist and length is the same recording, so there is nothing better to wait for.
                    found.certain = normalized(match.artistName ?? "") == artist && abs((match.duration ?? 0) - track.duration) <= 2
                    found.hasLyrics = true
                    break
                }
                found.hasLyrics = found.hasLyrics || match.plainLyrics?.isEmpty == false
            }
            return found
        }

        // The exact lookup can take many seconds, so the search runs beside it. The first sure answer wins.
        var lookups: [@Sendable () async throws -> Found] = [{ try await searchRecords(query) }]
        if track.duration > 0, track.duration <= 86_400 {
            let exact = query + [
                URLQueryItem(name: "album_name", value: track.album),
                URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))
            ]
            lookups.append {
                guard let data = try await request("get", query: exact, session: session) else { return Found() }
                let record = try JSONDecoder().decode(Record.self, from: data)
                let lines = usableLines(record)
                return Found(lines: lines, hasLyrics: !lines.isEmpty || record.plainLyrics?.isEmpty == false, certain: true)
            }
        }
        var best: [LyricLine] = []
        var hasLyrics = false
        var problems: [Error] = []
        await withTaskGroup(of: Swift.Result<Found, Error>.self) { group in
            for lookup in lookups {
                group.addTask { do { return .success(try await lookup()) } catch { return .failure(error) } }
            }
            for await answer in group {
                switch answer {
                case .success(let found):
                    hasLyrics = hasLyrics || found.hasLyrics
                    if !found.lines.isEmpty, best.isEmpty || found.certain { best = found.lines }
                    if !found.lines.isEmpty, found.certain { return group.cancelAll() }
                case .failure(let error): problems.append(error)
                }
            }
        }
        if !best.isEmpty { return (best, true) }
        try Task.checkCancellation()
        // Nothing answered, so more questions would fail as well.
        if problems.count == lookups.count { throw problems[0] }
        for search in searches.dropFirst() {
            do {
                let found = try await searchRecords(search)
                if !found.lines.isEmpty { return (found.lines, true) }
                hasLyrics = hasLyrics || found.hasLyrics
            } catch { problems.append(error) }
        }
        // A lookup that failed might have had the lyrics. Try again later instead of remembering a miss.
        if let problem = problems.first { throw problem }
        return ([], hasLyrics)
    }

    private static func withoutFeaturedArtist(_ title: String) -> String {
        featuredArtist.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // Only versions that keep the same recording. Live and remixed songs have different timing.
    private static let version = try! NSRegularExpression(pattern: #"(?i)\s*(?:\s[-–—]\s+|[(\[]\s*)(?:(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?(?:\s+(?:version|\d{4}))*|(?:radio|single|album|original|explicit|clean|main)\s+(?:edit|version|mix)|(?:super\s+)?deluxe(?:\s+(?:edition|version))?|bonus\s+track|explicit|mono|stereo|(?:mono|stereo)\s+(?:mix|version)|from\s+[^)\]]+)\s*[)\]]?\s*$"#)

    static func songName(_ title: String) -> String {
        var name = withoutFeaturedArtist(title)
        // A title can carry two, such as "Song (Remastered) - Radio Edit".
        for _ in 0..<2 {
            let shorter = version.stringByReplacingMatches(in: name, range: NSRange(name.startIndex..., in: name), withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            guard !shorter.isEmpty, shorter != name else { break }
            name = shorter
        }
        return name
    }

    // Services disagree about punctuation: "Don't Stop", "Don’t Stop!" and "Dont Stop" are one song.
    static func matchKey(_ title: String) -> String {
        let plain = normalized(title)
        let letters = String(plain.replacingOccurrences(of: "&", with: "and").unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return letters.isEmpty ? plain : letters
    }

    private static func usableLines(_ record: Record) -> [LyricLine] {
        guard let synced = record.syncedLyrics else { return [] }
        let lines = parse(synced)
        return lines.contains { !$0.text.isEmpty } ? lines : []
    }

    private static func request(_ method: String, query: [URLQueryItem], session: URLSession) async throws -> Data? {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "lrclib.net"
        url.path = "/api/" + method
        url.queryItems = query
        guard let address = url.url else { throw URLError(.badURL) }
        var request = URLRequest(url: address, timeoutInterval: 8)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        request.setValue("Aftertone/\(version) (https://github.com/ishu7w/aftertone)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        guard data.count <= 4_194_304 else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func artistTokens(_ name: String) -> Set<String> {
        Set(name.components(separatedBy: CharacterSet(charactersIn: ",;&"))
            .map(matchKey).filter { !$0.isEmpty })
    }

    private static let wordTags = try! NSRegularExpression(pattern: #"<(\d+):(\d{1,2})(?:[.:](\d{1,3}))?>"#)

    private static func timedWords(_ body: String, lineTime: Double) -> (String, [Double]) {
        let source = body as NSString
        let range = NSRange(location: 0, length: source.length)
        let matches = wordTags.matches(in: body, range: range)
        guard let first = matches.first else { return (body.trimmingCharacters(in: .whitespaces), []) }
        let text = wordTags.stringByReplacingMatches(in: body, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
        guard source.substring(to: first.range.location).trimmingCharacters(in: .whitespaces).isEmpty else {
            return (text, [])
        }
        var offsets: [Double] = []
        for (index, match) in matches.enumerated() {
            let start = NSMaxRange(match.range)
            let end = index + 1 < matches.count ? matches[index + 1].range.location : source.length
            let word = source.substring(with: NSRange(location: start, length: end - start))
                .split(whereSeparator: \.isWhitespace)
            if word.isEmpty { continue }
            guard word.count == 1, let time = timestamp(match, in: source) else { return (text, []) }
            let offset = time - lineTime
            guard offset >= -0.01, offsets.last.map({ $0 < max(0, offset) }) ?? true else { return (text, []) }
            offsets.append(max(0, offset))
        }
        return (text, offsets.count == text.split(whereSeparator: \.isWhitespace).count ? offsets : [])
    }

    private static func timestamp(_ match: NSTextCheckingResult, in source: NSString) -> Double? {
        guard let minute = Double(source.substring(with: match.range(at: 1))),
              let second = Double(source.substring(with: match.range(at: 2))),
              second < 60 else { return nil }
        let fractionRange = match.range(at: 3)
        let fraction = fractionRange.location == NSNotFound
            ? 0 : (Double("0." + source.substring(with: fractionRange)) ?? 0)
        let time = minute * 60 + second + fraction
        return time <= 86_400 ? time : nil
    }

    static func parse(_ lrc: String) -> [LyricLine] {
        guard lrc.utf8.count <= 512_000 else { return [] }
        let source = lrc as NSString
        let range = NSRange(location: 0, length: source.length)
        let offset = offsetTag.firstMatch(in: lrc, range: range)
            .flatMap { Double(source.substring(with: $0.range(at: 1))) } ?? 0

        guard abs(offset) <= 86_400_000 else { return [] }
        var result: [LyricLine] = []
        var expandedBytes = 0
        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = String(rawLine.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" }))
            guard line.utf8.count <= 16_384 else { return [] }
            let source = line as NSString
            var cursor = 0
            var times: [Double] = []
            while let match = tags.firstMatch(in: line, options: .anchored,
                                              range: NSRange(location: cursor, length: source.length - cursor)) {
                cursor = NSMaxRange(match.range)
                if let time = timestamp(match, in: source) { times.append(time) }
            }
            guard let reference = times.last else { continue }
            let body = source.substring(from: cursor)
            // Repeated timestamps expand one body into many independent cue arrays.
            expandedBytes += times.count * body.utf8.count
            guard expandedBytes <= 2_048_000, result.count + times.count <= 10_000 else { return [] }
            let (text, words) = timedWords(body, lineTime: reference)
            for rawTime in times {
                let time = max(0, rawTime - offset / 1000)
                guard time.isFinite else { continue }
                let shift = max(0, offset / 1000 - rawTime)
                let timings = words.map { max(0, $0 - shift) }
                let ordered = zip(timings, timings.dropFirst()).allSatisfy { $0 < $1 }
                result.append(LyricLine(time: time, text: text, id: result.count, wordOffsets: ordered ? timings : []))
            }
        }
        return result.sorted { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }
            .enumerated()
            .map { index, line in LyricLine(time: line.time, text: line.text, id: index, wordOffsets: line.wordOffsets) }
    }
}
