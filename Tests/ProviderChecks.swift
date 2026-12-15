import Foundation

private final class ProviderFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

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
        case ("Failure", _): response = (503, "")
        case ("Malformed", _): response = (200, "{")
        default: response = (404, "")
        }
        let http = HTTPURLResponse(url: url, statusCode: response.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.1.utf8))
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
