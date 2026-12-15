import AppKit
import AVFoundation
import CoreLocation
import EventKit
import SwiftUI

struct IslandSurface: View {
    @ObservedObject var media: MediaModel
    @ObservedObject var placement: IslandPlacement
    let system: SystemFeatures?
    let resize: () -> Void
    let desktop: () -> Void
    let lyrics: () -> Void
    @AppStorage("islandLook") private var look = "Black"
    @AppStorage("islandShape") private var shape = "Classic"
    @AppStorage("islandCover") private var coverStyle = "Big Cover"
    @AppStorage("islandCollapseOnExit") private var collapseOnExit = true
    @AppStorage("islandTimer") private var timerEnabled = true
    @AppStorage("islandNotes") private var notesEnabled = true
    @AppStorage("islandWeather") private var weatherEnabled = false
    @AppStorage("islandCalendar") private var calendarEnabled = false
    @AppStorage("islandMirror") private var mirrorEnabled = false
    @AppStorage("islandMemo") private var memo = ""
    @ObservedObject var timer: IslandTimer
    @StateObject private var forecast = IslandForecast()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var audioPicker = false
    @StoredViewState private var audioOutputs: [SystemFeatures.AudioOutput] = []
    @StoredViewState private var outputError = false
    @StoredViewState private var closeTask: Task<Void, Never>?

    @StoredViewState private var meterTint = Color.white

    var body: some View {
        let outline = IslandOutline(floating: shape == "Floating")
        Group {
            if placement.expanded {
                VStack(spacing: 9) {
                    HStack {
                        pages
                        Spacer()
                        Button(action: lyrics) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22)
                                .background(.white.opacity(0.12), in: Circle())
                        }.accessibilityLabel("Open Lyrics")
                        Button { expand(false) } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22)
                                .background(.white.opacity(0.12), in: Circle())
                        }.accessibilityLabel("Collapse Island")
                    }
                    ZStack {
                        Group {
                            switch placement.page {
                            case .player:
                                if audioPicker, let system { outputPicker(system) } else { player }
                            case .weather: IslandWeather(model: forecast)
                            case .timer: timerPage
                            case .notes: TextEditor(text: $memo)
                                    .font(.system(size: 12))
                                    .scrollContentBackground(.hidden)
                                    .padding(4)
                                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                    .accessibilityLabel("Note")
                            case .calendar: IslandCalendar()
                            case .mirror: IslandMirror()
                            }
                        }
                        .id(placement.page)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 5)))
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: placement.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 15)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .frame(width: placement.expandedWidth, height: placement.expandedHeight)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -6)))
            } else {
                Button { expand(true) } label: {
                    HStack {
                        if timerEnabled, timer.end != nil {
                            Image(systemName: "timer")
                            Spacer()
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(overlayTime(timer.remaining(at: context.date))).monospacedDigit()
                            }
                        } else if timerEnabled, timer.finished {
                            Image(systemName: "timer")
                            Spacer()
                            Text("Timer Done").font(.system(size: 11, weight: .semibold))
                        } else if media.track != nil {
                            OverlayRecord(artwork: media.artwork, size: 17)
                            Spacer()
                            HStack(spacing: 5) {
                                if let system { IslandAudioOutput(system: system, compact: true) }
                                IslandPlaybackBars(playing: media.track?.isPlaying == true, tint: meterTint)
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                        } else {
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: placement.compactHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .contentShape(outline)
                }
                .accessibilityLabel(timerEnabled && timer.finished ? "Notch Island, timer done" : "Notch Island")
                .transition(.opacity)
            }
        }
        .buttonStyle(.plain)
        .background {
            if look == "Glass" {
                outline.fill(.ultraThinMaterial)
                    .overlay(outline.strokeBorder(.white.opacity(0.15), lineWidth: 1))
            } else if look == "Album" {
                outline.fill(.black).overlay(outline.fill(meterTint.opacity(0.24)))
                    .overlay(outline.strokeBorder(meterTint.opacity(0.54), lineWidth: 1))
            } else {
                outline.fill(.black)
            }
        }
        .clipShape(outline)
        .foregroundStyle(.white)
        .contentShape(outline)
        .onChange(of: placement.hovered) { _, inside in
            if !placement.expanded { resize() }
            if inside {
                closeTask?.cancel()
            } else {
                scheduleCollapse()
            }
        }
        .onChange(of: audioPicker) { _, showing in
            if showing { closeTask?.cancel() }
            else { scheduleCollapse() }
        }
        .onChange(of: collapseOnExit) { _, _ in scheduleCollapse() }
        .onChange(of: placement.expanded) { _, expanded in
            if expanded, timer.finished, timerEnabled, placement.page != .timer {
                placement.page = .timer
                resize()
            } else if !expanded {
                audioPicker = false
            }
        }
        .onChange(of: placement.page) { _, _ in audioPicker = false }
        .onExitCommand {
            if audioPicker { audioPicker = false } else { expand(false) }
        }
        .onChange(of: media.artwork, initial: true) { _, image in
            meterTint = albumAccent(image) ?? .white
        }
    }

    private func scheduleCollapse() {
        closeTask?.cancel()
        guard collapseOnExit, placement.expanded, !placement.hovered, !audioPicker else { return }
        closeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, !placement.hovered, !audioPicker else { return }
            expand(false)
        }
    }

    private func expand(_ value: Bool) {
        guard placement.expanded != value else { return }
        closeTask?.cancel()
        placement.setExpanded(value, reduceMotion: reduceMotion)
        resize()
    }

    private func outputPicker(_ system: SystemFeatures) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Audio Output").font(.headline)
                Spacer()
                Button("Done") { audioPicker = false }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(audioOutputs) { output in
                        Button {
                            if system.selectAudioOutput(output.id) {
                                audioPicker = false
                            } else {
                                outputError = true
                                audioOutputs = system.audioOutputs()
                            }
                        } label: {
                            Label(output.name, systemImage: output.selected ? "checkmark" : "speaker.wave.2")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(4)
                        }
                        .accessibilityAddTraits(output.selected ? [.isSelected] : [])
                    }
                    if audioOutputs.isEmpty { Text("No outputs available.").font(.caption) }
                    if outputError { Text("Couldn’t switch audio output.").font(.caption) }
                }
            }
        }
    }

    private var player: some View {
        Group {
            if let track = media.track {
                VStack(spacing: 9) {
                    HStack(spacing: 11) {
                        Button(action: desktop) {
                            OverlayArtwork(artwork: media.artwork, size: coverStyle == "Small Vinyl" ? 35 : 52)
                                .clipShape(coverStyle == "Small Vinyl" ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
                        }
                        .accessibilityLabel("Show on Desktop")
                        .onDrag {
                            let provider = NSItemProvider(object: track.title as NSString)
                            desktop()
                            return provider
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.system(size: 13, weight: .bold)).lineLimit(1)
                            Text(track.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .contextMenu {
                            Button("Copy Track and Artist") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(
                                    [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " — "),
                                    forType: .string
                                )
                            }
                        }
                        Spacer()
                        IslandPlaybackBars(playing: track.isPlaying, tint: meterTint)
                    }
                    OverlayProgress(media: media, compact: true)
                    OverlayControls(media: media, size: 16)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .trailing) {
                            if let system {
                                Button {
                                    audioOutputs = system.audioOutputs()
                                    outputError = false
                                    audioPicker.toggle()
                                } label: {
                                    if system.usingHeadphones {
                                        IslandAudioOutput(system: system, compact: false, alwaysVisible: true)
                                    } else {
                                        Image(systemName: "laptopcomputer")
                                    }
                                }
                                .foregroundStyle(.white.opacity(0.72))
                                .accessibilityLabel("Audio Output")

                            }
                        }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 23))
                        .foregroundStyle(.secondary)
                    Text("Nothing Playing").font(.system(size: 13, weight: .semibold))
                    Text("Play music in Spotify or Music.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var pages: some View {
        let pages = IslandPage.allCases.filter {
            switch $0 {
            case .player: true
            case .timer: timerEnabled
            case .notes: notesEnabled
            case .weather: weatherEnabled
            case .calendar: calendarEnabled
            case .mirror: mirrorEnabled
            }
        }
        return HStack(spacing: 3) {
            ForEach(pages, id: \.self) { page in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { placement.page = page }
                    resize()
                } label: {
                    Capsule().fill(.white.opacity(placement.page == page ? 0.92 : 0.28))
                        .frame(width: placement.page == page ? 11 : 4, height: 4)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 3)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(page.rawValue)
            }
        }
        .onChange(of: pages) { _, available in
            if !available.contains(placement.page) { placement.page = .player }
        }
    }

    private var timerPage: some View {
        VStack(spacing: 8) {
            if let end = timer.end {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(overlayTime(max(0, end.timeIntervalSince(context.date))))
                        .font(.system(size: 37, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                Button("Cancel") { timer.cancel() }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.12), in: Capsule())
            } else if timer.finished {
                Label("Timer Done", systemImage: "checkmark.circle")
                    .font(.headline)
                HStack(spacing: 12) {
                    Button("Repeat") { timer.start() }
                    Button("Dismiss") { timer.cancel() }
                }
                .buttonStyle(.bordered)
            } else {
                HStack {
                    Picker("Hours", selection: $timer.hours) {
                        ForEach(0..<24) { Text("\($0) h").tag($0) }
                    }
                    Picker("Minutes", selection: $timer.minutes) {
                        ForEach(0..<60) { Text("\($0) m").tag($0) }
                    }
                    Picker("Seconds", selection: $timer.seconds) {
                        ForEach(0..<60) { Text("\($0) s").tag($0) }
                    }
                }
                .labelsHidden()
                HStack(spacing: 8) {
                    ForEach([1, 5, 10], id: \.self) { minutes in
                        Button("\(minutes) min") {
                            timer.hours = 0
                            timer.minutes = minutes
                            timer.seconds = 0
                            timer.start()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.10), in: Capsule())
                        .accessibilityLabel("Start \(minutes)-minute timer")
                    }
                }
                Button("Start") { timer.start() }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.14), in: Capsule())
                    .disabled(timer.duration == 0)
            }
        }
    }
}

private struct IslandOutline: InsettableShape {
    let floating: Bool
    private var insetAmount: CGFloat = 0

    init(floating: Bool) { self.floating = floating }

    func inset(by amount: CGFloat) -> Self {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: insetAmount, dy: insetAmount)
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let radius = min(rect.height / 2, 13 + max(0, min(1, (rect.height - 38) / 114)) * 9)
        if floating { return Path(roundedRect: rect, cornerRadius: radius) }

        let shoulder = min(10, rect.height * 0.25)
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        let top = rect.minY
        let bottom = rect.maxY
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: top))
        path.addQuadCurve(to: CGPoint(x: right, y: top + shoulder),
                          control: CGPoint(x: right, y: top))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addQuadCurve(to: CGPoint(x: right - radius, y: bottom),
                          control: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addQuadCurve(to: CGPoint(x: left, y: bottom - radius),
                          control: CGPoint(x: left, y: bottom))
        path.addLine(to: CGPoint(x: left, y: top + shoulder))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: top),
                          control: CGPoint(x: left, y: top))
        path.closeSubpath()
        return path
    }
}

private struct IslandAudioOutput: View {
    @ObservedObject var system: SystemFeatures
    let compact: Bool
    var alwaysVisible = false
    @AppStorage("headphonesEnabled") private var enabled = true
    @AppStorage("headphonesStyle") private var style = "360°"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var turning = false

    var body: some View {
        if (enabled || alwaysVisible) && system.usingHeadphones {
            Image(systemName: system.outputName.localizedCaseInsensitiveContains("airpods") ? "airpodspro" : "headphones")
                .rotation3DEffect(.degrees(turning ? 360 : 0), axis: (x: 0, y: 1, z: 0))
                .onAppear {
                    guard style == "360°", !compact, !reduceMotion else { return }
                    turning = false
                    withAnimation(.easeInOut(duration: 0.76)) { turning = true }
                }
                .accessibilityLabel(system.outputName)
                .help(system.outputName)
        }
    }
}

private struct IslandPlaybackBars: View {
    let playing: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("lowPower") private var lowPower = false

    private func barHeight(at time: TimeInterval, index: Int) -> CGFloat {
        guard playing && !reduceMotion else { return 7.5 }
        let offset = Double(index)
        let phase = time * (8 + offset) + offset * 1.9
        let wave = (sin(phase) + 1) / 2
        return CGFloat(4 + 10 * sqrt(wave))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: lowPower ? 0.125 : 1.0 / 16, paused: !playing || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<5) { index in
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.3, height: barHeight(at: time, index: index))
                }
            }.frame(width: 20, height: 15)
        }.accessibilityHidden(true)
    }
}
