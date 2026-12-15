import Foundation

enum BrowserMedia {
    struct Snapshot: Decodable {
        let id: String
        let title: String
        let artist: String
        let duration: Double
        let position: Double
        let playing: Bool
    }

    static func decode(_ json: String) -> Snapshot? {
        let validTime = 0...Double(Int32.max)
        guard let data = json.data(using: .utf8), data.count <= 8_192,
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              validTime.contains(snapshot.duration), validTime.contains(snapshot.position) else { return nil }
        return snapshot
    }

    private static let prelude = #"""
        (() => {
          if (!["http:", "https:"].includes(location.protocol)) return null;
          const players = Array.from(document.querySelectorAll("video"))
            .filter(video => video.readyState > 0 && !video.ended && Number.isFinite(video.duration));
          const video = players.find(video => !video.paused && !video.muted) ?? players[0];
          if (!video) return null;
          const meta = navigator.mediaSession?.metadata;
          const title = (meta?.title || document.title || location.hostname).slice(0, 512);
          const identity = location.origin + location.pathname + location.search.slice(0, 1024) + ":" + title;
          let hash = 2166136261;
          for (let i = 0; i < identity.length; i++) {
            hash = Math.imul(hash ^ identity.charCodeAt(i), 16777619);
          }
          const id = (hash >>> 0).toString(16);
        """#

    static let snapshot = prelude + "\n" + #"""
          return JSON.stringify({
            id,
            title,
            artist: (meta?.artist || "").slice(0, 256),
            duration: video.duration,
            position: video.currentTime,
            playing: !video.paused
          });
        })()
        """#

    static func command(_ event: String, position: Double?, trackID: String) -> String {
        guard let data = try? JSONEncoder().encode(trackID),
              let expected = String(data: data, encoding: .utf8) else { return "false" }
        let action: String
        switch event {
        case "PlPs":
            action = "if (video.paused) video.play().catch(() => {}); else video.pause();"
        case "Prev":
            action = "video.currentTime = Math.max(0, video.currentTime - 10);"
        case "Next":
            action = "video.currentTime = Math.min(video.duration, video.currentTime + 10);"
        case "setd":
            guard let position, position.isFinite else { return "null" }
            action = "video.currentTime = Math.min(video.duration, " + String(max(0, position)) + ");"
        default:
            return "null"
        }
        return prelude + "\nif (id !== " + expected + ") return false;\n" + action + "\n return true; })()"
    }
}
