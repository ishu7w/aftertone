import Foundation

private final class ProviderFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var stopped = false
    override func stopLoading() { stopped = true }

    override func startLoading() {
        let url = request.url!
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "track_name" }?.value
        let response: (Int, String)
        switch (name, url.path) {
        case ("Exact", "/api/get"):
            response = (200, #"{"syncedLyrics":"[00:01]Exact line"}"#)
        case ("Plain", "/api/get"):
            response = (200, #"{"plainLyrics":"Plain text"}"#)
        case ("Fallback", "/api/search"):
            response = (200, #"""
            [
              {"trackName":"Fallback","artistName":"Other","duration":180,"syncedLyrics":"[00:01]Wrong artist"},
              {"trackName":"Fallback","artistName":"Artist","duration":195,"syncedLyrics":"[00:01]Wrong version"},
              {"trackName":"Fallback","artistName":"Artist","duration":181,"syncedLyrics":"[00:02]Correct"}
            ]
            """#)
        // The exact lookup is slow or has a better answer than the search.
        case ("Slow", "/api/get"), ("Better", "/api/get"):
            response = (200, #"{"syncedLyrics":"[00:01]Exact line"}"#)
        case ("Slow", "/api/search"):
            response = (200, #"[{"trackName":"Slow","artistName":"Artist","duration":180.4,"syncedLyrics":"[00:01]Quick line"}]"#)
        case ("Better", "/api/search"):
            response = (200, #"[{"trackName":"Better","artistName":"Artist","duration":183.5,"syncedLyrics":"[00:01]Close version"}]"#)
        // One lookup fails, the other still finds the song.
        case ("Half", "/api/search"):
            response = (200, #"[{"trackName":"Half","artistName":"Artist","duration":183.5,"syncedLyrics":"[00:01]Close version"}]"#)
        case ("Half", _), ("Unsure", "/api/get"): response = (503, "")
        case ("Failure", _): response = (503, "")
        case ("Malformed", _): response = (200, "{")
        default: response = (404, "")
        }
        let waits: [String: Double] = ["Slow": 3, "Better": 0.2]
        let wait: Double = url.path == "/api/get" ? waits[name ?? ""] ?? 0 : 0
        guard wait == 0 else {
            let loader = Thread.current
            DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [self] in
                perform(#selector(finish), on: loader, with: response.1, waitUntilDone: false)
            }
            return
        }
        send(response.0, response.1)
    }

    @objc private func finish(_ text: String) { if !stopped { send(200, text) } }

    private func send(_ status: Int, _ text: String) {
        let url = request.url!
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

func checkProvider() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ProviderFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    func fetch(_ title: String) async throws -> LyricCache.Result {
        let track = MediaTrack(id: title, title: title, artist: "Artist", album: "Album",
                               duration: 180, position: 0, isPlaying: true, source: .spotify)
        return try await LyricsClient.fetch(track, session: session)
    }
    let exact = try await fetch("Exact")
    precondition(exact.lines.first?.text == "Exact line")
    let fallback = try await fetch("Fallback")
    precondition(fallback.lines.first?.text == "Correct")
    // A slow exact lookup does not hold up lyrics that the search already found. A close match waits for it.
    let began = ProcessInfo.processInfo.systemUptime
    let slow = try await fetch("Slow")
    precondition(slow.lines.first?.text == "Quick line" && ProcessInfo.processInfo.systemUptime - began < 1.5)
    let better = try await fetch("Better")
    precondition(better.lines.first?.text == "Exact line")
    let half = try await fetch("Half")
    precondition(half.lines.first?.text == "Close version")
    do {
        _ = try await fetch("Unsure")
        preconditionFailure("A failed lookup was remembered as a miss")
    } catch URLError.badServerResponse {}
    let plain = try await fetch("Plain")
    precondition(plain.lines.isEmpty && plain.hasLyrics)
    let missing = try await fetch("Missing")
    precondition(missing.lines.isEmpty && !missing.hasLyrics)
    do {
        _ = try await fetch("Failure")
        preconditionFailure("Server errors must not become cached misses")
    } catch URLError.badServerResponse {}
    do {
        _ = try await fetch("Malformed")
        preconditionFailure("Invalid provider response accepted")
    } catch is DecodingError {}
}
