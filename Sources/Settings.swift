import SwiftUI
import AppKit
import ServiceManagement

enum Page: String, CaseIterable {
    case playing = "Now Playing", island = "Island", lock = "Lock Screen", desktop = "Desktop", lyrics = "Lyrics", sound = "Sound", glow = "Beat Glow", keys = "Keys", headphones = "Headphones", general = "General"
    var icon: String {
        switch self {
        case .playing: return "music.note"
        case .island: return "capsule.fill"
        case .lock: return "lock.fill"
        case .desktop: return "opticaldisc.fill"
        case .lyrics: return "quote.bubble.fill"
        case .sound: return "slider.vertical.3"
        case .glow: return "waveform"
        case .keys: return "keyboard.fill"
        case .headphones: return "airpodspro"
        case .general: return "gearshape.fill"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var media: MediaModel
    @ObservedObject var system: SystemFeatures
    let overlays: OverlayController
    let close: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("soundEnabled") private var soundEnabled = false
    @AppStorage("desktopEnabled") private var desktopEnabled = false
    @AppStorage("keysEnabled") private var keysEnabled = false
    @StoredViewState private var page = Page.playing
    @AppStorage("windowLook") private var look = "Album"
    @AppStorage("lyricsOffset") private var lyricsOffset = 0.0
    @AppStorage("lyricsEnabled") private var lyricsEnabled = false
    @AppStorage("lyricsLocked") private var lyricsLocked = false
    @AppStorage("browserEnabled") private var browserEnabled = false
    @AppStorage("glowColors") private var glowColors = "From the Album"
    @StoredViewState private var feedback = ""
    @StoredViewState private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(.primary.opacity(0.1)).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(page.rawValue).font(.system(size: 21, weight: .bold)).tracking(-0.45).padding(.bottom, 1)
                    content
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(page)
        }
        .frame(width: 600, height: 480)
        .background { background }
        .clipShape(RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(.primary.opacity(0.10)))
        .tint(.blue)
        .preferredColorScheme(look == "White" ? .light : .dark)
        .environment(\.colorScheme, look == "White" ? .light : .dark)
        .onChange(of: browserEnabled) { _, value in media.setBrowserEnabled(value) }
        .onChange(of: lyricsEnabled) { _, value in media.setLyricsEnabled(value) }
        .onExitCommand(perform: close)
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: "opticaldisc.fill").font(.system(size: 19)).foregroundStyle(.secondary)
                Text("Aftertone").font(.system(size: 14, weight: .bold))
            }
            .padding(.leading, 8).padding(.top, 4).padding(.bottom, 8)
            ForEach(Page.allCases, id: \.self) { entry in
                Button {
                    page = entry
                    feedback = ""
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: entry.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 20, height: 20)
                            .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        Text(entry.rawValue).font(.system(size: 13, weight: entry == page ? .semibold : .regular))
                        Spacer(minLength: 0)
                        if (entry == .sound && !soundEnabled) || (entry == .keys && !keysEnabled) {
                            Text("Off").font(.system(size: 11)).foregroundStyle(.secondary.opacity(0.65))
                        }
                    }
                    .padding(.horizontal, 7).frame(height: 30)
                    .background(.primary.opacity(entry == page ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(9).frame(width: 192)
        .background(.black.opacity(0.10))
    }

    @ViewBuilder var background: some View {
        if look == "White" {
            Color(white: 0.94)
        } else if look == "Black" {
            Color(white: 0.09)
        } else if look == "Glass" {
            if reduceTransparency { Color(white: 0.16) } else { Rectangle().fill(.ultraThinMaterial) }
        } else {
            ZStack {
                Color(red: 0.24, green: 0.17, blue: 0.15)
                if let artwork = media.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                        .frame(width: 600, height: 480).clipped().blur(radius: 46).opacity(0.78)
                }
                LinearGradient(colors: [.black.opacity(0.23), Color(red: 0.33, green: 0.26, blue: 0.28).opacity(0.40)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    @ViewBuilder var content: some View {
        switch page {
        case .playing: nowPlaying
        case .island:
            toggle("Island", "The music, the weather and more around the notch", "capsule.fill", "islandEnabled", true)
            label("Style")
            options("Size", "islandSize", "Compact", ["Compact", "Big"])
            options("Look", "islandLook", "Black", ["Black", "Glass", "Album"])
            slider("Extra width", "islandWidth", 0)
            options("Player Cover", "islandCover", "Big Cover", ["Big Cover", "Small Vinyl"])
            toggle("Collapse on Pointer Exit", "Close the expanded Island when the pointer leaves", "cursorarrow", "islandCollapseOnExit", true)
            toggle("Song Name", "Show the title for a moment when a new song starts", "music.note", "islandSongName", true)
            label("Shape")
            options(nil, "islandShape", "Classic", ["Classic", "Floating"])
            label("Pages")
            toggle("Weather", "Current conditions and the next hours", "cloud.sun.fill", "islandWeather")
            toggle("Timer", "Set a countdown in the island", "timer", "islandTimer", true)
            toggle("Notes", "A note to yourself, kept on this Mac", "note.text", "islandNotes", true)
            toggle("Calendar", "Upcoming events", "calendar", "islandCalendar")
            toggle("Mirror", "Open the camera from the island", "camera.fill", "islandMirror")
            label("Videos")
            Toggle("Videos in the Browser", isOn: $browserEnabled).toggleStyle(.switch).padding(10).modifier(Card())
            if browserEnabled {
                Button("Connect Open Browsers") { media.connectBrowsers() }.buttonStyle(.bordered)
                hint("Enable Allow JavaScript from Apple Events in Safari’s Develop menu or Chrome’s View → Developer menu. Aftertone reads the selected tab’s HTML5 video.")
                if let message = media.browserMessage { hint(message) }
            }
        case .lock:
            toggle("Record and Player", "On the lock screen, while music plays", "lock.fill", "lockEnabled")
            Button("Preview Lock Screen") { overlays.showLockPreview() }.buttonStyle(.bordered)
            hint("macOS may hide the player and lyrics behind the login screen.")
            label("While Music Plays")
            lockLyricsToggle
            toggle("Beat Glow on Lock Screen", "Show your selected glow around the display", "waveform", "glowOnLock")
            toggle("Keep Display Awake While Locked", "Keep lyrics and glow visible during playback", "sun.max.fill", "lockEffectsAwake")
            Button("Preview Lock Screen Lyrics") { overlays.showLockLyricsPreview() }.buttonStyle(.bordered)
            label("Sounds")
            toggle("Lock Sound", "A click as your Mac locks", "lock.fill", "lockSound")
            toggle("Unlock Sound", "Light clicks as it unlocks", "lock.open.fill", "unlockSound")
            HStack {
                Button("Preview Lock Sound") { system.previewLockSound(unlock: false) }
                Button("Preview Unlock Sound") { system.previewLockSound(unlock: true) }
            }.buttonStyle(.bordered)
            label("Card")
            toggle("Record", "The vinyl above the card", "opticaldisc.fill", "lockRecord", true)
            options("Glass", "lockGlass", "Liquid", ["Liquid", "Frosted", "Dark"])
        case .desktop:
            toggle("Desktop", "Bring the cover and lyrics behind your windows", "opticaldisc.fill", "desktopEnabled")
            label("Style")
            options(nil, "desktopStyle", "Turntable", ["Turntable", "Sleeve", "Aura", "Lyrics"])
            HStack {
                Button("Show on Desktop") { overlays.showDesktop() }
                    .disabled(!desktopEnabled)
                Button("Hide from Desktop") { overlays.hideDesktop() }
            }.buttonStyle(.bordered)
        case .lyrics:
            LyricsSurface(media: media, fullscreen: false, preview: true)
                .frame(height: 186).clipShape(.rect(cornerRadius: 15))
            label("Style")
            VisualStylePicker(kind: .lyrics)
            hint("Double-click the cover in the lock screen preview to open lyrics.")
            label("Background")
            options(nil, "lyricsBackground", "Black", ["Black", "White", "Cover", "Aura"])
            label("Playback")
            Toggle("Fetch synchronized lyrics", isOn: $lyricsEnabled).toggleStyle(.switch).padding(10).modifier(Card())
            hint("Sends the current track, artist, album and duration to LRCLIB.")
            HStack {
                Button("Open Lyrics") { overlays.showLyrics() }.buttonStyle(.borderedProminent)
                Button("Import Timed Lyrics…") { media.importLyrics() }.buttonStyle(.bordered)
                    .disabled(media.track == nil)
            }
            Label(media.track == nil ? "Play a song before importing lyrics" : "Drop a timed .lrc file here for the current song", systemImage: "square.and.arrow.down")
                .font(.caption).frame(maxWidth: .infinity).padding(14)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary, style: StrokeStyle(dash: [5])))
                .contentShape(Rectangle())
                .dropDestination(for: URL.self) { urls, _ in
                    guard let track = media.track, urls.count == 1, let url = urls.first,
                          url.isFileURL, url.pathExtension.lowercased() == "lrc" else { return false }
                    media.importLyrics(from: url, for: track)
                    return true
                }
            if let message = media.lyricsMessage { hint(message) }
            if media.track == nil, let access = media.access {
                hint(access.message)
                Button("Connect Spotify or Music") { media.connect() }.buttonStyle(.bordered)
            }
            if media.canRetryLyrics {
                Button("Retry Lyrics") { media.retryLyrics() }.buttonStyle(.bordered)
            }
            HStack(spacing: 8) {
                Text("Timing")
                Spacer()
                Slider(value: $lyricsOffset, in: -2...2, step: 0.1).accessibilityLabel("Lyrics timing adjustment")
                Text(lyricsOffset.formatted(.number.precision(.fractionLength(1))) + " s")
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                Button("Reset") { lyricsOffset = 0 }.disabled(abs(lyricsOffset) < 0.01)
            }.padding(11).modifier(Card())
            if !media.lyrics.isEmpty {
                HStack {
                    Text("This song only")
                    Spacer()
                    SongTimingControl(media: media, subtle: false)
                }.padding(.leading, 11).padding(6).modifier(Card())
            }
            label("Text Color")
            options(nil, "lyricsColor", "From the Album", ["From the Album", "White", "Cyan", "Pink", "Green"])
            label("Movement")
            slider("Scatter", "lyricsScatter", 0.35)
            toggle("Cover Inside Words", "The letters become windows onto the album", "textformat.alt", "lyricsCover")
            label("Where")
            lockLyricsToggle
            if lyricsLocked && !lyricsEnabled {
                hint("Turn on Fetch synchronized lyrics for online songs. Imported lyrics are still available.")
            }
            Button("Preview Lock Screen Lyrics") { overlays.showLockLyricsPreview() }.buttonStyle(.bordered)
            toggle("On the Desktop", "The words behind your windows while music plays", "macwindow", "lyricsDesktop")
            toggle("Keep Screen On", "Keep the display awake while lyrics play", "sun.max.fill", "lyricsAwake")
        case .sound:
            toggle("Equalizer", "Shape how your music sounds", "slider.vertical.3", "soundEnabled")
            label("Bands")
            equalizer
            hint(system.soundStatus)
            label("Spotify")
            toggle("Spotify Equalizer", "Experimental · Process Spotify audio on this Mac", "waveform", "spotifyEQEnabled")
            hint(system.spotifyEQStatus)
            Button("Retry Spotify Audio") { system.retrySpotifyEqualizer() }.buttonStyle(.bordered)
        case .glow:
            toggle("Beat Glow", "Light on your screen, flaring to the beat", "waveform", "glowEnabled")
            label("Style")
            VisualStylePicker(kind: .glow, onSelect: system.previewGlow)
            hint("Pick a style to preview it on your screen.")
            label("Light")
            VStack(spacing: 0) {
                StoredSlider(title: "Thickness", key: "glowThickness", fallback: 0.35, range: 0...1, grouped: true, action: system.refresh)
                Divider().padding(.leading, 12)
                StoredSlider(title: "Brightness", key: "glowBrightness", fallback: 0.6, range: 0...1, grouped: true, action: system.refresh)
                Divider().padding(.leading, 12)
                InlineGlowPicker(title: "Motion", key: "glowMotion", values: ["To the Beat", "Steady"], refresh: system.refresh)
                Divider().padding(.leading, 12)
                InlineGlowPicker(title: "Colors", key: "glowColors", values: ["From the Album", "My Own"], refresh: system.refresh)
            }.modifier(Card())
            if glowColors == "My Own" {
                slider("Hue", "glowHue", 0.52)
            }
            toggle("Beat Glow on Lock Screen", "Show your selected glow while music plays and the Mac is locked", "lock.fill", "glowOnLock")
            Button("Preview Glow") { system.previewGlow() }.buttonStyle(.bordered)
            hint(system.glowStatus)
        case .keys:
            toggle("Keyboard Sounds", "A soft sound for every key you press", "keyboard.fill", "keysEnabled")
            options("Sound", "keyStyle", "Office", ["Office", "Retro"], action: system.previewKey)
            toggle("Michael", "A keycap that types along with you", "rectangle.on.rectangle", "keyBuddy")
            Button("Enable Input Monitoring") { system.requestKeyAccess() }.buttonStyle(.bordered)
            KeyTestField()
            hint(system.keyStatus)
        case .headphones:
            toggle("Show in the Island", "Show the connected audio output", "airpodspro", "headphonesEnabled", true)
            label("In the Player")
            options(nil, "headphonesStyle", "360°", ["360°", "Icon"])
            Label(system.outputName, systemImage: system.usingHeadphones ? "headphones" : "speaker.wave.2")
                .font(.system(size: 13, weight: .medium))
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(Card())
        case .general:
            label("Look")
            options(nil, "windowLook", "Album", ["Album", "Black", "White", "Glass"])
            GeneralControls(media: media, shortcuts: media.shortcuts)
            label("Startup")
            Toggle("Open at Login", isOn: Binding(get: { login }, set: { enable in
                do {
                    if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    login = SMAppService.mainApp.status == .enabled
                    feedback = SMAppService.mainApp.status == .requiresApproval ? "Allow Aftertone in Login Items in System Settings." : ""
                } catch { feedback = error.localizedDescription }
            })).toggleStyle(.switch).padding(10).modifier(Card())
            label("Permissions")
            Button("Connect Spotify or Music") { media.connect() }.buttonStyle(.bordered)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(url) }
            }.buttonStyle(.bordered)
            label("About")
            hint("Aftertone \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development") · macOS 14 or later")
            if !feedback.isEmpty { hint(feedback) }
        }
    }

    @ViewBuilder var nowPlaying: some View {
        VStack(spacing: 9) {
            HStack(spacing: 34) {
                ZStack(alignment: .leading) {
                    Image(systemName: "opticaldisc.fill").resizable().frame(width: 58, height: 58)
                        .foregroundStyle(Color(white: 0.09)).offset(x: 18)
                    if let artwork = media.artwork {
                        Image(nsImage: artwork).resizable().scaledToFill().frame(width: 62, height: 62).clipShape(.rect(cornerRadius: 8))
                    } else {
                        Image(systemName: "music.note").font(.system(size: 24))
                            .frame(width: 62, height: 62).background(.primary.opacity(0.10))
                    }
                }.frame(width: 64, height: 62, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(media.track?.title ?? "Nothing Playing").font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Text(media.track?.artist ?? (media.access == nil ? "Play a song in Spotify or Music" : "Not connected")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)

            }
            TimelineView(.animation(minimumInterval: 1, paused: media.track?.isPlaying != true)) { _ in
                let duration = media.track?.duration ?? 0
                VStack(spacing: 2) {
                    PlaybackScrubber(position: media.position, duration: duration, seek: media.seek(to:), step: media.seek(by:))
                    HStack {
                        Text(overlayTime(media.position))
                        Spacer()
                        Text("−" + overlayTime(max(0, duration - media.position)))
                    }.font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 54) {
                transport("backward.fill", "Back", media.previous)
                transport(media.track?.isPlaying == true ? "pause.fill" : "play.fill", media.track?.isPlaying == true ? "Pause" : "Play", media.togglePlayback)
                transport("forward.fill", "Forward", media.next)
            }.padding(.top, 4).disabled(media.track == nil)
            if media.track == nil {
                Button("Connect Spotify or Music") { media.connect() }.buttonStyle(.bordered)
                if let message = media.connectionMessage { hint(message) }
            }
        }.padding(.horizontal, 12).padding(.vertical, 10).modifier(Card())
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            shortcut(.lock, "Lock Screen", "Vinyl and player")
            shortcut(.glow, "Beat Glow", "Screen edges")
            shortcut(.island, "Notch Island", UserDefaults.standard.string(forKey: "islandSize") ?? "Compact")
            shortcut(.desktop, "Desktop", UserDefaults.standard.string(forKey: "desktopStyle") ?? "Turntable")
        }
    }

    func shortcut(_ target: Page, _ title: String, _ subtitle: String) -> some View {
        Button { page = target } label: {
            HStack(spacing: 9) {
                Image(systemName: target.icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.black).frame(width: 30, height: 30).background(.white.opacity(0.8), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .bold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(9).modifier(Card())
        }.buttonStyle(.plain)
    }

    func transport(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 22, weight: .semibold)).frame(width: 28, height: 33)
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private var lockLyricsToggle: some View {
        Toggle(isOn: Binding(get: { lyricsLocked }, set: { enabled in
            if enabled { lyricsEnabled = true }
            lyricsLocked = enabled
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Lyrics on Lock Screen")
                hint("Turning this on also enables online lookup. LRCLIB receives the track, artist, album and duration. Turn off fetching separately in Lyrics.")
            }
        }
        .toggleStyle(.switch)
        .padding(10)
        .modifier(Card())
    }

    func toggle(_ title: String, _ subtitle: String, _ icon: String, _ key: String, _ fallback: Bool = false) -> some View {
        ToggleRow(title: title, subtitle: subtitle, icon: icon, key: key, fallback: fallback, action: system.refresh)
    }

    func options(_ title: String?, _ key: String, _ fallback: String, _ values: [String], action: (() -> Void)? = nil) -> some View {
        OptionRow(title: title, key: key, fallback: fallback, values: values, action: action ?? system.refresh)
    }

    func slider(_ title: String, _ key: String, _ fallback: Double) -> some View {
        StoredSlider(title: title, key: key, fallback: fallback, range: 0...1, action: system.refresh)
    }

    func label(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.7).foregroundStyle(.secondary)
    }

    func hint(_ title: String) -> some View {
        Text(title).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    var equalizer: some View {
        EqualizerControls(refresh: system.refresh)
    }


}

struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content.background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.06)).allowsHitTesting(false))
    }
}

private struct ToggleRow: View {
    let title: String
    let subtitle: String
    let icon: String
    @AppStorage private var value: Bool
    let action: () -> Void
    init(title: String, subtitle: String, icon: String, key: String, fallback: Bool, action: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle; self.icon = icon; self.action = action
        _value = AppStorage(wrappedValue: fallback, key)
    }
    var body: some View {
        Toggle(isOn: $value) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.84))
                    .frame(width: 33, height: 33)
                    .background(.white.opacity(0.84), in: RoundedRectangle(cornerRadius: 9))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).padding(11).frame(maxWidth: .infinity).modifier(Card()).onChange(of: value) { _, _ in action() }
    }
}

private struct OptionRow: View {
    let key: String
    let title: String?
    let values: [String]
    let action: () -> Void
    @AppStorage private var value: String
    init(title: String?, key: String, fallback: String, values: [String], action: @escaping () -> Void) {
        self.key = key; self.title = title; self.values = values; self.action = action
        _value = AppStorage(wrappedValue: fallback, key)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)) }
            HStack(spacing: 3) {
                ForEach(values, id: \.self) { choice in
                    Button {
                        value = choice
                        action()
                    } label: {
                        Text(choice).font(.system(size: 11, weight: value == choice ? .semibold : .regular))
                            .lineLimit(1).padding(.vertical, 7).frame(maxWidth: .infinity)
                            .foregroundStyle(key == "lyricsBackground" && value == choice ? Color.white : Color.primary)
                            .background(key == "lyricsBackground" && value == choice ? Color(red: 1, green: 0.32, blue: 0.48) : .primary.opacity(value == choice ? 0.19 : 0.05), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).accessibilityAddTraits(value == choice ? [.isSelected] : [])
                }
            }
        }.padding(8).modifier(Card())
    }
}

private struct StoredSlider: View {
    let title: String
    let range: ClosedRange<Double>
    let grouped: Bool
    let action: () -> Void
    @AppStorage private var value: Double
    init(title: String, key: String, fallback: Double, range: ClosedRange<Double>, grouped: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.range = range; self.grouped = grouped; self.action = action
        _value = AppStorage(wrappedValue: fallback, key)
    }
    var body: some View {
        HStack {
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: $value, in: range).accessibilityLabel(title)
        }.padding(11).background { if !grouped { RoundedRectangle(cornerRadius: 16).fill(.primary.opacity(0.09)) } }.onChange(of: value) { _, _ in action() }
    }
}

private struct PlaybackScrubber: View {
    let position: Double
    let duration: Double
    let seek: (Double) -> Void
    let step: (Double) -> Void
    @StoredViewState private var drag: Double?
    var body: some View {
        GeometryReader { geometry in
            let ratio = drag ?? (duration > 0 ? min(1, max(0, position / duration)) : 0)
            Capsule().fill(.primary.opacity(0.17))
                .overlay(alignment: .leading) { Capsule().fill(.primary.opacity(0.49)).frame(width: geometry.size.width * ratio) }
                .frame(height: 4).frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    drag = min(1, max(0, event.location.x / max(1, geometry.size.width)))
                }.onEnded { _ in
                    if let drag, duration > 0 { seek(drag * duration) }
                    drag = nil
                })
        }.frame(height: 10)
            .accessibilityLabel("Playback position")
            .accessibilityAdjustableAction { direction in
                guard duration > 0 else { return }
                if direction == .increment { step(5) }
                if direction == .decrement { step(-5) }
            }
    }
}

private struct KeyTestField: View {
    @StoredViewState var text = ""
    var body: some View { TextField("Type here to try the sounds", text: $text).textFieldStyle(.roundedBorder) }
}

private struct EqualizerControls: View {
    let refresh: () -> Void
    let bands = ["Sub", "Low", "Mid", "Presence", "Air"]
    let presets: [(String, [Double])] = [
        ("Flat", [0,0,0,0,0]), ("Bass", [7,5,0,-1,0]), ("Vocal", [-2,-1,3,5,1]),
        ("Bright", [-2,-1,0,4,6]), ("Warm", [3,4,1,-2,-3])
    ]
    var body: some View {
        VStack(spacing: 9) {
            ForEach(bands.indices, id: \.self) { i in
                StoredSlider(title: bands[i], key: "eqBand\(i)", fallback: 0, range: -12...12, action: refresh)
            }
            HStack {
                ForEach(presets, id: \.0) { preset in
                    Button(preset.0) {
                        for (index, gain) in preset.1.enumerated() { UserDefaults.standard.set(gain, forKey: "eqBand\(index)") }
                        refresh()
                    }
                }
            }
        }
    }
}
