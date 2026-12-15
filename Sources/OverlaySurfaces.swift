import AppKit
import CoreImage
import SwiftUI

func overlayTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
    let total = Int(seconds)
    if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
    return String(format: "%d:%02d", total / 60, total % 60)
}

struct OverlayArtwork: View {
    let artwork: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.gray.opacity(0.34), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: min(size * 0.18, 12)))
        .accessibilityHidden(true)
    }
}

struct OverlayControls: View {
    @ObservedObject var media: MediaModel
    let size: CGFloat
    var body: some View {
        HStack(spacing: size * 2.1) {
            control("backward.fill", "Back", action: media.previous)
            let playing = media.track?.isPlaying == true
            control(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play", action: media.togglePlayback)
            control("forward.fill", "Forward", action: media.next)
        }
        .buttonStyle(.plain)
        .disabled(media.track == nil)
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .semibold))
                .frame(width: size * 1.5, height: size * 1.6)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

struct OverlayProgress: View {
    @ObservedObject var media: MediaModel
    var compact = false
    var interactive = true
    @StoredViewState private var scrub: Double?

    var body: some View {
        let duration = media.track?.duration ?? 0
        let canSeek = interactive && duration > 0
        let trackID = media.track?.id
        TimelineView(.animation(minimumInterval: 0.25, paused: media.track?.isPlaying != true)) { _ in
            let position = max(0, scrub ?? media.position)
            let fraction = duration > 0 ? min(1, position / duration) : 0
            let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 3))
            layout {
                if compact { timeLabel(overlayTime(position)) }
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let bar = Capsule().fill(.white.opacity(0.16))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.62)).frame(width: width * fraction)
                        }
                        .frame(height: compact ? 3 : 4)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                    if canSeek {
                        bar.gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard let trackID, media.track?.id == trackID else { return }
                                    scrub = progress(value.location.x, width: width, duration: duration)
                                }
                                .onEnded { value in
                                    defer { scrub = nil }
                                    guard let trackID, media.track?.id == trackID else { return }
                                    media.seek(to: progress(value.location.x, width: width, duration: duration))
                                }
                        )
                        .id(trackID)
                    } else {
                        bar
                    }
                }
                .frame(height: 10)
                if compact {
                    timeLabel(duration > 0 ? overlayTime(duration) : "–:–")
                } else {
                    HStack {
                        timeLabel(overlayTime(position))
                        Spacer()
                        timeLabel(duration > 0 ? "−" + overlayTime(duration - position) : "–:–")
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(overlayTime(position))
            .accessibilityAdjustableAction { direction in
                guard canSeek, media.track?.id == trackID else { return }
                if direction == .increment { media.seek(by: 5) }
                if direction == .decrement { media.seek(by: -5) }
            }
        }
        .onChange(of: trackID) { _, _ in scrub = nil }
    }

    private func timeLabel(_ value: String) -> some View {
        Text(value).font(.system(size: compact ? 8 : 10, weight: .semibold))
            .monospacedDigit().foregroundStyle(.white.opacity(0.66))
    }

    private func progress(_ x: CGFloat, width: CGFloat, duration: Double) -> Double {
        max(0, min(1, x / max(1, width))) * duration
    }
}

struct OverlayRecord: View {
    let artwork: NSImage?
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(
                AngularGradient(colors: [.black, Color(white: 0.19), .black, Color(white: 0.13), .black], center: .center)
            )
            Canvas { context, size in
                for step in 0..<16 {
                    let inset = size.width * (0.015 + Double(step) * 0.018)
                    let ring = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                    context.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(step.isMultiple(of: 3) ? 0.13 : 0.055)), lineWidth: 0.65)
                }
            }
            OverlayArtwork(artwork: artwork, size: size * 0.31).clipShape(Circle())
            Circle().fill(.black).frame(width: 4, height: 4)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.5), radius: 13, y: 7)
        .accessibilityHidden(true)
    }
}

struct LockPreview: View {
    @ObservedObject var media: MediaModel
    let onCover: () -> Void
    let dismiss: () -> Void
    @AppStorage("lockRecord") private var record = true
    @AppStorage("lockGlass") private var glass = "Liquid"

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.overlay {
                    if let image = media.artwork {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .blur(radius: 55)
                            .clipped()
                            .overlay(.black.opacity(0.51))
                    } else {
                        LinearGradient(colors: [.indigo.opacity(0.65), .black], startPoint: .top, endPoint: .bottom)
                    }
                }
                VStack(spacing: 13) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(spacing: -12) {
                            Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                                .font(.system(size: 21, weight: .semibold))
                            Text(context.date.formatted(.dateTime.hour().minute()))
                                .font(.system(size: min(122, geometry.size.height * 0.14), weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer(minLength: 5)
                    if record {
                        LockRecord(media: media, size: min(233, geometry.size.height * 0.29))
                    }
                    VStack(spacing: 11) {
                        HStack(spacing: 11) {
                            OverlayArtwork(artwork: media.artwork, size: 49)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2, perform: onCover)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Show lyrics")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { onCover() }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(media.track?.title ?? "Nothing Playing").font(.headline).lineLimit(1)
                                Text(media.track?.artist ?? "Spotify or Music").font(.subheadline)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                        }
                        if media.track != nil { OverlayProgress(media: media) }
                        OverlayControls(media: media, size: 18)
                    }
                    .padding(17)
                    .frame(width: min(378, geometry.size.width * 0.78))
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 24)
                        if glass == "Dark" {
                            shape.fill(.black.opacity(0.77))
                        } else if glass == "Frosted" {
                            shape.fill(.regularMaterial)
                        } else {
                            shape.fill(.ultraThinMaterial)
                                .overlay(shape.strokeBorder(.white.opacity(0.27), lineWidth: 1))
                        }
                    }
                    Spacer(minLength: 12)
                }
                .padding(.top, geometry.size.height * 0.08)
                .padding(.bottom, 14)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                    .padding(10).background(.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain).padding(25).accessibilityLabel("Close lock screen preview")
        }
        .onExitCommand(perform: dismiss)
    }
}

struct LockSessionCard: View {
    @ObservedObject var media: MediaModel
    let lyrics: Bool
    @AppStorage("lockRecord") private var record = true
    @AppStorage("lockGlass") private var glass = "Liquid"

    var body: some View {
        Group {
            if lyrics && !media.lyrics.isEmpty {
                LyricsSurface(media: media, fullscreen: false)
            } else {
                VStack(spacing: 8) {
                    if record { LockRecord(media: media, size: 78) }
                    if let track = media.track {
                        HStack(spacing: 10) {
                            if !record { OverlayArtwork(artwork: media.artwork, size: 44) }
                            VStack(alignment: record ? .center : .leading, spacing: 3) {
                                Text(track.title).font(.headline).lineLimit(1)
                                Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        OverlayProgress(media: media, interactive: false)
                    }
                    if lyrics {
                        Text(media.lyricsMessage ?? (media.track == nil ? "Play a track to see lyrics." : "No synchronized lyrics available."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if glass == "Dark" { Color.black.opacity(0.84) }
                    else if glass == "Frosted" { Rectangle().fill(.regularMaterial) }
                    else { Rectangle().fill(.ultraThinMaterial) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.18)))
        .allowsHitTesting(false)
    }
}

private struct LockRecord: View {
    @ObservedObject var media: MediaModel
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: media.track?.isPlaying != true || reduceMotion)) { _ in
            OverlayRecord(artwork: media.artwork, size: size)
                .rotationEffect(.degrees(reduceMotion ? 0 : media.position * 20))
        }
    }
}
