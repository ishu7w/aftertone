import AppKit
import SwiftUI

struct IslandSurface: View {
    @ObservedObject var media: MediaModel
    @ObservedObject var placement: IslandPlacement
    let system: SystemFeatures?
    let resize: () -> Void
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
    @AppStorage("lyricsOffset") private var lyricsOffset = 0.0
    @ObservedObject private var power = PowerSaving.shared
    @ObservedObject var timer: IslandTimer
    @StateObject private var forecast = IslandForecast()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var audioPicker = false
    @StoredViewState private var audioOutputs: [SystemFeatures.AudioOutput] = []
    @StoredViewState private var outputError = false
    @StoredViewState private var closeTask: Task<Void, Never>?

    @StoredViewState private var pointedPage: IslandPage?
    @StoredViewState private var meterTint = Color.white
    @StoredViewState private var risen = false

    var body: some View {
        let outline = IslandOutline(floating: shape == "Floating")
        ZStack(alignment: .top) {
            // The size stays outside the page, so a leaving page still follows the window.
            ZStack {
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
                        // The compact row leaves first.
                        .animation(.easeOut(duration: 0.22).delay(0.08), value: risen)
                        ZStack {
                            Group {
                                switch placement.page {
                                case .player:
                                    if audioPicker, let system { outputPicker(system) } else { player }
                                case .weather: IslandWeather(model: forecast, shown: risen)
                                case .timer: IslandTimerPage(timer: timer, tint: meterTint, shown: risen)
                                case .notes: IslandNotes(memo: $memo, shown: risen)
                                case .calendar: IslandCalendar(tint: meterTint, shown: risen)
                                case .mirror: IslandMirror(shown: risen)
                                }
                            }
                            .id(placement.page)
                            .transition(reduceMotion ? .identity : AnyTransition(PageSlide(placement: placement)))
                        }
                        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: placement.page)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, IslandPlacement.margin)
                    .padding(.bottom, IslandPlacement.bottom)
                    .frame(width: placement.expandedWidth, height: placement.expandedHeight)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.14))))
                    .onAppear { risen = true }
                    .onDisappear { risen = false }
                }
            }
            .modifier(GrowsWithIsland(full: CGSize(width: placement.expandedWidth, height: placement.expandedHeight)))
            if !placement.expanded {
                Button { expand(true) } label: {
                    VStack(spacing: 0) {
                        compactRow
                        .modifier(FollowsSwipe(answer: placement.swipe))
                        .frame(height: placement.compactHeight)
                        if placement.announcementBelow, placement.announcement != nil || placement.strip != nil {
                            words
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .contentShape(outline)
                }
                .accessibilityLabel(timerEnabled && timer.finished ? "Notch Island, timer done" : "Notch Island")
                .accessibilityValue(placement.announcement ?? "")
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.1)),
                                        removal: .opacity.animation(.easeOut(duration: 0.08))))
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
                    // Plain rectangles of color are cheap to blend from one cover to the next. Drawn shapes are not.
                    .overlay(LinearGradient(colors: [.clear, meterTint.opacity(0.4)], startPoint: UnitPoint(x: 0.5, y: 0.12), endPoint: .bottom))
                    .overlay(LinearGradient(colors: [.clear, meterTint.opacity(0.6)], startPoint: .top, endPoint: .bottom).mask(outline.strokeBorder(.white, lineWidth: 1)))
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
        .onChange(of: timer.finished) { _, finished in
            // The bell brings its page along, but never in the middle of a note.
            guard finished, timerEnabled, placement.expanded, placement.page != .notes else { return }
            placement.open(.timer, reduceMotion: reduceMotion)
            resize()
        }
        .onExitCommand {
            if audioPicker { audioPicker = false } else { expand(false) }
        }
        .onChange(of: media.artwork, initial: true) { _, image in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.6)) {
                meterTint = albumPalette(image).map { Color(nsColor: $0.primary.onBlack) } ?? .white
            }
        }
    }

    // The record on one side of the notch, the time or the bars on the other.
    private var compactRow: some View {
        let timing = timerEnabled && (timer.active || timer.finished)
        return HStack(spacing: 0) {
            Group {
                if media.track != nil {
                    SpinningRecord(artwork: media.artwork, size: 18, label: 0.7,
                                   turning: media.track?.isPlaying == true && !reduceMotion)
                } else if timing {
                    Image(systemName: "timer").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                }
            }
            .modifier(MakesWay(side: \.back))
            Spacer(minLength: 6)
            if !placement.announcementBelow, placement.announcement != nil || placement.strip != nil {
                words
                Spacer(minLength: 6)
            }
            Group {
                if timing {
                    if timer.finished {
                        TimerBell().foregroundStyle(meterTint)
                    } else {
                        TimerText(timer: timer).font(Font(IslandTimer.font)).foregroundStyle(meterTint.opacity(timer.paused == nil ? 1 : 0.5))
                    }
                } else if media.track != nil {
                    HStack(spacing: 5) {
                        if let system { IslandAudioOutput(system: system, compact: true) }
                        IslandPlaybackBars(playing: media.track?.isPlaying == true, tint: meterTint)
                    }
                    .foregroundStyle(.white.opacity(0.7))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .transition(.takingTurns)
            .modifier(MakesWay(side: \.forward))
        }
        // Beside a notch the row stands in the middle between the notch and the edge.
        .padding(.horizontal, placement.announcementBelow ? 3 : 0)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: timing)
    }

    // The song name for a moment, then the line being sung.
    private var words: some View {
        ZStack {
            if let name = placement.announcement {
                Text(name).font(Font(SongAnnouncer.font)).lineLimit(1).truncationMode(.tail).transition(.takingTurns)
            } else if let width = placement.strip {
                LyricStage(score: media.score, look: LyricLook(style: "Island", tint: NSColor(meterTint).inRGB,
                                                               reduced: reduceMotion, lowPower: power.on),
                           playing: media.track?.isPlaying == true, clock: media.clockRevision, offset: lyricsOffset + media.songTiming,
                           restsWhenCovered: true) { media.position }
                    .frame(width: width)
                    .transition(.takingTurns)
            }
        }
        .frame(height: 18)
        // Below a notch the round corners need room.
        .padding(.horizontal, placement.announcementBelow ? 12 : 0)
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
        IslandOutputs(outputs: audioOutputs, failed: outputError, tint: meterTint, choose: { output in
            if system.selectAudioOutput(output.id) {
                audioPicker = false
            } else {
                outputError = true
                audioOutputs = system.audioOutputs()
            }
        }, done: { audioPicker = false })
    }

    private var player: some View {
        Group {
            if let track = media.track {
                IslandPlayer(media: media, track: track, tint: meterTint, vinyl: coverStyle == "Small Vinyl",
                             coverSize: size == "Big" ? 76 : 60, system: system, chooseOutput: {
                    guard let system else { return }
                    audioOutputs = system.audioOutputs()
                    outputError = false
                    audioPicker = true
                }, shown: risen)
            } else {
                IslandNotice(icon: "music.note", title: "Nothing Playing",
                             message: media.access?.message ?? "Play music in Spotify or Music.",
                             button: media.access == nil ? nil : "Connect", shown: risen) { media.connect() }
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
        // Six pages still fit beside the notch.
        let slot = min(12, 43 / CGFloat(max(1, pages.count - 1)))
        return HStack(spacing: 0) {
            ForEach(pages, id: \.self) { page in
                // The dot under the pointer takes the wide place, so its icon has room and the row keeps its length.
                PageDot(page: page, current: placement.page == page, pointed: pointedPage == page,
                        width: (pointedPage ?? placement.page) == page ? PageDot.wide : slot) {
                    placement.open(page, reduceMotion: reduceMotion)
                    resize()
                } hover: { inside in
                    if inside { pointedPage = page } else if pointedPage == page { pointedPage = nil }
                }
            }
        }
        .padding(.leading, -2)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: pointedPage)
        .onChange(of: pages) { _, available in
            if !available.contains(placement.page) { placement.page = .player }
        }
    }
}

// A dot for each page. Under the pointer it shows what is there.
private struct PageDot: View {
    static let wide: CGFloat = 17
    let page: IslandPage
    let current: Bool
    let pointed: Bool
    let width: CGFloat
    let action: () -> Void
    let hover: (Bool) -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Capsule().fill(.white.opacity(current ? 0.92 : 0.28))
                    .frame(width: current && width == Self.wide ? 13 : 4.5, height: 4.5)
                    .scaleEffect(pointed ? 0.4 : 1).opacity(pointed ? 0 : 1)
                Image(systemName: page.icon).font(.system(size: 9.5, weight: .bold)).fixedSize()
                    .scaleEffect(pointed ? 1 : 0.4).opacity(pointed ? 1 : 0)
            }
            .frame(width: width, height: 20)
            .contentShape(Rectangle())
        }
        .onHover(perform: hover)
        .accessibilityLabel(page.rawValue).accessibilityAddTraits(current ? [.isSelected] : [])
        .help(page.rawValue)
    }
}

// Pages slide the way the person moves. The old one fades first, so two never lie on top of each other.
private struct PageSlide: Transition {
    // Asked only while a page moves. A page that leaves would otherwise go the way it once came.
    let placement: IslandPlacement

    func body(content: Content, phase: TransitionPhase) -> some View {
        let side: CGFloat = placement.forward ? 26 : -26
        content
            .offset(x: phase == .willAppear ? side : (phase == .didDisappear ? -side : 0))
            .animation(phase == .didDisappear ? .easeOut(duration: 0.13) : .easeOut(duration: 0.24).delay(0.07)) {
                $0.opacity(phase.isIdentity ? 1 : 0)
            }
    }
}

// The open page grows and shrinks with the Island's window, so nothing is cut off at the sides.
private struct GrowsWithIsland: ViewModifier {
    let full: CGSize

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            content.frame(width: full.width, height: full.height)
                .scaleEffect(min(1, max(0.1, geometry.size.width / max(1, full.width))), anchor: .top)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
    }
}

extension AnyTransition {
    // Old words leave before new ones arrive, so two texts never lie on top of each other.
    static var takingTurns: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12)))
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
            Image(systemName: Headphones.icon(system.outputName))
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
    @ObservedObject private var power = PowerSaving.shared

    var body: some View {
        PlaybackBars(playing: playing && !reduceMotion, tint: tint, lowPower: power.on)
            .frame(width: 20, height: 15)
            .accessibilityHidden(true)
    }
}
