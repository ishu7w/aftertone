import SwiftUI
import AppKit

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
    // The switch that turns the whole feature on.
    var main: (key: String, fallback: Bool)? {
        switch self {
        case .island: return ("islandEnabled", true)
        case .lock: return ("lockEnabled", false)
        case .desktop: return ("desktopShown", false)
        case .sound: return ("soundEnabled", false)
        case .glow: return ("glowEnabled", false)
        case .keys: return ("keysEnabled", false)
        case .headphones: return ("headphonesEnabled", true)
        case .playing, .lyrics, .general: return nil
        }
    }
}

struct SettingsView: View {
    @ObservedObject var media: MediaModel
    @ObservedObject var system: SystemFeatures
    let overlays: OverlayController
    let close: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var page = Page.playing
    // False while the window is closed or covered.
    @StoredViewState private var seen = false
    @AppStorage("windowLook") private var look = "Album"
    @AppStorage("soundEnabled") private var soundEnabled = false
    @AppStorage("spotifyEQEnabled") private var spotifySound = false
    @AppStorage("keysEnabled") private var keysEnabled = false
    @AppStorage("lyricsStyle") private var lyricsStyle = "Lines"
    @AppStorage("lyricsEnabled") private var lyricsEnabled = false
    @AppStorage("lyricsLocked") private var lyricsLocked = false
    @AppStorage("browserEnabled") private var browserEnabled = false
    @AppStorage("glowColors") private var glowColors = "From the Album"
    @AppStorage("glowHue") private var glowHue = 0.52
    @FocusState private var inSidebar: Bool
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(.primary.opacity(0.1)).frame(width: 1)
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(page.rawValue).font(.system(size: 21, weight: .bold)).tracking(-0.45)
                            .padding(.bottom, -4).accessibilityAddTraits(.isHeader)
                        content
                    }
                    .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(page)
                // Only the page itself moves. An animation here would also throw the marks inside it around.
                .transition(arrival)
            }
        }
        .frame(width: 600, height: 480)
        .background { background }
        .background { WindowSight { seen = $0 } }
        .clipShape(RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(.primary.opacity(0.10)))
        .tint(.aftertone)
        .preferredColorScheme(look == "White" ? .light : .dark)
        .environment(\.colorScheme, look == "White" ? .light : .dark)
        .onChange(of: browserEnabled) { _, value in media.setBrowserEnabled(value) }
        .onChange(of: lyricsEnabled) { _, value in media.setLyricsEnabled(value) }
        .onExitCommand(perform: close)
    }

    // A new page rises a little into place, after the old one is gone.
    private var arrival: AnyTransition {
        let gone = AnyTransition.opacity.animation(.easeOut(duration: 0.1))
        guard !reduceMotion else { return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.15)), removal: gone) }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)).animation(.smooth(duration: 0.3).delay(0.05)), removal: gone)
    }

    // MARK: Window

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: "opticaldisc.fill").font(.system(size: 19)).foregroundStyle(.secondary)
                Text("Aftertone").font(.system(size: 14, weight: .bold))
            }
            // Clear of the close button.
            .padding(.leading, 8).padding(.top, 24).padding(.bottom, 8)
            .accessibilityHidden(true)
            ForEach(Page.allCases, id: \.self) { entry in
                SidebarRow(page: entry, chosen: entry == page) {
                    page = entry
                    inSidebar = true
                }
                .matchedGeometryEffect(id: entry, in: space)
            }
            Spacer(minLength: 0)
        }
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(look == "White" ? 0.09 : 0.15))
                .matchedGeometryEffect(id: page, in: space, isSource: false)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: page)
        .padding(9).frame(width: 192)
        .background(.black.opacity(look == "White" ? 0.035 : 0.12))
        // The arrow keys walk through the pages.
        .focusable().focusEffectDisabled().focused($inSidebar)
        .onMoveCommand { direction in
            let pages = Page.allCases, place = pages.firstIndex(of: page)! + (direction == .down ? 1 : direction == .up ? -1 : 0)
            if pages.indices.contains(place) { page = pages[place] }
        }
        .onAppear { inSidebar = true }
        .accessibilityElement(children: .contain).accessibilityLabel("Pages")
    }

    @ViewBuilder private var background: some View {
        switch look {
        case "White": Color(white: 0.945)
        case "Black": Color(white: 0.09)
        case "Glass":
            if reduceTransparency { Color(white: 0.16) } else { Rectangle().fill(.ultraThinMaterial) }
        default:
            ZStack {
                LinearGradient(colors: [Color(red: 0.21, green: 0.18, blue: 0.21), Color(red: 0.11, green: 0.10, blue: 0.12)], startPoint: .top, endPoint: .bottom)
                if media.artwork != nil {
                    ArtworkFlowBackdrop(artwork: media.artwork, playing: false, size: CGSize(width: 600, height: 480))
                        .overlay(.black.opacity(0.36))
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.6), value: media.artwork == nil)
        }
    }

    // MARK: Pages

    @ViewBuilder private var content: some View {
        switch page {
        case .playing: playing
        case .island: island
        case .lock: lock
        case .desktop: desktop
        case .lyrics: lyrics
        case .sound: sound
        case .glow: glow
        case .keys: keys
        case .headphones: headphones
        case .general: GeneralControls(media: media, shortcuts: media.shortcuts)
        }
    }

    @ViewBuilder private var playing: some View {
        NowPlayingCard(media: media, seen: seen)
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                FeatureTile("Island", .island, style: "islandSize") { page = .island }
                FeatureTile("Beat Glow", .glow, style: "glowStyle") { page = .glow }
            }
            GridRow {
                FeatureTile("Desktop Scene", .desktop, style: "desktopStyle") { page = .desktop }
                Tile(icon: Page.lyrics.icon, title: "Open Lyrics", detail: lyricsStyle, act: overlays.showLyrics) { page = .lyrics }
            }
        }
    }

    @ViewBuilder private var island: some View {
        SettingsGroup {
            ToggleRow("Island", "Your music around the notch", "capsule.fill", "islandEnabled", true)
            ToggleRow("Close on Its Own", "As soon as the pointer leaves the open Island", "cursorarrow", "islandCollapseOnExit", true)
        }
        SettingsGroup(title: "Style") {
            ChoiceRow("Size", "islandSize")
            ChoiceRow("Look", "islandLook")
            ChoiceRow("Shape", "islandShape")
            ChoiceRow("Cover", "islandCover")
            SliderRow("Extra Width", "islandWidth")
        }
        SettingsGroup(title: "In the Closed Island", note: lyricsEnabled ? nil : "For the words of online songs, turn on Find Lyrics Online in Lyrics.") {
            ToggleRow("Song Name", "Shows for a moment when a new song starts", "music.note", "islandSongName", true)
            ToggleRow("Live Lyrics", "The line being sung, under the notch", "quote.bubble.fill", "islandLyrics", true)
            ToggleRow("Swipe to Change Songs", "Swipe left or right with two fingers on the closed Island", "hand.draw.fill", "islandSwipe", true)
        }
        SettingsGroup(title: "Pages") {
            ToggleRow("Timer", "A countdown you can pause or give another minute", "timer", "islandTimer", true)
            ToggleRow("Weather", "The weather now and in the next six hours", "cloud.sun.fill", "islandWeather")
            ToggleRow("Calendar", "What is coming up in the next 24 hours", "calendar", "islandCalendar")
            ToggleRow("Notes", "A note to yourself, kept on this Mac", "note.text", "islandNotes", true)
            ToggleRow("Mirror", "A quick look in the camera. Nothing is recorded", "camera.fill", "islandMirror")
        }
        SettingsGroup(title: "Videos", note: browserEnabled ? "First allow JavaScript from Apple Events, in Safari’s Develop menu or in Chrome under View, Developer. Aftertone reads the video in the selected tab." : nil) {
            SwitchRow(icon: "play.rectangle.fill", title: "Videos in the Browser", detail: "Show and control them like songs, in Safari and Chrome", on: $browserEnabled)
            if browserEnabled {
                SettingsRow(icon: "safari.fill", title: "Open Browsers", detail: media.browserMessage ?? "Aftertone needs your permission once") {
                    Button("Connect") { media.connectBrowsers() }
                }
            }
        }
    }

    @ViewBuilder private var lock: some View {
        SettingsGroup {
            ToggleRow("Record and Player", "On the lock screen while music plays", "lock.fill", "lockEnabled")
            ToggleRow("Record", "The turning record above the player", "opticaldisc.fill", "lockRecord", true)
            ChoiceRow("Glass", "lockGlass")
            SettingsRow(icon: "eye.fill", title: "Preview", detail: "macOS may cover the real one with its login window") {
                Button("Show") { overlays.showLockPreview() }
            }
        }
        SettingsGroup(title: "While Music Plays", note: Self.lookup) {
            lockLyrics
            SettingsRow(icon: "eye.fill", title: "Lyrics Preview", detail: "How the words look on the lock screen") {
                Button("Show") { overlays.showLockLyricsPreview() }
            }
            ToggleRow("Beat Glow", "Your glow around the locked screen", "waveform", "glowOnLock")
            ToggleRow("Keep Display Awake", "So lyrics and glow stay visible while locked", "sun.max.fill", "lockEffectsAwake")
        }
        SettingsGroup(title: "Sounds") {
            ToggleRow("Lock Sound", "A click as your Mac locks", "lock.fill", "lockSound") { system.previewLockSound(unlock: false) }
            ToggleRow("Unlock Sound", "Light clicks as it unlocks", "lock.open.fill", "unlockSound") { system.previewLockSound(unlock: true) }
        }
    }

    private static let lookup = "Finding lyrics sends the song’s title, artist, album and length to LRCLIB."

    private var lockLyrics: some View {
        SwitchRow(icon: "quote.bubble.fill", title: "Lyrics on Lock Screen", detail: "Also turns on Find Lyrics Online", on: Binding(get: { lyricsLocked }, set: { on in
            if on { lyricsEnabled = true }
            lyricsLocked = on
        }))
    }

    @ViewBuilder private var desktop: some View {
        SettingsGroup(note: "It shows while Spotify or Music has a song. A click on the cover in the open Island does the same.") {
            ToggleRow("Desktop Scene", "The song on your desktop, behind every window", "opticaldisc.fill", "desktopShown")
        }
        SettingsGroup(title: "Style") { VisualStylePicker(.desktop, artwork: media.artwork) }
    }

    @ViewBuilder private var lyrics: some View {
        ZStack {
            Color.black
            // The sample sings only for songs without words. Real ones stand still with the music.
            if seen { LyricsSurface(media: media, fullscreen: false, preview: media.lyrics.isEmpty, restsWhenCovered: true) }
        }
        .frame(height: 186).clipShape(.rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.10)))
        SettingsGroup(title: "Style") {
            VisualStylePicker(.lyrics)
            ChoiceRow("Background", "lyricsBackground")
        }
        SettingsGroup(title: "Words") {
            ChoiceRow(nil, "lyricsColor")
            if lyricsStyle == "Stars" { SliderRow("Scatter", "lyricsScatter", 0.35) }
            if ["Stars", "Big Words", "Lens"].contains(lyricsStyle) {
                ToggleRow("Cover Inside Words", "The letters become windows onto the cover", "textformat.alt", "lyricsCover")
            }
        }
        SettingsGroup(title: "Full Screen") {
            SettingsRow(icon: "arrow.up.left.and.arrow.down.right", title: "Full-Screen Lyrics", detail: "Move the pointer to see the player") {
                Button("Open") { overlays.showLyrics() }.buttonStyle(.borderedProminent)
            }
            LyricsKeys()
        }
        SettingsGroup(title: "Finding Lyrics", note: Self.lookup + " What it finds stays on this Mac, so it shows at once next time, even offline.") {
            SwitchRow(icon: "magnifyingglass", title: "Find Lyrics Online", detail: "Timed lyrics for the songs you play", on: $lyricsEnabled)
            if let message = media.lyricsMessage ?? (media.track == nil ? media.access?.message : nil) {
                SettingsRow(icon: "info", title: message) {
                    if media.canRetryLyrics { Button("Try Again") { media.retryLyrics() } }
                    if media.track == nil { Button("Connect") { media.connect() } }
                }
            }
            LyricsImport(media: media)
            SettingsRow(icon: "tray.full.fill", title: "Saved Lyrics", detail: "Only those found online. Your imports stay") {
                Button("Clear") { media.forgetSavedLyrics() }
            }
        }
        SettingsGroup(title: "Timing", note: "Move the words earlier or later if they do not match the music.") {
            SliderRow("Every Song", "lyricsOffset", in: -2...2, text: SongTiming.label)
            if !media.lyrics.isEmpty { SongTimingRow(media: media) }
        }
        SettingsGroup(title: "Elsewhere") {
            ToggleRow("Lyrics on the Desktop", "Behind your windows while music plays", "macwindow", "lyricsDesktop")
            lockLyrics
            ToggleRow("Keep Screen On", "Only while lyrics are on screen and music plays", "sun.max.fill", "lyricsAwake")
        }
    }

    @ViewBuilder private var sound: some View {
        SettingsGroup(note: system.soundStatus) {
            ToggleRow("Equalizer", "Shape how your music sounds", "slider.vertical.3", "soundEnabled")
        }
        EqualizerControls().disabled(!soundEnabled).opacity(soundEnabled ? 1 : 0.5)
            .animation(.smooth(duration: 0.2), value: soundEnabled)
        SettingsGroup(title: "Spotify", note: system.spotifyEQStatus) {
            ToggleRow("Spotify Equalizer", "Experimental. Changes Spotify’s sound on this Mac", "waveform", "spotifyEQEnabled")
            if soundEnabled && spotifySound {
                SettingsRow(icon: "arrow.clockwise", title: "No Sound or No Change?", detail: "Start the equalizer again") {
                    Button("Try Again") { system.retrySpotifyEqualizer() }
                }
            }
        }
    }

    @ViewBuilder private var glow: some View {
        SettingsGroup(note: system.glowStatus) {
            ToggleRow("Beat Glow", "Light at the screen edges, moving to the beat", "waveform", "glowEnabled")
            if system.glowHearsNothing {
                SettingsRow(icon: "hand.raised.fill", title: "Let Aftertone Hear Your Music", detail: "Turn on Aftertone under System Audio Recording") {
                    Button("Open Settings") { PrivacyPane.sound.open() }
                }
            }
        }
        SettingsGroup(title: "Style", note: "Choose a style to see it on your screen for a moment.") {
            VisualStylePicker(.glow, chose: system.previewGlow)
        }
        SettingsGroup(title: "Light") {
            SliderRow("Thickness", "glowThickness", 0.35)
            SliderRow("Brightness", "glowBrightness", 0.6)
            ChoiceRow("Motion", "glowMotion")
            ChoiceRow("Colors", "glowColors")
            if glowColors == "My Own" { SliderRow("Hue", "glowHue", 0.52).tint(Color(hue: glowHue, saturation: 0.68, brightness: 1)) }
            SettingsRow(title: "Preview", detail: "Two seconds on your screen") {
                Button("Show") { system.previewGlow() }
            }
        }
        SettingsGroup(title: "Lock Screen") {
            ToggleRow("Beat Glow on Lock Screen", "While music plays and your Mac is locked", "lock.fill", "glowOnLock")
        }
    }

    @ViewBuilder private var keys: some View {
        SettingsGroup {
            ToggleRow("Keyboard Sounds", "A soft sound for every key you press", "keyboard.fill", "keysEnabled")
            ChoiceRow("Sound", "keyStyle", chose: system.previewKey)
            KeyTestField(ready: keysEnabled)
        }
        SettingsGroup {
            ToggleRow("Michael", "A keycap in the corner that types along with you", "rectangle.on.rectangle", "keyBuddy")
        }
        SettingsGroup(title: "Access", note: "Aftertone never saves or sends what you type.") {
            SettingsRow(icon: "hand.raised.fill", title: "Input Monitoring", detail: system.keyStatus.isEmpty ? "Lets keys sound in other apps too" : system.keyStatus) {
                Button("Allow") { system.requestKeyAccess() }
            }
        }
    }

    @ViewBuilder private var headphones: some View {
        SettingsGroup(note: "With 360°, the icon turns once when the player opens.") {
            ToggleRow("Show in the Island", "The headphones you are listening on", "airpodspro", "headphonesEnabled", true)
            ChoiceRow("In the Player", "headphonesStyle")
        }
        SettingsGroup(title: "Playing On") {
            RowLabel(icon: system.outputIcon, title: system.outputName, detail: system.usingHeadphones ? "Headphones" : "Connect headphones to see them in the Island")
                .modifier(RowFrame())
        }
    }
}

private struct SidebarRow: View {
    let page: Page
    let chosen: Bool
    let open: () -> Void
    @StoredViewState private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: page.icon).font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 20)
                    .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(page.rawValue).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
                if let main = page.main { OnDot(key: main.key, fallback: main.fallback) }
            }
            .foregroundStyle(.primary.opacity(chosen ? 1 : 0.8))
            .padding(.horizontal, 7).frame(height: 30)
            .background(.primary.opacity(hovering && !chosen ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

// A small light beside everything that is switched on.
private struct OnDot: View {
    @AppStorage private var on: Bool

    init(key: String, fallback: Bool) { _on = AppStorage(wrappedValue: fallback, key) }

    var body: some View {
        Circle().fill(Color.aftertone).frame(width: 5, height: 5).padding(.trailing, 4)
            .scaleEffect(on ? 1 : 0.2).opacity(on ? 1 : 0)
            .animation(.smooth(duration: 0.2), value: on)
            .accessibilityElement().accessibilityLabel(on ? "On" : "Off")
    }
}

// MARK: Now Playing

private struct NowPlayingCard: View {
    @ObservedObject var media: MediaModel
    let seen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var hovering = false
    @StoredViewState private var colors = Colors(nil)

    // The card is dark in every look of the window, so the player reads the same everywhere.
    private struct Colors {
        var tint = Color.white, top = Color(white: 0.21), bottom = Color(white: 0.11)

        @MainActor init(_ artwork: NSImage?) {
            guard let palette = albumPalette(artwork) else { return }
            // Grays look lighter than strong colors, so they become darker.
            func shade(_ color: NSColor, _ level: CGFloat) -> Color {
                let color = color.inRGB, saturation = color.saturationComponent
                return Color(hue: color.hueComponent, saturation: saturation, brightness: color.brightnessComponent * level * (1 + saturation))
            }
            (tint, top, bottom) = (Color(nsColor: palette.primary.onBlack), shade(palette.primary, 0.22), shade(palette.companion, 0.11))
        }
    }

    var body: some View {
        ZStack {
            if let track = media.track { player(track).transition(.opacity) } else { nothing.transition(.opacity) }
        }
        .frame(height: 272)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [colors.top, colors.bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.10)).allowsHitTesting(false))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.3), value: media.track == nil)
        .onHover { hovering = $0 }
        .onChange(of: media.artwork, initial: true) { _, artwork in
            withAnimation(.smooth(duration: 0.6)) { colors = Colors(artwork) }
        }
        .onChange(of: watches, initial: true) { before, on in if before || on { media.setOptionsVisible(on) } }
        .onDisappear { media.setOptionsVisible(false) }
    }

    // Volume, shuffle and repeat can change in the player too. They are read while music plays or the pointer is near.
    private var watches: Bool {
        guard seen, let track = media.track else { return false }
        return track.isPlaying || hovering || media.options == nil
    }

    private func player(_ track: MediaTrack) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                cover(track)
                VStack(alignment: .leading, spacing: 3) {
                    name(track.title, 17, .bold, 1, moving: track.isPlaying)
                    name(track.artist, 13, .medium, 0.66, moving: track.isPlaying)
                    HStack(spacing: 7) {
                        IslandPlaybackBars(playing: track.isPlaying && seen, tint: colors.tint)
                        Text(track.source.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.top, 7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(track.id).transition(.takingTurns)
            }
            .animation(.smooth(duration: 0.3), value: track.id)
            Spacer(minLength: 0)
            if seen { IslandSeekBar(media: media, tint: colors.tint) }
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                PlayerMode(media: media, shuffle: true, tint: colors.tint)
                Button(action: media.previous) { Image(systemName: "backward.fill") }
                    .buttonStyle(IslandPress(size: 40, icon: 19)).accessibilityLabel("Back").help("Back")
                Button(action: media.togglePlayback) {
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace.offUp))
                        .offset(x: track.isPlaying ? 0 : 1)
                }
                .animation(.snappy(duration: 0.25), value: track.isPlaying)
                .buttonStyle(IslandPress(size: 44, icon: 18, solid: true))
                .accessibilityLabel(track.isPlaying ? "Pause" : "Play").help(track.isPlaying ? "Pause" : "Play")
                Button(action: media.next) { Image(systemName: "forward.fill") }
                    .buttonStyle(IslandPress(size: 40, icon: 19)).accessibilityLabel("Forward").help("Forward")
                PlayerMode(media: media, shuffle: false, tint: colors.tint)
            }
            if !track.source.isBrowser {
                Spacer(minLength: 0)
                IslandVolume(media: media).frame(width: 236)
            }
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 13)
        .background(StillGround())
    }

    // The record comes out of its sleeve to play.
    private func cover(_ track: MediaTrack) -> some View {
        ZStack(alignment: .leading) {
            SpinningRecord(artwork: media.artwork, size: 108, turning: track.isPlaying && seen && !reduceMotion)
                .background { RecordShadow() }
                .offset(x: track.isPlaying ? 54 : 26)
                .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.78), value: track.isPlaying)
            ZStack {
                OverlayArtwork(artwork: media.artwork, size: 116)
                    .id(media.artwork.map(ObjectIdentifier.init)).transition(.opacity)
            }
            .animation(.smooth(duration: 0.5), value: media.artwork.map(ObjectIdentifier.init))
            // A song without a cover still has a solid sleeve.
            .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.35), radius: 8, x: 2, y: 4)
        }
        .frame(width: 162, height: 116, alignment: .leading)
    }

    // Long names glide only while music plays.
    @ViewBuilder private func name(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ opacity: Double, moving: Bool) -> some View {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        if moving && seen {
            Marquee(text: text, font: font, opacity: opacity)
        } else {
            Text(text).font(Font(font)).foregroundStyle(.white.opacity(opacity)).lineLimit(1)
                .frame(height: ceil(font.ascender - font.descender) + 1)
        }
    }

    private var nothing: some View {
        VStack(spacing: 5) {
            OverlayRecord(artwork: nil, size: 92).background { RecordShadow() }.padding(.bottom, 12)
            Text(media.access == nil ? "Nothing Playing" : "Not Connected").font(.system(size: 15, weight: .bold))
            Text(media.access?.message ?? "Play a song in Spotify or Music.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if media.access != nil {
                Button("Connect") { media.connect() }.buttonStyle(IslandPill(solid: true)).padding(.top, 7)
            }
        }
        .padding(.horizontal, 40)
    }
}

// Shuffle or repeat, with a dot under it while it is on.
struct PlayerMode: View {
    @ObservedObject var media: MediaModel
    let shuffle: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let track = media.track, !track.source.isBrowser {
            let options = media.options
            let on = shuffle ? options?.shuffle == true : options.map { $0.repeats != .off } ?? false
            Button {
                guard let options else { return }
                media.change(shuffle ? .shuffle(!options.shuffle) : .repeats(options.repeats.next(for: track.source)))
            } label: {
                Image(systemName: shuffle ? "shuffle" : (options?.repeats == .one ? "repeat.1" : "repeat"))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(on ? tint : .white.opacity(0.5))
                    .overlay(alignment: .bottom) {
                        Circle().fill(tint).frame(width: 3.5, height: 3.5).offset(y: 6)
                            .scaleEffect(on ? 1 : 0.01).opacity(on ? 1 : 0)
                    }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: on)
            .buttonStyle(IslandPress(size: 30, icon: 13))
            .disabled(options == nil)
            .accessibilityLabel(shuffle ? "Shuffle" : "Repeat")
            .accessibilityValue(shuffle ? (on ? "On" : "Off") : options?.repeats.rawValue ?? "Off")
            .help(shuffle ? "Shuffle" : "Repeat")
        }
    }
}

// A click switches the feature. The arrow leads to its page.
private struct FeatureTile: View {
    let title: String
    let icon: String
    let open: () -> Void
    @AppStorage private var on: Bool
    @AppStorage private var style: String

    init(_ title: String, _ page: Page, style: String, open: @escaping () -> Void) {
        (self.title, self.icon, self.open) = (title, page.icon, open)
        _on = AppStorage(wrappedValue: page.main?.fallback ?? false, page.main?.key ?? "")
        _style = AppStorage(wrappedValue: "", style)
    }

    var body: some View {
        Tile(icon: icon, title: title, detail: on ? (style.isEmpty ? "On" : "On · " + style) : "Off", lit: on, act: { on.toggle() }, open: open)
    }
}

private struct Tile: View {
    let icon: String
    let title: String
    let detail: String
    var lit = false
    let act: () -> Void
    let open: () -> Void
    @StoredViewState private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: act) {
                HStack(spacing: 9) {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(lit ? .white : .primary.opacity(0.8))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(.primary.opacity(0.12)))
                        .background(Circle().fill(Color.aftertone.gradient).opacity(lit ? 1 : 0))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12.5, weight: .semibold))
                        Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10).frame(height: 52)
            }
            .buttonStyle(SoftPress())
            .accessibilityLabel(title).accessibilityValue(detail)
            Button(action: open) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.primary.opacity(hovering ? 0.7 : 0.3)).frame(width: 30, height: 52)
            }
            .buttonStyle(SoftPress(hover: 1.15)).accessibilityLabel("Settings for " + title).help("Settings")
        }
        .background(.primary.opacity(hovering ? 0.05 : 0))
        .modifier(Card())
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.18), value: hovering)
        .animation(.smooth(duration: 0.2), value: lit)
    }
}

// MARK: Pieces of pages

// The keys of the full-screen lyrics, as they look on the keyboard.
private struct LyricsKeys: View {
    private static let keys: [(caps: [String], action: String)] = [
        (["Space"], "Play or pause"), (["S"], "Style"),
        (["←", "→"], "Five seconds"), (["B"], "Background"),
        (["⌘ ←", "⌘ →"], "Change song"), (["−", "+"], "Timing"),
        (["Click"], "Jump to a line in Lines"), (["Esc"], "Close")
    ]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    entry(Self.keys[row * 2])
                    entry(Self.keys[row * 2 + 1])
                }
            }
        }
        .modifier(RowFrame())
    }

    private func entry(_ key: (caps: [String], action: String)) -> some View {
        HStack(spacing: 4) {
            ForEach(key.caps, id: \.self) { cap in
                Text(cap).font(.system(size: 10.5, weight: .semibold)).fixedSize()
                    .padding(.horizontal, 6).frame(minWidth: 21).frame(height: 20)
                    .background(.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(.primary.opacity(0.10)))
            }
            Text(key.action).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// Takes a timed file from a button or dropped onto the row.
private struct LyricsImport: View {
    @ObservedObject var media: MediaModel
    @StoredViewState private var aimed = false

    var body: some View {
        SettingsRow(icon: "square.and.arrow.down", title: "Import Timed Lyrics",
                    detail: media.track == nil ? "Play the song first" : "Choose an .lrc file for this song, or drop it here") {
            Button("Choose…") { media.importLyrics() }.disabled(media.track == nil)
        }
        .background(Color.aftertone.opacity(aimed ? 0.25 : 0))
        .animation(.smooth(duration: 0.15), value: aimed)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let track = media.track, urls.count == 1, let url = urls.first,
                  url.isFileURL, url.pathExtension.lowercased() == "lrc" else { return false }
            media.importLyrics(from: url, for: track)
            return true
        } isTargeted: { aimed = $0 && media.track != nil }
    }
}

private struct SongTimingRow: View {
    @ObservedObject var media: MediaModel

    var body: some View {
        SettingsRow(title: "This Song Only") {
            HStack(spacing: 6) {
                if media.songTiming != 0 { Button("Reset") { media.adjustSongTiming(by: nil) } }
                Text(SongTiming.label(media.songTiming)).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                    .accessibilityLabel("Timing for this song").accessibilityValue(SongTiming.label(media.songTiming))
                Button("Later") { media.adjustSongTiming(by: -0.1) }.help("Show lyrics later for this song")
                Button("Earlier") { media.adjustSongTiming(by: 0.1) }.help("Show lyrics earlier for this song")
            }
            .buttonRepeatBehavior(.enabled)
        }
    }
}

private struct KeyTestField: View {
    let ready: Bool
    @StoredViewState private var text = ""

    var body: some View {
        TextField(ready ? "Type here to hear them" : "Turn on Keyboard Sounds to try them here", text: $text)
            .textFieldStyle(.plain).font(.system(size: 13)).disabled(!ready)
            .padding(.horizontal, 9).frame(height: 28)
            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .modifier(RowFrame())
    }
}

struct EqualizerControls: View {
    static let bands = ["Sub", "Low", "Mid", "Presence", "Air"]
    static let presets: [(name: String, gains: [Double])] = [
        ("Flat", [0, 0, 0, 0, 0]), ("Bass", [7, 5, 0, -1, 0]), ("Vocal", [-2, -1, 3, 5, 1]),
        ("Bright", [-2, -1, 0, 4, 6]), ("Warm", [3, 4, 1, -2, -3])
    ]
    @AppStorage("eqBand0") private var sub = 0.0
    @AppStorage("eqBand1") private var low = 0.0
    @AppStorage("eqBand2") private var mid = 0.0
    @AppStorage("eqBand3") private var presence = 0.0
    @AppStorage("eqBand4") private var air = 0.0

    // The preset that sounds like these bands, if there is one.
    static func preset(for gains: [Double]) -> String {
        presets.first { zip($0.gains, gains).allSatisfy { abs($0 - $1) < 0.05 } }?.name ?? ""
    }

    var body: some View {
        SettingsGroup(title: "Bands") {
            Choices(name: "Presets", values: Self.presets.map(\.name), chosen: Binding(
                get: { Self.preset(for: [sub, low, mid, presence, air]) },
                set: { name in
                    guard let gains = Self.presets.first(where: { $0.name == name })?.gains else { return }
                    (sub, low, mid, presence, air) = (gains[0], gains[1], gains[2], gains[3], gains[4])
                }
            ), wide: true)
            .modifier(RowFrame())
            ForEach(Self.bands.indices, id: \.self) { index in
                SliderRow(Self.bands[index], "eqBand\(index)", in: -12...12) { gain in
                    gain.rounded().formatted(.number.sign(strategy: .always(includingZero: false))) + " dB"
                }
            }
        }
    }
}

// MARK: Window helpers

// The window moves when its background is dragged. Behind the player it stays where it is.
private struct StillGround: NSViewRepresentable {
    final class Ground: NSView { override var mouseDownCanMoveWindow: Bool { false } }
    func makeNSView(context: Context) -> Ground { Ground() }
    func updateNSView(_ view: Ground, context: Context) {}
}

// Tells whether any part of the window can be seen.
private struct WindowSight: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.changed = changed }

    final class Watcher: NSView {
        var changed: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            // Views cannot change while they are being placed.
            Task { [weak self] in self?.report() }
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

        private func report() { changed?(window?.occlusionState.contains(.visible) == true) }
    }
}
