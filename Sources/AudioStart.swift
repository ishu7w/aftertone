import Foundation

// Core Audio waits for the first sound while it starts listening to a player, so that happens away from the interface.
// Only the newest start counts. A device that arrives after its start was canceled is closed again.
@MainActor
final class AudioStart<Device> {
    private(set) var running = false
    private var newest = 0

    func begin(_ open: @escaping () throws -> Device, close: @escaping (Device) -> Void, done: @escaping (Result<Device, Error>) -> Void) {
        newest += 1
        running = true
        let number = newest
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try open() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if number == self.newest {
                        self.running = false
                        done(result)
                    } else if case .success(let device) = result {
                        DispatchQueue.global(qos: .utility).async { close(device) }
                    }
                }
            }
        }
    }

    func cancel() {
        newest += 1
        running = false
    }
}
