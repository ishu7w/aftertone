import ServiceManagement
import SwiftUI

// The rows every settings page is made of, and the General page.

extension Color {
    // Marks what is on or chosen, everywhere in the window.
    static let aftertone = Color(red: 1, green: 0.32, blue: 0.48)
}

// MARK: Cards and rows

struct Card: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content.frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(scheme == .dark ? 0.085 : 0.78), in: shape)
            // This also cuts off the line above the first row.
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.07)).allowsHitTesting(false))
    }
}

// A heading, a card with rows, and a note about them.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 12).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }.modifier(Card())
            if let note, !note.isEmpty {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12)
            }
        }
    }
}

struct RowFrame: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle().fill(.primary.opacity(0.08)).frame(height: 1).padding(.leading, 12).offset(y: -1)
            }
    }
}

struct RowLabel: View {
    var icon: String?
    let title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 11) {
            if let icon {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Words on the left, buttons or anything else on the right.
struct SettingsRow<Trailing: View>: View {
    var icon: String?
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            RowLabel(icon: icon, title: title, detail: detail)
            trailing.fixedSize()
        }
        .modifier(RowFrame())
    }
}

struct SwitchRow: View {
    var icon: String?
    let title: String
    var detail: String?
    @Binding var on: Bool
    // Plays what the switch is about.
    var listen: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $on) { RowLabel(icon: icon, title: title, detail: detail) }
                .toggleStyle(.switch).controlSize(.small)
            if let listen {
                Button(action: listen) {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 22)
                        .background(.primary.opacity(0.10), in: Circle())
                }
                .buttonStyle(SoftPress(hover: 1.08)).accessibilityLabel("Play " + title).help("Listen")
            }
        }
        .modifier(RowFrame())
    }
}

struct ToggleRow: View {
    let icon: String
    let title: String
    let detail: String
    let listen: (() -> Void)?
    @AppStorage private var on: Bool

    init(_ title: String, _ detail: String, _ icon: String, _ key: String, _ fallback: Bool = false, listen: (() -> Void)? = nil) {
        (self.title, self.detail, self.icon, self.listen) = (title, detail, icon, listen)
        _on = AppStorage(wrappedValue: fallback, key)
    }

    var body: some View { SwitchRow(icon: icon, title: title, detail: detail, on: $on, listen: listen) }
}

struct SliderRow: View {
    let title: String
    let range: ClosedRange<Double>
    var text: ((Double) -> String)?
    @AppStorage private var value: Double

    init(_ title: String, _ key: String, _ fallback: Double = 0, in range: ClosedRange<Double> = 0...1, text: ((Double) -> String)? = nil) {
        (self.title, self.range, self.text) = (title, range, text)
        _value = AppStorage(wrappedValue: fallback, key)
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 84, alignment: .leading)
            Slider(value: $value, in: range).controlSize(.small)
                .accessibilityLabel(title).accessibilityValue(text?(value) ?? value.formatted(.percent.precision(.fractionLength(0))))
            if let text {
                Text(text(value)).font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing).accessibilityHidden(true)
            }
        }
        .modifier(RowFrame())
    }
}

// MARK: Choices

// A few words side by side. The light behind the chosen one glides to the next.
struct Choices: View {
    let name: String
    let values: [String]
    @Binding var chosen: String
    // Takes the whole width of its row.
    var wide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @StoredViewState private var hovered: String?
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                Button { chosen = value } label: {
                    Text(value).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                        .foregroundStyle(.primary.opacity(value == chosen ? 1 : (hovered == value ? 0.85 : 0.6)))
                        .padding(.horizontal, wide ? 4 : 11)
                        .frame(maxWidth: wide ? .infinity : nil).frame(height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? value : (hovered == value ? nil : hovered) }
                .accessibilityAddTraits(value == chosen ? [.isSelected] : [])
                .matchedGeometryEffect(id: value, in: space)
            }
        }
        .background {
            if values.contains(chosen) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(scheme == .dark ? .white.opacity(0.20) : .white)
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.16), radius: 1.5, y: 0.5)
                    .matchedGeometryEffect(id: chosen, in: space, isSource: false)
                    .transition(.opacity)
            }
        }
        .padding(2)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .animation(.smooth(duration: 0.15), value: hovered)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: chosen)
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }
}

// A stored choice. Without a title it fills the row.
struct ChoiceRow: View {
    let title: String?
    let key: String
    let chose: () -> Void
    @AppStorage private var chosen: String

    init(_ title: String?, _ key: String, chose: @escaping () -> Void = {}) {
        (self.title, self.key, self.chose) = (title, key, chose)
        _chosen = AppStorage(wrappedValue: Preferences.choices[key]?.first ?? "", key)
    }

    var body: some View {
        HStack(spacing: 10) {
            if let title { RowLabel(title: title) }
            Choices(name: title ?? "Style", values: Preferences.choices[key] ?? [], chosen: $chosen, wide: title == nil)
        }
        .modifier(RowFrame())
        .onChange(of: chosen) { _, _ in chose() }
    }
}

// Gives a little when pressed. Works on light and dark windows.
struct SoftPress: ButtonStyle {
    var hover: CGFloat = 1

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: SoftPress
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @StoredViewState private var hovering = false

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.95 : (hovering ? style.hover : 1)))
                .opacity(reduceMotion && configuration.isPressed ? 0.6 : 1)
                .animation(.spring(response: 0.26, dampingFraction: 0.62), value: configuration.isPressed)
                .animation(.smooth(duration: 0.18), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

// MARK: General

struct GeneralControls: View {
    @ObservedObject var media: MediaModel
    @ObservedObject var shortcuts: PlaybackShortcuts
    @AppStorage("playbackShortcuts") private var keys = false
    @AppStorage("displayID") private var display = ""
    @StoredViewState private var screens = NSScreen.screens
    @StoredViewState private var login = false
    @StoredViewState private var loginNote = ""
    @StoredViewState private var fileNote = ""

    var body: some View {
        SettingsGroup(title: "Look") { ChoiceRow(nil, "windowLook") }
        SettingsGroup(title: "Aftertone", note: [loginNote, shortcuts.message].filter { !$0.isEmpty }.joined(separator: "\n")) {
            SwitchRow(icon: "power", title: "Open at Login", detail: "Waits in the menu bar", on: Binding(get: { login }, set: setLogin))
                // The switch in System Settings can change it too.
                .onAppear(perform: readLogin)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in readLogin() }
            ToggleRow("Low Power Mode", "Calmer movement and fewer checks. Also on while your Mac is in Low Power Mode", "leaf.fill", "lowPower")
            SwitchRow(icon: "command", title: "Playback Shortcuts", detail: "In every app: ⌃⌥⌘ and ← for previous, Space for play or pause, → for next", on: $keys)
                .onChange(of: keys) { _, on in shortcuts.configure(enabled: on, media: media) }
            SettingsRow(icon: "display", title: "Display", detail: "For the Island, the desktop scene and previews") { displays }
        }
        SettingsGroup(title: "Access") {
            SettingsRow(icon: "music.note", title: "Spotify and Music", detail: media.access?.message ?? "Reads the song and controls playback") {
                Button("Connect") { media.connect() }
            }
            SettingsRow(icon: "hand.raised.fill", title: "Permissions", detail: "Audio, calendar, camera, location and keys") {
                Button("Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(url) }
                }
            }
        }
        SettingsGroup(title: "Settings File", note: fileNote) {
            SettingsRow(icon: "doc.fill", title: "Styles and Layout", detail: "Notes and access stay on this Mac") {
                HStack(spacing: 6) {
                    Button("Import…") { fileNote = Preferences.transfer(export: false) }
                    Button("Export…") { fileNote = Preferences.transfer(export: true) }
                }
            }
        }
        Text("Aftertone \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development") · macOS 14 or later")
            .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }

    private var displays: some View {
        Picker("Display", selection: $display) {
            Text("Automatic").tag("")
            ForEach(screens.filter { !$0.aftertoneID.isEmpty }, id: \.aftertoneID) { screen in
                Text(screen.localizedName).tag(screen.aftertoneID)
            }
            if !display.isEmpty && !screens.contains(where: { $0.aftertoneID == display }) {
                Text("Not connected").tag(display)
            }
        }
        .labelsHidden().frame(maxWidth: 150)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
    }

    private func readLogin() { login = SMAppService.mainApp.status == .enabled }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginNote = SMAppService.mainApp.status == .requiresApproval ? "Allow Aftertone in Login Items in System Settings." : ""
        } catch { loginNote = error.localizedDescription }
        readLogin()
    }
}
