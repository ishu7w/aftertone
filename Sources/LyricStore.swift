import Foundation
import CryptoKit

struct LyricStore {
    let support: URL
    let caches: URL
    static let limit = 600

    init(support: URL = URL.applicationSupportDirectory, caches: URL = URL.cachesDirectory) {
        self.support = support
        self.caches = caches
    }

    private func file(for id: String, legacy: Bool = false) -> URL {
        support.appendingPathComponent(legacy ? "Needle Replica/Lyrics" : "Aftertone/Lyrics", isDirectory: true)
            .appendingPathComponent(Self.key(id)).appendingPathExtension("lrc")
    }

    private static func key(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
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

    // MARK: Found online

    // Lyrics that were found once appear at once the next time, even without a connection.
    private var folder: URL { caches.appendingPathComponent("Aftertone/Lyrics", isDirectory: true) }

    private func place(for id: String) -> URL {
        folder.appendingPathComponent(Self.key(id)).appendingPathExtension("json")
    }

    func saved(_ id: String) -> [LyricLine]? {
        let url = place(for: id)
        guard let data = try? Data(contentsOf: url), let lines = try? JSONDecoder().decode([LyricLine].self, from: data),
              lines.contains(where: { !$0.text.isEmpty }) else { return nil }
        // Songs played often stay longest.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return lines
    }

    func keep(_ lines: [LyricLine], for id: String, limit: Int = limit) {
        let files = FileManager.default
        guard let data = try? JSONEncoder().encode(lines),
              (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? data.write(to: place(for: id), options: .atomic)) != nil,
              let all = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              all.count > limit else { return }
        func age(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        // Clear some room at once, so this does not repeat for every song.
        let oldest = all.map { ($0, age($0)) }.sorted { $0.1 < $1.1 }.prefix(all.count - limit + limit / 10)
        for (url, _) in oldest { try? files.removeItem(at: url) }
    }

    func forget() { try? FileManager.default.removeItem(at: folder) }
}
