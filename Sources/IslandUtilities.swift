import AppKit
import AVFoundation
import CoreLocation
import EventKit
import SwiftUI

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

struct IslandCalendar: View {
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

struct IslandWeather: View {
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

struct ForecastResponse: Decodable {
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
final class IslandForecast: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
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

struct IslandMirror: View {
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
