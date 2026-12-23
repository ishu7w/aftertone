import AppKit
import AVFoundation
import EventKit
import SwiftUI

// The pages of the open Island besides the player.

// MARK: Pieces

// A button with a word on it.
struct IslandPill: ButtonStyle {
    var solid = false
    // Takes all the room its row offers.
    var wide = false

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: IslandPill
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @StoredViewState private var hovering = false

        var body: some View {
            let near = hovering && enabled
            let light = style.solid ? (near ? 1 : 0.92) : (near ? 0.21 : 0.12)
            configuration.label
                .font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(style.solid ? .black : .white)
                .padding(.horizontal, style.wide ? 4 : 13)
                .frame(maxWidth: style.wide ? .infinity : nil)
                .frame(height: 28)
                .background(.white.opacity(light), in: Capsule())
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
                .opacity(enabled ? (reduceMotion && configuration.isPressed ? 0.6 : 1) : 0.4)
                .animation(.spring(response: 0.26, dampingFraction: 0.58), value: configuration.isPressed)
                .animation(.smooth(duration: 0.18), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

// What a page says when it has nothing to show yet, and what to do about it.
struct IslandNotice: View {
    let icon: String
    let title: String
    let message: String
    var button: String?
    var busy = false
    var shown = true
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                .frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle())
                .padding(.bottom, 2)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .bold))
            Text(message).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.58))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button, action: action).buttonStyle(IslandPill()).disabled(busy).padding(.top, 4)
            }
        }
        .modifier(Rise(order: 0, shown: shown))
    }
}

// The place in System Settings where a permission can be given later.
enum PrivacyPane: String {
    case calendar = "Privacy_Calendars", camera = "Privacy_Camera", location = "Privacy_LocationServices", sound = "Privacy_AudioCapture"

    @MainActor func open() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + rawValue) else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: Timer

struct IslandTimerPage: View {
    @ObservedObject var timer: IslandTimer
    let tint: Color
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let ring: CGFloat = 126

    var body: some View {
        ZStack {
            if timer.active || timer.finished {
                HStack(spacing: 22) {
                    dial.frame(width: Self.ring, height: Self.ring).modifier(Rise(order: 0, shown: shown))
                    details.modifier(Rise(order: 1, shown: shown))
                    Spacer(minLength: 0)
                }
                .transition(.takingTurns)
            } else {
                choice.transition(.takingTurns)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: timer.active || timer.finished)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: timer.finished)
    }

    private var choice: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                TimeWheel(name: "hr", label: "Hours", value: $timer.hours, count: 24)
                    // The digits, not their hover plate, line up with the buttons below.
                    .padding(.leading, -TimeWheel.side)
                colon
                TimeWheel(name: "min", label: "Minutes", value: $timer.minutes, count: 60)
                colon
                TimeWheel(name: "sec", label: "Seconds", value: $timer.seconds, count: 60, step: 5)
                Spacer(minLength: 12)
                Button { timer.start() } label: { Image(systemName: "play.fill").offset(x: 1.5) }
                    .buttonStyle(IslandPress(size: 58, icon: 23, solid: true))
                    .disabled(timer.duration == 0)
                    .accessibilityLabel("Start Timer").help("Start")
            }
            .modifier(Rise(order: 0, shown: shown))
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                ForEach([1, 5, 10, 25], id: \.self) { minutes in
                    Button("\(minutes) min") { timer.start(minutes: minutes) }
                        .buttonStyle(IslandPill(wide: true))
                        .accessibilityLabel("Start \(minutes)-minute timer")
                }
            }
            .modifier(Rise(order: 1, shown: shown))
        }
    }

    private var colon: some View {
        Text(":").font(.system(size: 32, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.3))
            .frame(width: 8).offset(y: -3)
    }

    private var dial: some View {
        ZStack {
            TimerRing(end: timer.end, left: timer.paused ?? 0, length: timer.length, full: timer.finished, tint: NSColor(tint))
            if timer.finished {
                TimerBell().font(.system(size: 36, weight: .semibold))
                    .transition(reduceMotion ? .takingTurns : .scale(scale: 0.6).animation(.spring(response: 0.36, dampingFraction: 0.62).delay(0.1)).combined(with: .takingTurns))
            } else {
                TimerText(timer: timer)
                    // The size follows the longest text, so it never changes on the way down.
                    .font(.system(size: timer.length >= 36_000 ? 21 : (timer.length >= 3600 ? 24 : 32), weight: .semibold, design: .rounded))
                    .transition(.takingTurns)
                    .opacity(timer.paused == nil ? 1 : 0.5)
                    .animation(.smooth(duration: 0.2), value: timer.paused == nil)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(timer.finished ? "Time’s Up" : (timer.paused == nil ? "Timer" : "Paused")).font(.system(size: 17, weight: .bold))
                .id(timer.finished).transition(.takingTurns)
            Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.58)).lineLimit(1)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: note)
            Group {
                if timer.finished {
                    HStack(spacing: 8) {
                        Button("Dismiss") { timer.cancel() }.buttonStyle(IslandPill(solid: true))
                        Button("Repeat") { timer.start() }.buttonStyle(IslandPill())
                    }
                    .transition(.takingTurns)
                } else {
                    HStack(spacing: 9) {
                        Button { timer.paused == nil ? timer.pause() : timer.resume() } label: {
                            Image(systemName: timer.paused == nil ? "pause.fill" : "play.fill")
                                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace.offUp))
                                .offset(x: timer.paused == nil ? 0 : 1)
                        }
                        .buttonStyle(IslandPress(size: 38, icon: 16, solid: true))
                        .accessibilityLabel(timer.paused == nil ? "Pause Timer" : "Resume Timer")
                        Button("+1 min") { timer.add(60) }.buttonStyle(IslandPill()).accessibilityLabel("Add One Minute")
                            .disabled(timer.length >= IslandTimer.longest)
                        Button { timer.cancel() } label: { Image(systemName: "xmark") }
                            .buttonStyle(IslandPress(size: 28, icon: 11, plate: 0.12))
                            .accessibilityLabel("Cancel Timer").help("Cancel")
                    }
                    .transition(.takingTurns)
                }
            }
            .padding(.top, 11)
        }
    }

    private var note: String {
        if let end = timer.end { return "Ends at " + end.formatted(date: .omitted, time: .shortened) }
        // Repeat starts the time that was set, without the added minutes.
        return timer.finished ? IslandTimer.name(Double(timer.duration)) + " timer" : IslandTimer.name(timer.length) + " in total"
    }
}

// The time left, changing exactly when a second is over.
struct TimerText: View {
    @ObservedObject var timer: IslandTimer

    var body: some View {
        Group {
            if let end = timer.end {
                // Whole seconds counted back from the end, so 0:00 and the bell come together.
                TimelineView(.periodic(from: end.addingTimeInterval(-IslandTimer.seconds(end.timeIntervalSinceNow)), by: 1)) { context in
                    text(timer.remaining(at: context.date))
                }
            } else {
                text(timer.remaining(at: .now))
            }
        }
        .monospacedDigit()
    }

    private func text(_ left: TimeInterval) -> some View {
        Text(IslandTimer.text(left)).accessibilityLabel("Time left").accessibilityValue(IslandTimer.spoken(left))
    }
}

// The bell moves when it appears.
struct TimerBell: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var ringing = false

    var body: some View {
        Image(systemName: "bell.fill")
            .symbolEffect(.bounce, options: .repeat(3).speed(0.8), value: ringing)
            .onAppear { ringing = !reduceMotion }
    }
}

// Two large digits to scroll, click or drag.
private struct TimeWheel: View {
    let name: String
    let label: String
    @Binding var value: Int
    let count: Int
    var step = 1
    static let width: CGFloat = 72
    // The empty part beside the digits.
    static let side: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var hovering = false
    @StoredViewState private var dragged = 0

    var body: some View {
        VStack(spacing: 0) {
            arrow("chevron.up", by: 1, "More " + label)
            Text(String(format: "%02d", value))
                .font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white.opacity(value == 0 && !hovering ? 0.35 : 1))
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
                .frame(width: Self.width, height: 48)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                    let steps = Int(-drag.translation.height / 13)
                    if steps != dragged { move(steps - dragged) }
                    dragged = steps
                }.onEnded { _ in dragged = 0 })
            ZStack {
                Text(name).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.45)).opacity(hovering ? 0 : 1)
                arrow("chevron.down", by: -1, "Fewer " + label)
            }
        }
        .frame(width: Self.width)
        .background(.white.opacity(hovering ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.18), value: hovering)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: value)
        .modifier(ScrollSteps { move($0) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue("\(value)")
        .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
    }

    private func move(_ steps: Int) {
        value = IslandTimer.turned(value, by: steps * step, count: count)
    }

    private func arrow(_ icon: String, by steps: Int, _ hint: String) -> some View {
        Button { move(steps) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).frame(width: Self.width, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(IslandPress(icon: 10, hover: 1.15)).buttonRepeatBehavior(.enabled)
        .opacity(hovering ? 0.75 : 0)
        .help(hint)
    }
}

// Turns a wheel or two fingers over a view into steps.
struct ScrollSteps: ViewModifier {
    let step: (Int) -> Void
    @StoredViewState private var monitor: Any?

    // Collects small movements until they make a step.
    struct Counter {
        private var sum: CGFloat = 0

        mutating func add(_ up: CGFloat, precise: Bool) -> Int {
            // One notch of a mouse wheel is one step.
            guard precise else { return up == 0 ? 0 : (up > 0 ? 1 : -1) }
            if sum * up < 0 { sum = 0 }
            sum += up
            let steps = Int(sum / 11)
            sum -= CGFloat(steps) * 11
            return steps
        }
    }

    func body(content: Content) -> some View {
        content.onHover { $0 ? begin() : end() }.onDisappear(perform: end)
    }

    private func begin() {
        guard monitor == nil else { return }
        var counter = Counter()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }
            // The number stops with the fingers instead of rolling on.
            guard event.momentumPhase.isEmpty else { return nil }
            // Up is more, whatever the scroll direction in System Settings.
            let up = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            let steps = counter.add(up, precise: event.hasPreciseScrollingDeltas)
            if steps != 0 {
                step(steps)
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            return nil
        }
    }

    private func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// The window server empties the ring on its own, so a running timer costs nothing.
private struct TimerRing: NSViewRepresentable {
    let end: Date?
    let left: TimeInterval
    let length: TimeInterval
    let full: Bool
    let tint: NSColor

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.show(self) }

    final class RingView: NSView {
        private let track = CAShapeLayer(), arc = CAShapeLayer()
        private var ring: TimerRing?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for part in [track, arc] {
                part.fillColor = nil
                part.lineWidth = 7
                part.lineCap = .round
                layer?.addSublayer(part)
            }
            track.strokeColor = NSColor.white.withAlphaComponent(0.13).cgColor
            arc.strokeEnd = 0
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            // From the top, clockwise.
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: max(1, min(bounds.width, bounds.height) / 2 - 4),
                        startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for part in [track, arc] {
                part.frame = bounds
                part.path = path
            }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { run(settle: false) }
        }

        func show(_ next: TimerRing) {
            let old = ring
            ring = next
            arc.strokeColor = next.tint.cgColor
            guard old?.end != next.end || old?.left != next.left || old?.length != next.length || old?.full != next.full else { return }
            if window != nil { run(settle: old != nil) }
        }

        private func run(settle: Bool) {
            guard let ring else { return }
            let length = max(1, ring.length), left = ring.end?.timeIntervalSinceNow ?? ring.left
            let part = ring.full ? 1 : min(1, max(0, left / length))
            let from = arc.presentation().map { Double($0.strokeEnd) } ?? part
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arc.removeAnimation(forKey: "run")
            let running = ring.end != nil && left > 0
            arc.strokeEnd = running ? 0 : part
            let pace = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !settle ? 0 : 0.35
            if running {
                // A change of the time glides into its place first.
                let run = CAKeyframeAnimation(keyPath: "strokeEnd")
                run.values = [pace == 0 ? part : from, max(0, left - pace) / length, 0]
                run.keyTimes = [0, NSNumber(value: min(0.5, pace / left)), 1]
                run.duration = left
                run.fillMode = .backwards
                // The end moves a point or two a second.
                run.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 60, preferred: 30)
                arc.add(run, forKey: "run")
            } else if pace > 0 {
                let move = CABasicAnimation(keyPath: "strokeEnd")
                move.fromValue = from
                move.duration = pace
                move.fillMode = .backwards
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                arc.add(move, forKey: "run")
            }
            CATransaction.commit()
        }
    }
}

// MARK: Weather

struct IslandWeather: View {
    @ObservedObject var model: IslandForecast
    let shown: Bool

    var body: some View {
        Group {
            if let forecast = model.forecast {
                VStack(spacing: 0) {
                    now(forecast).modifier(Rise(order: 0, shown: shown))
                    Spacer(minLength: 8)
                    next(forecast).modifier(Rise(order: 1, shown: shown))
                }
            } else {
                IslandNotice(icon: "cloud.sun.fill", title: "Weather",
                             message: model.message ?? "Now and the next six hours. Your rounded location\ngoes to Open-Meteo.",
                             button: model.denied ? "Open Settings" : (model.loading ? "Loading…" : (model.message == nil ? "Use My Location" : "Try Again")),
                             busy: model.loading, shown: shown) {
                    if model.denied { PrivacyPane.location.open() } else { model.request() }
                }
            }
        }
        .onAppear { model.refreshIfStale() }
    }

    private func now(_ forecast: ForecastResponse) -> some View {
        HStack(spacing: 12) {
            Image(systemName: forecast.current.icon).symbolRenderingMode(.multicolor)
                .font(.system(size: 34)).frame(width: 48, height: 48)
            Text(ForecastResponse.degrees(forecast.current.temperature))
                .font(.system(size: 38, weight: .semibold, design: .rounded)).fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(forecast.current.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(forecast.summary).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.58)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { model.request() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(IslandPress(size: 24, icon: 10.5, plate: 0.12))
                .disabled(model.loading)
                .accessibilityLabel("Refresh Weather").help("Refresh")
        }
        .frame(height: 48)
    }

    private func next(_ forecast: ForecastResponse) -> some View {
        let now = Date().timeIntervalSince1970
        let hours = Array(forecast.hours.filter { $0.time > now }.prefix(6))
        // Rain gets its own row only when there is some.
        let wet = hours.contains { $0.reading.rainText != nil }
        return VStack(spacing: 5) {
            HStack(spacing: 0) {
                ForEach(hours) { hour in
                    VStack(spacing: 0) {
                        Text(Date(timeIntervalSince1970: hour.time).formatted(.dateTime.hour()))
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                        Image(systemName: hour.reading.icon).symbolRenderingMode(.multicolor)
                            .font(.system(size: 15)).frame(height: 25)
                        if wet {
                            Text(hour.reading.rainText ?? " ").font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color(red: 0.42, green: 0.78, blue: 1)).frame(height: 10)
                        }
                        Text(ForecastResponse.degrees(hour.reading.temperature))
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded)).padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(hour.reading.name)
                }
            }
            .padding(.vertical, 8)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack(spacing: 4) {
                if let message = model.message { Text(message + "  ·").foregroundStyle(.white.opacity(0.7)) }
                Link("Weather data by Open-Meteo", destination: URL(string: "https://open-meteo.com")!).foregroundStyle(.white.opacity(0.4))
            }
            .font(.system(size: 9, weight: .medium)).lineLimit(1)
        }
    }
}

// MARK: Calendar

struct CalendarEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    var allDay = false
    var color: CGColor?

    // Today comes before tomorrow, and a birthday does not push the next meeting off the page.
    static func next(_ events: [CalendarEvent], now: Date, count: Int, calendar: Calendar = .current) -> [CalendarEvent] {
        func place(_ event: CalendarEvent) -> (Date, Int, Date) {
            (calendar.startOfDay(for: max(event.start, now)), event.allDay ? 1 : 0, event.start)
        }
        return Array(events.filter { $0.end > now }.sorted { place($0) < place($1) }.prefix(count))
    }

    // When it is, in as few words as possible.
    func when(_ now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        func days(_ from: Date, _ to: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
        }
        // Tomorrow, a day of the week, or a date once that could mean two weeks.
        func name(_ day: Date) -> String {
            let away = days(now, day)
            return away == 1 ? "tomorrow" : (away < 7 ? style.weekday(.abbreviated) : style.month(.abbreviated).day()).format(day)
        }
        // The hour is no use for a day that far away.
        func moment(_ date: Date) -> String { days(now, date) < 7 ? name(date) + ", " + time.format(date) : name(date) }
        let later = days(now, start) > 0

        if allDay {
            // The last second still belongs to the event.
            let last = max(start, end.addingTimeInterval(-1))
            if later { return "Tomorrow" + (days(start, last) == 0 ? ", all day" : " – " + name(last)) }
            return days(now, last) <= 0 ? "All day" : "All day until " + name(last)
        }
        if start <= now {
            // Tonight ends after midnight.
            let tonight = days(now, end) == 0 || end.timeIntervalSince(now) < 43_200
            return "Until " + (tonight ? time.format(end) : moment(end))
        }
        let day = later ? "Tomorrow, " : ""
        if days(start, end) == 0 {
            return day + Date.IntervalFormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .format(start..<max(start, end))
        }
        let night = end.timeIntervalSince(start) <= 43_200
        return day + time.format(start) + "\u{2009}–\u{2009}" + (night ? time.format(end) : moment(end))
    }

    // How long until it begins, as long as that is soon.
    func countdown(_ now: Date) -> String? {
        guard !allDay, end > now else { return nil }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "Now" }
        if minutes < 60 { return "in \(minutes) min" }
        return minutes < 600 ? "in \((minutes + 30) / 60) hr" : nil
    }
}

struct IslandCalendar: View {
    let tint: Color
    let shown: Bool
    // Kept for the next visit, so the page is complete at once.
    private static var known: [CalendarEvent]?
    @StoredViewState private var events: [CalendarEvent]? = IslandCalendar.known
    @StoredViewState private var status = EKEventStore.authorizationStatus(for: .event)
    @StoredViewState private var asking = false
    @StoredViewState private var changes = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if events == nil, status != .fullAccess {
                let ask = status == .notDetermined
                IslandNotice(icon: "calendar", title: "Calendar",
                             message: ask ? "See your next events here." : "Allow Calendar access in System Settings.",
                             button: ask ? "Allow Calendar" : "Open Settings", busy: asking, shown: shown) {
                    if ask { asking = true } else { PrivacyPane.calendar.open() }
                }
            } else {
                TimelineView(.everyMinute) { context in
                    let coming = CalendarEvent.next(events ?? [], now: context.date, count: 4)
                    if coming.isEmpty { free(context.date) } else { plans(coming, context.date) }
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: events == nil)
        .task(id: changes) { await load() }
        .task(id: asking) {
            guard asking else { return }
            _ = try? await CalendarStore.shared.requestFullAccessToEvents()
            guard !Task.isCancelled else { return }
            asking = false
            changes += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in changes += 1 }
    }

    private func plans(_ coming: [CalendarEvent], _ now: Date) -> some View {
        // Only the next one counts down. What is already running says so.
        let next = coming.first { !$0.allDay && $0.start > now }
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                day(now)
                Text(now.formatted(.dateTime.month(.wide))).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            }
            .fixedSize().frame(minWidth: 58, alignment: .leading)
            .accessibilityElement(children: .combine)
            .modifier(Rise(order: 0, shown: shown))
            VStack(spacing: 4) {
                ForEach(coming) { event in
                    Button(action: openCalendar) {
                        row(event, now, note: event.start <= now || event.id == next?.id ? event.countdown(now) : nil)
                    }
                    .buttonStyle(IslandPress(hover: 1.01))
                    .help("Open Calendar")
                }
            }
            .modifier(Rise(order: 1, shown: shown))
        }
    }

    // A free day gets the middle of the page to itself.
    private func free(_ now: Date) -> some View {
        VStack(spacing: 0) {
            day(now)
            Text("Nothing Planned").font(.system(size: 14, weight: .bold)).padding(.top, 7)
            Text("Your next 24 hours are free.").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.58)).padding(.top, 4)
        }
        .accessibilityElement(children: .combine)
        .modifier(Rise(order: 0, shown: shown && events != nil))
    }

    @ViewBuilder private func day(_ date: Date) -> some View {
        Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
        Text(Calendar.current.component(.day, from: date).formatted())
            .font(.system(size: 42, weight: .semibold, design: .rounded)).padding(.vertical, -3)
    }

    private func row(_ event: CalendarEvent, _ now: Date, note: String?) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(event.color.map { Color(cgColor: $0) } ?? tint).frame(width: 3.5, height: 27)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Text(event.when(now)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let note {
                Text(note).font(.system(size: 10.5, weight: .bold)).foregroundStyle(tint).fixedSize()
            }
        }
        .frame(height: 35)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func openCalendar() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    private func load() async {
        status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess else { return }
        let found = await CalendarStore.read()
        guard !Task.isCancelled else { return }
        Self.known = found
        events = found
    }
}

private enum CalendarStore {
    // Opening the store takes a moment, so one serves every visit.
    static let shared = EKEventStore()

    // Reading can take longer than a frame, so it happens away from the main thread.
    static func read() async -> [CalendarEvent] {
        let now = Date()
        let events = shared.events(matching: shared.predicateForEvents(withStart: now, end: now.addingTimeInterval(86_400), calendars: nil))
        return events.filter { event in
            event.status != .canceled && event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
        }.map {
            CalendarEvent(id: $0.calendarItemIdentifier + "\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Event",
                          start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay, color: $0.calendar?.cgColor)
        }
    }
}

// MARK: Notes

struct IslandNotes: View {
    @Binding var memo: String
    let shown: Bool
    @StoredViewState private var copied = false
    // The last note cleared, until something new is written.
    @StoredViewState private var cleared: String?

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $memo)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Note")
                if memo.isEmpty {
                    Text("Write anything…").font(.system(size: 13)).foregroundStyle(.white.opacity(0.35))
                        .padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 9)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .modifier(Rise(order: 0, shown: shown))
            HStack(spacing: 6) {
                Text("Saved on this Mac").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.4))
                Spacer()
                if let cleared, memo.isEmpty {
                    Button { memo = cleared } label: { Image(systemName: "arrow.uturn.backward") }
                        .accessibilityLabel("Bring Note Back").help("Undo")
                } else if !memo.isEmpty {
                    Button(action: copy) { Image(systemName: copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace)) }
                        .accessibilityLabel("Copy Note").help("Copy")
                    Button { cleared = memo; memo = "" } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Clear Note").help("Clear")
                }
            }
            .buttonStyle(IslandPress(size: 24, icon: 10.5, plate: 0.12))
            .frame(height: 24)
            .modifier(Rise(order: 1, shown: shown))
        }
        .animation(.smooth(duration: 0.2), value: memo.isEmpty)
        .onChange(of: memo) { _, text in if !text.isEmpty { cleared = nil } }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = false }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(memo, forType: .string)
        withAnimation(.snappy(duration: 0.25)) { copied = true }
    }
}

// MARK: Mirror

struct IslandMirror: View {
    let shown: Bool
    @StoredViewState private var active = false
    @StoredViewState private var asking = false
    @StoredViewState private var failed = false
    @StoredViewState private var hovering = false

    var body: some View {
        Group {
            if active {
                MirrorPreview(onFailure: { active = false; failed = true })
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                    .overlay(alignment: .bottomTrailing) {
                        Button { active = false } label: { Image(systemName: "video.slash.fill") }
                            .buttonStyle(IslandPress(size: 30, icon: 12))
                            .background(.black.opacity(0.5), in: Circle())
                            .opacity(hovering ? 1 : 0.55)
                            .padding(9)
                            .accessibilityLabel("Turn Off Camera").help("Turn Off Camera")
                    }
                    .onHover { hovering = $0 }
                    .animation(.smooth(duration: 0.18), value: hovering)
                    .transition(.opacity)
            } else {
                let denied = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
                IslandNotice(icon: "camera.fill", title: "Mirror",
                             message: denied ? "Allow Camera access in System Settings."
                                 : (failed ? "The camera is unavailable." : "A quick look before your next call.\nNothing is recorded."),
                             button: denied ? "Open Settings" : "Turn On Camera", busy: asking, shown: shown) {
                    if denied { PrivacyPane.camera.open() } else { asking = true }
                }
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.25), value: active)
        .task(id: asking) {
            guard asking else { return }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            asking = false
            failed = false
            active = granted
        }
    }
}

private final class MirrorCameraView: NSView {
    private let camera = AVCaptureSession()
    private let queue = DispatchQueue(label: "io.github.ishu7w.Aftertone.mirror")
    private lazy var preview = AVCaptureVideoPreviewLayer(session: camera)

    init(onFailure: @escaping () -> Void) {
        super.init(frame: .zero)
        wantsLayer = true
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
        let session = camera
        queue.async { [weak self] in
            guard self != nil, let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                DispatchQueue.main.async(execute: onFailure)
                return
            }
            session.addInput(input)
            session.startRunning()
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        preview.frame = bounds
        preview.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
    }

    func stop() {
        let session = camera
        queue.async { if session.isRunning { session.stopRunning() } }
    }
}

private struct MirrorPreview: NSViewRepresentable {
    let onFailure: () -> Void
    func makeNSView(context: Context) -> MirrorCameraView { MirrorCameraView(onFailure: onFailure) }
    func updateNSView(_ view: MirrorCameraView, context: Context) {}
    static func dismantleNSView(_ view: MirrorCameraView, coordinator: ()) { view.stop() }
}

// MARK: Audio output

struct IslandOutputs: View {
    let outputs: [SystemFeatures.AudioOutput]
    let failed: Bool
    let tint: Color
    let choose: (SystemFeatures.AudioOutput) -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Audio Output").font(.system(size: 14, weight: .bold))
                Spacer()
                Button("Done", action: done).buttonStyle(IslandPill())
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(outputs) { output in
                        Button { choose(output) } label: { Row(output: output, tint: tint) }
                            .buttonStyle(IslandPress(hover: 1))
                            .accessibilityAddTraits(output.selected ? [.isSelected] : [])
                    }
                    if outputs.isEmpty { Text("No outputs available.").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.58)) }
                    if failed { Text("Couldn’t switch the audio output.").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.58)) }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private struct Row: View {
        let output: SystemFeatures.AudioOutput
        let tint: Color
        @StoredViewState private var hovering = false

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: output.icon).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(output.selected ? .black : .white.opacity(0.8))
                    .frame(width: 26, height: 26)
                    .background(output.selected ? tint : .white.opacity(0.12), in: Circle())
                Text(output.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if output.selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(tint) }
            }
            .padding(.horizontal, 8).frame(height: 37)
            .background(.white.opacity(output.selected ? 0.13 : (hovering ? 0.10 : 0.05)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.smooth(duration: 0.15), value: hovering)
        }
    }
}
