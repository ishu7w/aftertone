import AppKit
import SwiftUI

// The player page of the open Island.
struct IslandPlayer: View {
    @ObservedObject var media: MediaModel
    let track: MediaTrack
    let tint: Color
    let vinyl: Bool
    let coverSize: CGFloat
    let system: SystemFeatures?
    let desktop: () -> Void
    let chooseOutput: () -> Void
    // Rows rise into place one after another when the Island opens.
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var skips = 0
    @StoredViewState private var returns = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                cover
                VStack(alignment: .leading, spacing: 3) {
                    Marquee(text: track.title, font: .systemFont(ofSize: 15, weight: .bold))
                    Marquee(text: track.artist, font: .systemFont(ofSize: 12, weight: .medium), opacity: 0.6)
                }
                .id(track.id)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(x: 16).combined(with: .opacity),
                                                                  removal: .offset(x: -16).combined(with: .opacity)))
                .contextMenu {
                    Button("Copy Track and Artist") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " — "), forType: .string)
                    }
                }
                IslandPlaybackBars(playing: track.isPlaying, tint: tint)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: track.id)
            .modifier(Rise(order: 0, shown: shown))
            Spacer(minLength: 0)
            IslandSeekBar(media: media, tint: tint).modifier(Rise(order: 1, shown: shown))
            Spacer(minLength: 0)
            transport.modifier(Rise(order: 2, shown: shown))
            if !track.source.isBrowser {
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    IslandVolume(media: media)
                    output
                }
                .frame(height: 24)
                .modifier(Rise(order: 3, shown: shown))
            }
        }
    }

    private var cover: some View {
        Button(action: desktop) {
            Group {
                if vinyl {
                    SpinningRecord(artwork: media.artwork, size: coverSize, label: 0.7, turning: track.isPlaying && !reduceMotion)
                } else {
                    OverlayArtwork(artwork: media.artwork, size: coverSize)
                        .overlay(RoundedRectangle(cornerRadius: min(coverSize * 0.18, 12)).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                        .id(media.artwork.map(ObjectIdentifier.init))
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.45), value: media.artwork.map(ObjectIdentifier.init))
        }
        .buttonStyle(IslandPress(hover: 1.03))
        // The cover leans back while the music is paused.
        .scaleEffect(track.isPlaying || reduceMotion ? 1 : 0.9)
        .opacity(track.isPlaying ? 1 : 0.72)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.68), value: track.isPlaying)
        .scaleEffect(shown || reduceMotion ? 1 : 0.3, anchor: .topLeading)
        .offset(y: shown || reduceMotion ? 0 : -26)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.76), value: shown)
        .accessibilityLabel("Show on Desktop")
        .help("Show on Desktop")
        .onDrag {
            let provider = NSItemProvider(object: track.title as NSString)
            desktop()
            return provider
        }
    }

    private var transport: some View {
        HStack(spacing: 14) {
            mode(shuffle: true)
            Button { returns += 1; media.previous() } label: {
                Image(systemName: "backward.fill").symbolEffect(.bounce, options: .speed(1.6), value: reduceMotion ? 0 : returns)
            }
            .buttonStyle(IslandPress(size: 38, icon: 19)).accessibilityLabel("Back").help("Back")
            Button(action: media.togglePlayback) {
                Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace.offUp))
                    .offset(x: track.isPlaying ? 0 : 1)
            }
            .animation(.snappy(duration: 0.25), value: track.isPlaying)
            .buttonStyle(IslandPress(size: 42, icon: 18, solid: true))
            .accessibilityLabel(track.isPlaying ? "Pause" : "Play").help(track.isPlaying ? "Pause" : "Play")
            Button { skips += 1; media.next() } label: {
                Image(systemName: "forward.fill").symbolEffect(.bounce, options: .speed(1.6), value: reduceMotion ? 0 : skips)
            }
            .buttonStyle(IslandPress(size: 38, icon: 19)).accessibilityLabel("Forward").help("Forward")
            mode(shuffle: false)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) { if track.source.isBrowser { output } }
    }

    @ViewBuilder private func mode(shuffle: Bool) -> some View {
        if !track.source.isBrowser {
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

    @ViewBuilder private var output: some View {
        if let system { IslandOutputButton(system: system, action: chooseOutput) }
    }
}

// MARK: Bars

// A thin bar that grows under the pointer.
struct IslandBar: View {
    let fraction: Double
    let fill: Color
    var enabled = true
    let changed: (Double) -> Void
    var ended: (Double) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var hovering = false
    @StoredViewState private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let active = enabled && (hovering || dragging)
            Capsule().fill(.white.opacity(active ? 0.22 : 0.15))
                .overlay(alignment: .leading) {
                    Capsule().fill(fill.opacity(active ? 1 : 0.86)).frame(width: width * min(1, max(0, fraction)))
                }
                .clipShape(Capsule())
                .frame(height: active ? 8 : 5)
                .frame(maxHeight: .infinity)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.72), value: active)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard enabled else { return }
                    dragging = true
                    changed(min(1, max(0, value.location.x / max(1, width))))
                }.onEnded { value in
                    dragging = false
                    if enabled { ended(min(1, max(0, value.location.x / max(1, width)))) }
                })
        }
        .frame(height: 14)
    }
}

struct IslandSeekBar: View {
    @ObservedObject var media: MediaModel
    let tint: Color
    @StoredViewState private var scrub: Double?

    var body: some View {
        let duration = media.track?.duration ?? 0
        let trackID = media.track?.id
        TimelineView(.animation(minimumInterval: 0.5, paused: media.track?.isPlaying != true)) { _ in
            let position = max(0, scrub ?? media.position)
            VStack(spacing: 1) {
                IslandBar(fraction: duration > 0 ? position / duration : 0, fill: tint, enabled: duration > 0) { scrub = $0 * duration } ended: { place in
                    if media.track?.id == trackID { media.seek(to: place * duration) }
                    scrub = nil
                }
                HStack {
                    Text(overlayTime(position))
                    Spacer()
                    Text(duration > 0 ? "−" + overlayTime(duration - position) : "–:–")
                }
                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.white.opacity(scrub == nil ? 0.5 : 0.95))
                .animation(.smooth(duration: 0.2), value: scrub == nil)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(overlayTime(position))
            .accessibilityAdjustableAction { direction in
                guard duration > 0 else { return }
                if direction == .increment { media.seek(by: 5) }
                if direction == .decrement { media.seek(by: -5) }
            }
        }
        .onChange(of: trackID) { _, _ in scrub = nil }
    }
}

struct IslandVolume: View {
    @ObservedObject var media: MediaModel

    var body: some View {
        let volume = media.options?.volume
        HStack(spacing: 9) {
            Image(systemName: (volume ?? 1) == 0 ? "speaker.slash.fill" : "speaker.fill")
                .contentTransition(.symbolEffect(.replace)).frame(width: 12)
            IslandBar(fraction: Double(volume ?? 0) / 100, fill: .white, enabled: volume != nil) { place in
                media.change(.volume(Int((place * 100).rounded())))
            }
            Image(systemName: "speaker.wave.3.fill", variableValue: Double(volume ?? 0) / 100).frame(width: 18)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.white.opacity(0.6))
        .opacity(volume == nil ? 0.4 : 1)
        .animation(.smooth(duration: 0.2), value: volume == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(media.track?.source.rawValue ?? "Player") volume")
        .accessibilityValue(volume.map { "\($0) percent" } ?? "Unavailable")
        .accessibilityAdjustableAction { direction in
            guard let volume else { return }
            if direction == .increment { media.change(.volume(volume + 5)) }
            if direction == .decrement { media.change(.volume(volume - 5)) }
        }
    }
}

private struct IslandOutputButton: View {
    @ObservedObject var system: SystemFeatures
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if system.usingHeadphones {
                IslandAudioOutput(system: system, compact: false, alwaysVisible: true)
            } else {
                Image(systemName: "laptopcomputer")
            }
        }
        .buttonStyle(IslandPress(size: 24, icon: 11, plate: 0.12))
        .accessibilityLabel("Audio Output")
        .accessibilityValue(system.outputName)
        .help(system.outputName)
    }
}

// MARK: Pieces

// Round buttons that answer the pointer and give a little when pressed.
struct IslandPress: ButtonStyle {
    var size: CGFloat?
    var icon: CGFloat = 13
    var plate = 0.0
    var solid = false
    var hover: CGFloat = 1.08

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: IslandPress
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @StoredViewState private var hovering = false

        var body: some View {
            let near = hovering && enabled
            configuration.label
                .font(.system(size: style.icon, weight: .semibold))
                .foregroundStyle(style.solid ? .black : .white)
                .frame(width: style.size, height: style.size)
                .background {
                    if style.size != nil {
                        Circle().fill(.white.opacity(style.solid ? 1 : style.plate + (near ? 0.12 : 0)))
                    }
                }
                .contentShape(Rectangle())
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.86 : (near ? style.hover : 1)))
                .opacity(enabled ? (reduceMotion && configuration.isPressed ? 0.6 : 1) : 0.4)
                .animation(.spring(response: 0.26, dampingFraction: 0.58), value: configuration.isPressed)
                .animation(.smooth(duration: 0.18), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct Rise: ViewModifier {
    let order: Int
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let settled = shown || reduceMotion
        content.opacity(shown ? 1 : 0)
            .offset(y: settled ? 0 : 14)
            .scaleEffect(settled ? 1 : 0.96, anchor: .top)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.8).delay(0.04 * Double(order)), value: shown)
    }
}
