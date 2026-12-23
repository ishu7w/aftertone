import AppKit
import SwiftUI

// Connects the full-screen lyrics with the pointer and the keyboard.
@MainActor
final class LyricsScreen: ObservableObject {
    // The player leaves while the mouse rests.
    @Published private(set) var shown = true
    // The row with styles, backgrounds and timing.
    @Published var choosing = false
    weak var stage: LyricStage.StageView?
    // The player stays while the pointer is on it.
    var overPlayer = false {
        didSet {
            guard overPlayer != oldValue else { return }
            if overPlayer { point(at: nil) }
            wake()
        }
    }
    // VoiceOver reads the player without moving the pointer, and a missing permission needs an answer.
    var stays = false { didSet { if stays != oldValue { wake() } } }
    private var inside = false
    // The pointer is a hand over a line.
    private var hand = false
    private var moved = 0.0
    private var waiting: Task<Void, Never>?

    enum Command: Equatable { case play, skip(Double), previous, next, style, background, timing(Double) }

    static func command(code: UInt16, letter: String, command: Bool) -> Command? {
        switch (code, command) {
        case (49, false): return .play
        case (123, false): return .skip(-5)
        case (124, false): return .skip(5)
        case (123, true): return .previous
        case (124, true): return .next
        default: break
        }
        guard !command else { return nil }
        switch letter.lowercased() {
        case "s": return .style
        case "b": return .background
        case "+", "=": return .timing(0.1)
        case "-": return .timing(-0.1)
        default: return nil
        }
    }

    // The choice after this one, and after the last one the first again.
    static func following(_ value: String, in choices: [String]) -> String {
        guard let place = choices.firstIndex(of: value) else { return choices.first ?? value }
        return choices[(place + 1) % choices.count]
    }

    func press(_ event: NSEvent, media: MediaModel) -> Bool {
        let held = event.modifierFlags.intersection([.command, .control, .option])
        guard held.isEmpty || held == .command,
              let command = Self.command(code: event.keyCode, letter: event.characters ?? "", command: held == .command) else {
            // Tab moves through the buttons, so they have to be there.
            if event.keyCode == 48 { wake() }
            return false
        }
        // Holding a key skips on through the song and nothing else.
        var repeats = false
        if case .skip = command { repeats = true }
        if case .timing = command { repeats = true }
        if !event.isARepeat || repeats { run(command, media: media) }
        return true
    }

    func run(_ command: Command, media: MediaModel) {
        switch command {
        case .play: media.togglePlayback()
        case .skip(let seconds): media.seek(by: seconds)
        case .previous: media.previous()
        case .next: media.next()
        case .style: change("lyricsStyle")
        case .background: change("lyricsBackground")
        case .timing(let seconds):
            guard !media.lyrics.isEmpty else { return }
            media.adjustSongTiming(by: seconds)
            choosing = true
        }
        wake()
    }

    private func change(_ key: String) {
        let defaults = UserDefaults.standard, choices = Preferences.choices[key] ?? []
        defaults.set(Self.following(defaults.string(forKey: key) ?? "", in: choices), forKey: key)
        choosing = true
    }

    // Lines only answer in songs that can be moved.
    func pointer(at place: CGPoint?, seeks: Bool = true) {
        inside = place != nil
        point(at: overPlayer || !seeks ? nil : place)
        wake()
    }

    private func point(at place: CGPoint?) {
        let line = stage?.point(at: place) == true
        // Other windows do not always bring the arrow back themselves.
        if inside || hand { (line ? NSCursor.pointingHand : .arrow).set() }
        hand = line
    }

    // A click on a line plays the song from there. While the player is away, a click only brings it back.
    func click(at place: CGPoint, media: MediaModel) {
        if shown, let time = stage?.start(at: place) { media.seek(to: time) }
        wake()
    }

    func wake() {
        moved = ProcessInfo.processInfo.systemUptime
        if !shown { shown = true }
        guard !overPlayer, !stays else { return rest() }
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            while let left = self?.left, left > 0 {
                try? await Task.sleep(for: .seconds(left))
                if Task.isCancelled { return }
            }
            self?.hide()
        }
    }

    private var left: Double { moved + 2.5 - ProcessInfo.processInfo.systemUptime }

    private func hide() {
        waiting = nil
        shown = false
        choosing = false
        _ = stage?.point(at: nil)
        // The pointer may be busy on another display.
        if inside { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    // Escape closes the open row first, then the lyrics.
    func leave(_ close: () -> Void) {
        if choosing { choosing = false } else { close() }
    }

    func rest() {
        waiting?.cancel()
        waiting = nil
    }

    func close() {
        rest()
        if hand { NSCursor.arrow.set() }
    }
}

// The player over the full-screen lyrics. It comes with the mouse and leaves with it.
struct LyricsPlayer: View {
    @ObservedObject var media: MediaModel
    @ObservedObject var screen: LyricsScreen
    let dismiss: () -> Void
    @AppStorage("lyricsBackground") private var background = "Black"
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Without access there are no lines to click, and the button that asks for it lies behind this.
            if media.access == nil {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture(coordinateSpace: .global).onEnded { screen.click(at: $0.location, media: media) })
            }
            if screen.shown {
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(IslandPress(size: 34, icon: 12))
                    .modifier(DarkGlass(shape: Circle()))
                    .onHover { screen.overPlayer = $0 }
                    .accessibilityLabel("Close lyrics").help("Close")
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity.animation(.easeInOut(duration: 0.25)))
                player
                    .onHover { screen.overPlayer = $0 }
                    .padding(.horizontal, 24).padding(.bottom, 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(arrival)
            }
        }
        .onContinuousHover(coordinateSpace: .global) { phase in
            if case .active(let place) = phase { screen.pointer(at: place, seeks: (media.track?.duration ?? 0) > 0) } else { screen.pointer(at: nil) }
        }
        .onChange(of: voiceOver || media.access != nil, initial: true) { _, stays in screen.stays = stays }
        .onAppear { screen.wake() }
        .onDisappear { screen.close() }
    }

    private var arrival: AnyTransition {
        guard !reduceMotion else { return .opacity.animation(.easeInOut(duration: 0.25)) }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 22)).animation(.spring(response: 0.42, dampingFraction: 0.82)),
                           removal: .opacity.combined(with: .offset(y: 12)).animation(.easeInOut(duration: 0.45)))
    }

    private var player: some View {
        VStack(spacing: 0) {
            if screen.choosing {
                VStack(spacing: 0) {
                    LyricsLooks(media: media).padding(.horizontal, 20).padding(.vertical, 14)
                    Rectangle().fill(.white.opacity(0.10)).frame(height: 0.5)
                }
                .transition(.opacity)
            }
            HStack(spacing: 20) {
                song.frame(maxWidth: 230, alignment: .leading)
                VStack(spacing: 4) {
                    transport
                    IslandSeekBar(media: media, tint: .white, inline: true)
                }
                .frame(maxWidth: 360)
                look.frame(maxWidth: 230, alignment: .trailing)
            }
            .padding(.leading, 14).padding(.trailing, 18).padding(.vertical, 12)
        }
        .frame(maxWidth: 860)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .modifier(DarkGlass(shape: RoundedRectangle(cornerRadius: 26, style: .continuous), shade: background == "White" ? 0.62 : 0.36))
        .shadow(color: .black.opacity(0.28), radius: 26, y: 10)
        // Clicks between the buttons do not reach the words behind.
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onTapGesture {}
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84), value: screen.choosing)
    }

    private var song: some View {
        HStack(spacing: 12) {
            ZStack {
                OverlayArtwork(artwork: media.artwork, size: 50)
                    .id(media.artwork.map(ObjectIdentifier.init)).transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.4), value: media.artwork.map(ObjectIdentifier.init))
            VStack(alignment: .leading, spacing: 2) {
                Marquee(text: media.track?.title ?? "Nothing Playing", font: .systemFont(ofSize: 13.5, weight: .bold))
                Marquee(text: media.track?.artist ?? "Spotify or Music", font: .systemFont(ofSize: 12, weight: .medium), opacity: 0.62)
            }
        }
    }

    private var transport: some View {
        let playing = media.track?.isPlaying == true
        return HStack(spacing: 20) {
            Button(action: media.previous) { Image(systemName: "backward.fill") }
                .buttonStyle(IslandPress(size: 32, icon: 16)).accessibilityLabel("Back").help("Back  ⌘←")
            Button(action: media.togglePlayback) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace.offUp))
                    .offset(x: playing ? 0 : 1)
            }
            .animation(.snappy(duration: 0.25), value: playing)
            .buttonStyle(IslandPress(size: 36, icon: 15, solid: true))
            .accessibilityLabel(playing ? "Pause" : "Play").help(playing ? "Pause  Space" : "Play  Space")
            Button(action: media.next) { Image(systemName: "forward.fill") }
                .buttonStyle(IslandPress(size: 32, icon: 16)).accessibilityLabel("Forward").help("Forward  ⌘→")
        }
        .disabled(media.track == nil)
    }

    private var look: some View {
        Button { screen.choosing.toggle() } label: {
            HStack(spacing: 8) {
                LyricsStyleName()
                Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                    .rotationEffect(.degrees(screen.choosing ? 180 : 0))
            }
            .padding(.horizontal, 13).frame(height: 34)
            .background(.white.opacity(screen.choosing ? 0.20 : 0.11), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPress(icon: 13, hover: 1.04))
        .accessibilityLabel("Style, background and timing").accessibilityValue(screen.choosing ? "Open" : "Closed")
        .help("Style, background and timing")
    }
}

private struct LyricsStyleName: View {
    @AppStorage("lyricsStyle") private var style = "Lines"

    var body: some View {
        let icon = VisualStylePicker.lyricStyles.first { $0.name == style }?.icon ?? "text.alignleft"
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).frame(width: 16)
            Text(style).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
        }
    }
}

// Everything about the look of the words, without leaving them.
private struct LyricsLooks: View {
    @ObservedObject var media: MediaModel
    @AppStorage("lyricsStyle") private var style = "Lines"
    @AppStorage("lyricsBackground") private var background = "Black"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(VisualStylePicker.lyricStyles, id: \.name) { entry in
                    tile(entry.name, chosen: style == entry.name, group: "style") { style = entry.name } picture: {
                        Image(systemName: entry.icon).font(.system(size: 15, weight: .medium))
                    }
                }
            }
            line
            HStack(spacing: 2) {
                ForEach(Preferences.choices["lyricsBackground"] ?? [], id: \.self) { name in
                    tile(name, chosen: background == name, group: "background") { background = name } picture: { swatch(name) }
                }
            }
            if !media.lyrics.isEmpty {
                line
                VStack(spacing: 6) {
                    timing.frame(height: 38)
                    caption("Timing", chosen: false)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.8), value: style)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.8), value: background)
        .frame(maxWidth: .infinity)
    }

    private var line: some View {
        Rectangle().fill(.white.opacity(0.12)).frame(width: 0.5, height: 44).padding(.horizontal, 14).padding(.top, 4)
    }

    private func caption(_ text: String, chosen: Bool) -> some View {
        Text(text).font(.system(size: 10.5, weight: chosen ? .bold : .medium)).lineLimit(1).fixedSize()
            .foregroundStyle(.white.opacity(chosen ? 1 : 0.6))
    }

    private func tile(_ name: String, chosen: Bool, group: String, choose: @escaping () -> Void,
                      @ViewBuilder picture: () -> some View) -> some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                picture()
                    .frame(width: 44, height: 38)
                    .background {
                        if chosen {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.20))
                                .matchedGeometryEffect(id: group, in: space)
                        }
                    }
                caption(name, chosen: chosen)
            }
            .frame(minWidth: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPress(hover: 1.05))
        .accessibilityLabel(name).accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    // A small picture of each background.
    @ViewBuilder private func swatch(_ name: String) -> some View {
        let edge = Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.8)
        switch name {
        case "White": Circle().fill(.white).frame(width: 22, height: 22)
        case "Cover":
            ZStack {
                if let artwork = media.artwork { Image(nsImage: artwork).resizable().scaledToFill() } else { Color.gray }
            }
            .frame(width: 22, height: 22).clipShape(Circle()).overlay(edge)
        case "Aura":
            Circle().fill(RadialGradient(colors: [LyricsLooks.light(media.artwork), .black], center: .center, startRadius: 0, endRadius: 12))
                .frame(width: 22, height: 22).overlay(edge)
        default: Circle().fill(.black).frame(width: 22, height: 22).overlay(edge)
        }
    }

    private static func light(_ artwork: NSImage?) -> Color { albumAccent(artwork) ?? Color(red: 0.30, green: 0.81, blue: 0.94) }

    private var timing: some View {
        HStack(spacing: 4) {
            Button { media.adjustSongTiming(by: -0.1) } label: { Image(systemName: "minus") }
                .buttonStyle(IslandPress(size: 26, icon: 11, plate: 0.10)).buttonRepeatBehavior(.enabled)
                .accessibilityLabel("Later").help("Show lyrics later for this song  −")
            Button { media.adjustSongTiming(by: nil) } label: {
                Text(SongTiming.label(media.songTiming)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText()).frame(width: 52)
            }
            .buttonStyle(IslandPress(hover: 1))
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: media.songTiming)
            .disabled(media.songTiming == 0)
            .accessibilityLabel("Timing for this song").accessibilityValue(SongTiming.label(media.songTiming)).help("Reset")
            Button { media.adjustSongTiming(by: 0.1) } label: { Image(systemName: "plus") }
                .buttonStyle(IslandPress(size: 26, icon: 11, plate: 0.10)).buttonRepeatBehavior(.enabled)
                .accessibilityLabel("Earlier").help("Show lyrics earlier for this song  +")
        }
    }
}

// Dark glass that stays readable on every background, even white.
struct DarkGlass<Shape: InsettableShape>: ViewModifier {
    let shape: Shape
    var shade = 0.36

    func body(content: Content) -> some View {
        content
            .background { shape.fill(.ultraThinMaterial).overlay(shape.fill(.black.opacity(shade))) }
            .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.8).allowsHitTesting(false) }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
    }
}

// The player shows the cover and the name too, so other copies step back for it.
struct StepsBack: ViewModifier {
    @ObservedObject var screen: LyricsScreen

    func body(content: Content) -> some View {
        content.opacity(screen.shown ? 0 : 1).animation(.easeInOut(duration: 0.35), value: screen.shown)
    }
}
