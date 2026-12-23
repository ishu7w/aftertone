import Foundation

// Saves power when it is asked for here or by Low Power Mode in macOS.
@MainActor
final class PowerSaving: ObservableObject {
    static let shared = PowerSaving()
    @Published private(set) var on = PowerSaving.wanted

    nonisolated static var wanted: Bool {
        UserDefaults.standard.bool(forKey: "lowPower") || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private init() {
        for name in [UserDefaults.didChangeNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, self.on != Self.wanted { self.on = Self.wanted }
                }
            }
        }
    }
}
