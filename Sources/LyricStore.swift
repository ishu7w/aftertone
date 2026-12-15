import Foundation
import CryptoKit

struct LyricStore {
    let support: URL

    init(support: URL = URL.applicationSupportDirectory) {
        self.support = support
    }

    private func file(for id: String, legacy: Bool = false) -> URL {
        let key = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return support.appendingPathComponent(legacy ? "Needle Replica/Lyrics" : "Aftertone/Lyrics", isDirectory: true)
            .appendingPathComponent(key).appendingPathExtension("lrc")
    }

    func read(_ id: String) -> [LyricLine]? {
        for legacy in [false, true] {
            guard let source = try? String(contentsOf: file(for: id, legacy: legacy), encoding: .utf8) else { continue }
            let lines = LyricsClient.parse(source)
            if !lines.isEmpty { return lines }
        }
        return nil
    }

    func save(_ source: String, for id: String) throws {
        guard !LyricsClient.parse(source).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let url = file(for: id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: url, atomically: true, encoding: .utf8)
    }
}
