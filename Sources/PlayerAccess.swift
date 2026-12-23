import CoreServices
import Foundation

// Explains why a running player cannot be read, so an access problem never looks like silence.
struct PlayerAccess: Equatable, Sendable {
    let source: MediaSource
    let refused: Bool

    // The first player that still needs access. A refusal matters most because macOS will not ask again.
    static func problem(_ statuses: [(source: MediaSource, status: OSStatus)]) -> PlayerAccess? {
        let players = statuses.filter { !$0.source.isBrowser }
        if let refused = players.first(where: { $0.status == OSStatus(errAEEventNotPermitted) }) {
            return PlayerAccess(source: refused.source, refused: true)
        }
        return players.first { $0.status == OSStatus(errAEEventWouldRequireUserConsent) }
            .map { PlayerAccess(source: $0.source, refused: false) }
    }

    var message: String {
        refused ? "macOS is blocking access to \(source.rawValue). Choose Connect, then turn it on for Aftertone."
            : "Aftertone can’t see \(source.rawValue) yet. Choose Connect, then Allow."
    }

    static let settings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation")!
}
