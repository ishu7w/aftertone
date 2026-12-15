import SwiftUI

struct GeneralControls: View {
    let media: MediaModel
    @ObservedObject var shortcuts: PlaybackShortcuts
    @AppStorage("playbackShortcuts") private var enabled = false
    @AppStorage("lowPower") private var lowPower = false
    @AppStorage("displayID") private var display = ""
    @StoredViewState private var screens = NSScreen.screens
    @StoredViewState private var feedback = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Player display", selection: $display) {
                Text("Automatic").tag("")
                ForEach(screens.filter { !$0.aftertoneID.isEmpty }, id: \.aftertoneID) { screen in
                    Text(screen.localizedName).tag(screen.aftertoneID)
                }
                if !display.isEmpty && !screens.contains(where: { $0.aftertoneID == display }) {
                    Text("Disconnected · using automatic").tag(display)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                screens = NSScreen.screens
            }
            Text("Moves the Island, desktop scene and newly opened previews. Beat Glow uses all displays.")
            Divider()
            Toggle("Low Power Mode", isOn: $lowPower).toggleStyle(.switch)
            Text("Reduce animation and playback refresh rates.")
            Divider()
            Toggle("Global playback shortcuts", isOn: $enabled).toggleStyle(.switch)
                .onChange(of: enabled) { _, on in shortcuts.configure(enabled: on, media: media) }
            Text("Hold ⌃⌥⌘ and press ← for previous, Space for play or pause, or → for next.")
            if !shortcuts.message.isEmpty { Text(shortcuts.message).foregroundStyle(.orange) }
            Divider()
            HStack {
                Button("Export Settings…") { feedback = Preferences.transfer(export: true) }
                Button("Import Settings…") { feedback = Preferences.transfer(export: false) }
            }
            Text("Appearance and layout only. Notes, playback access and device settings stay on this Mac.")
            if !feedback.isEmpty { Text(feedback) }
        }
        .font(.caption)
        .padding(12).modifier(Card())
    }
}
