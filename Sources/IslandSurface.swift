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
    @AppStorage("islandSize") private var size = "Compact"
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
    @StoredViewState private var risen = false

    var body: some View {
        let outline = IslandOutline(floating: shape == "Floating")
        Group {
            if placement.expanded {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        pages
                        Spacer(minLength: 0)
                        Button(action: lyrics) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                            .buttonStyle(IslandPress(size: 22, icon: 9.5, plate: 0.12))
                            .accessibilityLabel("Open Lyrics").help("Open Lyrics")
                        Button { expand(false) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(IslandPress(size: 22, icon: 9.5, plate: 0.12))
                            .accessibilityLabel("Collapse Island").help("Collapse")
                    }
                    .frame(height: placement.compactHeight)
                    .padding(.bottom, IslandPlacement.gap)
                    .opacity(risen ? 1 : 0)
                    .animation(.easeOut(duration: 0.25), value: risen)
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
                        .transition(reduceMotion ? .identity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(x: placement.forward ? 26 : -26)),
                            removal: .opacity.combined(with: .offset(x: placement.forward ? -26 : 26))))
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: placement.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, IslandPlacement.margin)
                .padding(.bottom, IslandPlacement.bottom)
                .frame(width: placement.expandedWidth, height: placement.expandedHeight)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.14))))
                .onAppear { risen = true }
                .onDisappear { risen = false }
            } else {
                Button { expand(true) } label: {
                    VStack(spacing: 0) {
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
                                SpinningRecord(artwork: media.artwork, size: 18, label: 0.7,
                                               turning: media.track?.isPlaying == true && !reduceMotion)
                                Spacer()
                                if let name = placement.announcement, !placement.announcementBelow {
                                    songName(name)
                                    Spacer()
                                }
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
                        .frame(height: placement.compactHeight)
                        if let name = placement.announcement, placement.announcementBelow {
                            songName(name).frame(height: 18)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .contentShape(outline)
                }
                .accessibilityLabel(timerEnabled && timer.finished ? "Notch Island, timer done" : "Notch Island")
                .accessibilityValue(placement.announcement ?? "")
                .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        .buttonStyle(.plain)
        .background {
            if look == "Glass" {
                outline.fill(.ultraThinMaterial)
                    .overlay(outline.strokeBorder(.white.opacity(0.15), lineWidth: 1))
            } else if look == "Album" {
                // The top stays black so the Island and the notch remain one shape.
                outline.fill(.black)
                    .overlay(outline.fill(LinearGradient(colors: [.clear, meterTint.opacity(0.4)], startPoint: UnitPoint(x: 0.5, y: 0.12), endPoint: .bottom)))
                    .overlay(outline.strokeBorder(LinearGradient(colors: [.clear, meterTint.opacity(0.6)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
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
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: audioPicker)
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
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.6)) {
                meterTint = albumPalette(image).map { Color(nsColor: $0.primary.onBlack) } ?? .white
            }
        }
    }

    private func songName(_ name: String) -> some View {
        Text(name).font(Font(SongAnnouncer.font)).lineLimit(1).truncationMode(.tail).transition(.opacity)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Audio Output").font(.system(size: 13, weight: .bold))
                Spacer()
                Button("Done") { audioPicker = false }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(meterTint)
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
                            HStack {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.white.opacity(0.6)).frame(width: 20)
                                Text(output.name).lineLimit(1)
                                Spacer()
                                if output.selected { Image(systemName: "checkmark").foregroundStyle(meterTint) }
                            }
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(.white.opacity(output.selected ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(output.selected ? [.isSelected] : [])
                    }
                    if audioOutputs.isEmpty { Text("No outputs available.").font(.caption) }
                    if outputError { Text("Couldn’t switch audio output.").font(.caption) }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private var player: some View {
        Group {
            if let track = media.track {
                IslandPlayer(media: media, track: track, tint: meterTint, vinyl: coverStyle == "Small Vinyl",
                             coverSize: size == "Big" ? 76 : 60, system: system, desktop: desktop, chooseOutput: {
                    guard let system else { return }
                    audioOutputs = system.audioOutputs()
                    outputError = false
                    audioPicker = true
                }, shown: risen)
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "music.note")
                        .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                        .frame(width: 50, height: 50).background(.white.opacity(0.1), in: Circle())
                        .padding(.bottom, 3)
                    Text("Nothing Playing").font(.system(size: 14, weight: .bold))
                    Text(media.access?.message ?? "Play music in Spotify or Music.").font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.58)).multilineTextAlignment(.center)
                    if media.access != nil {
                        Button("Connect") { media.connect() }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
                .modifier(Rise(order: 0, shown: risen))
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
        return HStack(spacing: 0) {
            ForEach(pages, id: \.self) { page in
                Button {
                    placement.open(page, reduceMotion: reduceMotion)
                    resize()
                } label: {
                    Capsule().fill(.white.opacity(placement.page == page ? 0.92 : 0.28))
                        .frame(width: placement.page == page ? 14 : 5, height: 5)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 2.5)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(page.rawValue).help(page.rawValue)
            }
        }
        .onChange(of: pages) { _, available in
            if !available.contains(placement.page) { placement.page = .player }
        }
    }

    private var timerPage: some View {
        VStack(spacing: 13) {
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
        let radius = min(rect.height / 2, 13 + max(0, min(1, (rect.height - 38) / 130)) * 15)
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

struct IslandAudioOutput: View {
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

struct IslandPlaybackBars: View {
    let playing: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lowPower") private var lowPower = false

    var body: some View {
        PlaybackBars(playing: playing && !reduceMotion, tint: tint, lowPower: lowPower)
            .frame(width: 20, height: 15)
            .accessibilityHidden(true)
    }
}
