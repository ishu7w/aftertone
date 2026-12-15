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

@MainActor
final class IslandTimer: ObservableObject {
    @Published var hours = 0
    @Published var minutes = 5
    @Published var seconds = 0
    @Published var end: Date?
    @Published var finished = false
    private var alarm: Task<Void, Never>?
    deinit { alarm?.cancel() }
    var duration: Int { hours * 3600 + minutes * 60 + seconds }

    func start() {
        let length = duration
        guard length > 0 else { return }
        cancel()
        end = Date().addingTimeInterval(Double(length))
        alarm = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(length))
            guard !Task.isCancelled, let self else { return }
            self.end = nil
            self.finished = true
            NSSound.beep()
        }
    }

    func cancel() {
        alarm?.cancel()
        end = nil
        finished = false
    }

    func remaining(at date: Date) -> TimeInterval { max(0, end?.timeIntervalSince(date) ?? 0) }
}

private struct IslandCalendar: View {
    @StoredViewState private var events: [EKEvent] = []
    @StoredViewState private var message = "Allow Calendar to see your next events."
    @StoredViewState private var store = EKEventStore()
    @StoredViewState private var requestingAccess = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if events.isEmpty {
                Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                    Button("Allow Calendar") { requestingAccess = true }
                        .disabled(requestingAccess)
                }
            } else {
                ForEach(events, id: \.self) { event in
                    HStack {
                        Text(event.title ?? "Event").lineLimit(1)
                        Spacer()
                        Text(event.startDate, style: .time).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await load(request: false) }
        .task(id: requestingAccess) {
            guard requestingAccess else { return }
            await load(request: true)
            requestingAccess = false
        }
    }

    @MainActor private func load(request: Bool) async {
        do {
            if request { _ = try await store.requestFullAccessToEvents() }
            guard !Task.isCancelled else { return }
            if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                message = "Allow Calendar to see your next events."
                return
            }
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
                message = "Allow Calendar access in System Settings."
                return
            }
            let start = Date()
            let predicate = store.predicateForEvents(withStart: start, end: start.addingTimeInterval(86400), calendars: nil)
            events = Array(store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.prefix(4))
            message = "No events in the next 24 hours."
        } catch {
            message = "Calendar access is unavailable."
        }
    }
}

private struct IslandWeather: View {
    @ObservedObject var model: IslandForecast

    var body: some View {
        VStack(spacing: 9) {
            if let forecast = model.forecast {
                HStack(spacing: 7) {
                    Image(systemName: forecast.current.icon)
                    Text(forecast.current.temperature.formatted(.number.precision(.fractionLength(0))) + "°")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                    Spacer()
                    Link("Open-Meteo", destination: URL(string: "https://open-meteo.com")!)
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                    Button { model.request() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.loading)
                    .accessibilityLabel("Refresh Weather")
                }
                HStack {
                    ForEach(Array(forecast.hours.filter { $0.time > Date().timeIntervalSince1970 }.prefix(6))) { hour in
                        VStack(spacing: 5) {
                            Text(Date(timeIntervalSince1970: hour.time).formatted(.dateTime.hour()))
                            Image(systemName: hour.reading.icon)
                            Text(hour.reading.temperature.formatted(.number.precision(.fractionLength(0))) + "°")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity)
                    }
                }
                if let message = model.message {
                    Text(message).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                Text(model.message ?? "See the current weather and the next six hours.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(model.loading ? "Loading…" : "Use My Location") { model.request() }
                    .disabled(model.loading)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(.white.opacity(0.12), in: Capsule())
                Text("Shares approximate coordinates with Open-Meteo.")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .onAppear { model.refreshIfStale() }
    }
}

private struct ForecastResponse: Decodable {
    struct Reading: Decodable {
        let temperature: Double
        let code: Int
        enum CodingKeys: String, CodingKey {
            case temperature = "temperature_2m"
            case code = "weather_code"
        }
        var icon: String {
            switch code {
            case 0: "sun.max.fill"
            case 1...2: "cloud.sun.fill"
            case 3: "cloud.fill"
            case 45...48: "cloud.fog.fill"
            case 71...77, 85...86: "cloud.snow.fill"
            case 95...99: "cloud.bolt.rain.fill"
            default: "cloud.rain.fill"
            }
        }
    }
    struct Hourly: Decodable {
        let time: [Double]
        let temperature: [Double]
        let code: [Int]
        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case code = "weather_code"
        }
    }
    struct Hour: Identifiable {
        let time: Double
        let reading: Reading
        var id: Double { time }
    }
    let current: Reading
    let hourly: Hourly
    var hours: [Hour] {
        zip(hourly.time, zip(hourly.temperature, hourly.code)).map { time, details in
            Hour(time: time, reading: Reading(temperature: details.0, code: details.1))
        }
    }
}

@MainActor
private final class IslandForecast: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var forecast: ForecastResponse?
    @Published var message: String?
    @Published var loading = false
    private let manager = CLLocationManager()
    private var waitingForPermission = false
    private var requestedLocation = false
    private var fetchedAt = Date.distantPast

    func refreshIfStale() {
        guard forecast != nil, !loading, Date().timeIntervalSince(fetchedAt) > 900 else { return }
        request()
    }

    func request() {
        guard !loading else { return }
        loading = true
        message = nil
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        requestedLocation = false
        waitingForPermission = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: resolvePermission()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if waitingForPermission { resolvePermission() }
    }

    private func resolvePermission() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            waitingForPermission = false
            requestedLocation = true
            manager.requestLocation()
        case .notDetermined: break
        default:
            waitingForPermission = false
            loading = false
            message = "Location is unavailable. Check Location Services in System Settings."
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requestedLocation = false
        loading = false
        message = "Could not find your approximate location."
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requestedLocation else { return }
        requestedLocation = false
        guard let location = locations.last else {
            loading = false
            message = "Could not find your approximate location."
            return
        }
        Task {
            defer { loading = false }
            var request = URLComponents()
            request.scheme = "https"
            request.host = "api.open-meteo.com"
            request.path = "/v1/forecast"
            let latitude = (location.coordinate.latitude * 10).rounded() / 10
            let longitude = (location.coordinate.longitude * 10).rounded() / 10
            request.queryItems = [
                .init(name: "latitude", value: String(latitude)), .init(name: "longitude", value: String(longitude)),
                .init(name: "current", value: "temperature_2m,weather_code"),
                .init(name: "hourly", value: "temperature_2m,weather_code"),
                .init(name: "forecast_hours", value: "7"), .init(name: "timeformat", value: "unixtime")
            ]
            guard let url = request.url else { return }
            do {
                let (data, response) = try await MediaNetwork.session.data(for: URLRequest(url: url, timeoutInterval: 10))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                forecast = try JSONDecoder().decode(ForecastResponse.self, from: data)
                fetchedAt = Date()
            } catch {
                message = "The forecast is unavailable right now."
            }
        }
    }
}

private struct IslandMirror: View {
    @StoredViewState private var active = false
    @StoredViewState private var requestingAccess = false
    @StoredViewState private var message: String?

    var body: some View {
        VStack(spacing: 6) {
            if active {
                MirrorPreview(onFailure: { active = false; message = "The camera is unavailable." })
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Button("Turn Off Camera") { active = false }.font(.system(size: 10))
            } else {
                Image(systemName: "camera.fill").font(.system(size: 19))
                if let message { Text(message).font(.system(size: 10)).foregroundStyle(.secondary) }
                Button("Turn On Camera") { requestingAccess = true }
                .disabled(requestingAccess)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(.white.opacity(0.12), in: Capsule())
            }
        }
        .task(id: requestingAccess) {
            guard requestingAccess else { return }
            defer { requestingAccess = false }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            active = granted
            message = granted ? nil : "Allow Camera access in System Settings."
        }
    }
}

private final class MirrorCameraView: NSView {
    private let camera = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.needle.recreation.mirror")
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

    private func barHeight(at time: TimeInterval, index: Int) -> CGFloat {
        guard playing && !reduceMotion else { return 7.5 }
        let offset = Double(index)
        let phase = time * (8 + offset) + offset * 1.9
        let wave = (sin(phase) + 1) / 2
        return CGFloat(4 + 10 * sqrt(wave))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !playing || reduceMotion)) { context in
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
