import Foundation

// Players announce changes system-wide. Any process can post these names, so treat them only as a cue to read the player.
@MainActor
final class PlayerSignals: NSObject {
    private let names: [String]
    private let handler: () -> Void
    private var observing = false

    init(names: [String], handler: @escaping () -> Void) {
        self.names = names
        self.handler = handler
    }

    func start() {
        guard !observing else { return }
        observing = true
        for name in names {
            // Aftertone is usually in the background, where the default behavior can hold signals back.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(received), name: .init(name), object: nil,
                suspensionBehavior: .deliverImmediately)
        }
    }

    func stop() {
        guard observing else { return }
        observing = false
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func received() { handler() }
}
