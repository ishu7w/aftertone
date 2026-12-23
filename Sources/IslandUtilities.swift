import AppKit
import CoreLocation
import SwiftUI

@MainActor
final class IslandTimer: ObservableObject {
    @Published var hours = 0
    @Published var minutes = 5
    @Published var seconds = 0
    @Published private(set) var end: Date?
    // What was left when the timer was paused.
    @Published private(set) var paused: TimeInterval?
    @Published var finished = false
    // The whole time, with every minute added on the way.
    private(set) var length: TimeInterval = 0
    private var alarm: Task<Void, Never>?
    private var bell: NSSound?
    // What was left at the end, for the moment in which the numbers fade away.
    private var last: TimeInterval = 0
    // macOS slows down apps that show nothing. A running timer has to ring on time.
    private var activity: NSObjectProtocol?
    deinit { alarm?.cancel() }
    static let longest: TimeInterval = 86_400
    var duration: Int { hours * 3600 + minutes * 60 + seconds }
    var active: Bool { end != nil || paused != nil }

    func start() {
        guard duration > 0 else { return }
        cancel()
        length = Double(duration)
        run(until: Date().addingTimeInterval(length))
    }

    func start(minutes: Int) {
        hours = minutes / 60
        self.minutes = minutes % 60
        seconds = 0
        start()
    }

    func pause() {
        guard let end else { return }
        stop()
        paused = max(0.1, end.timeIntervalSinceNow)
        self.end = nil
    }

    func resume() {
        if let paused { run(until: Date().addingTimeInterval(paused)) }
    }

    func add(_ more: TimeInterval) {
        let more = min(more, Self.longest - length)
        guard active, more > 0 else { return }
        length += more
        if let paused { self.paused = paused + more }
        if let end { run(until: end.addingTimeInterval(more)) }
    }

    func cancel() {
        last = remaining(at: Date())
        stop()
        bell?.stop()
        end = nil
        paused = nil
        finished = false
    }

    private func stop() {
        alarm?.cancel()
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    private func run(until end: Date) {
        stop()
        self.end = end
        paused = nil
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Timer")
        alarm = Task { @MainActor [weak self] in
            // Without a limit macOS may wake a long timer half a minute late.
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow), tolerance: .milliseconds(20))
            guard !Task.isCancelled, let self else { return }
            last = 0
            self.end = nil
            finished = true
            // Three times, unless someone answers.
            for _ in 0..<3 {
                ring()
                try? await Task.sleep(for: .seconds(1.7))
                guard !Task.isCancelled else { return }
            }
            stop()
        }
    }

    private func ring() {
        bell = bell ?? NSSound(named: "Glass")
        bell?.stop()
        if bell?.play() != true { NSSound.beep() }
    }

    func remaining(at date: Date) -> TimeInterval { paused ?? end.map { max(0, $0.timeIntervalSince(date)) } ?? last }

    // A second counts until it is over, so five minutes begin with 5:00 and 0:00 is the end.
    static func seconds(_ left: TimeInterval) -> TimeInterval { max(0, (left - 0.01).rounded(.up)) }

    static func text(_ left: TimeInterval) -> String { overlayTime(seconds(left)) }

    // The same time in words, for VoiceOver.
    static func spoken(_ left: TimeInterval) -> String {
        Duration.seconds(seconds(left)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    static func name(_ length: TimeInterval) -> String {
        let total = Int(length.rounded()), minutes = total / 60 % 60, seconds = total % 60
        let parts = [(total / 3600, "hr"), (minutes, "min"), (seconds, "sec")].filter { $0.0 > 0 }
        return parts.map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }

    // The number after a turn of the wheel. It goes round at both ends.
    static func turned(_ value: Int, by change: Int, count: Int) -> Int {
        ((value + change) % count + count) % count
    }

    // How much room the time needs beside the notch. Nothing when there is no timer.
    var compactWidth: CGFloat {
        guard active else { return finished ? 14 : 0 }
        let longest = length >= 36_000 ? "00:00:00" : (length >= 3600 ? "0:00:00" : (length >= 600 ? "00:00" : "0:00"))
        return ceil((longest as NSString).size(withAttributes: [.font: Self.font]).width)
    }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
}

struct ForecastResponse: Decodable {
    struct Reading: Decodable {
        let temperature: Double
        let code: Int
        var feels: Double?
        var day: Int?
        var rain: Double?
        enum CodingKeys: String, CodingKey {
            case temperature = "temperature_2m"
            case code = "weather_code"
            case feels = "apparent_temperature"
            case day = "is_day"
        }
        private var night: Bool { day == 0 }

        var icon: String {
            switch code {
            case 0: night ? "moon.stars.fill" : "sun.max.fill"
            case 1...2: night ? "cloud.moon.fill" : "cloud.sun.fill"
            case 3: "cloud.fill"
            case 45...48: "cloud.fog.fill"
            case 51...55: "cloud.drizzle.fill"
            case 56...57, 66...67: "cloud.sleet.fill"
            case 65, 82: "cloud.heavyrain.fill"
            case 71...77, 85...86: "cloud.snow.fill"
            case 80...81: night ? "cloud.moon.rain.fill" : "cloud.sun.rain.fill"
            case 95...99: "cloud.bolt.rain.fill"
            default: "cloud.rain.fill"
            }
        }

        var name: String {
            switch code {
            case 0: night ? "Clear" : "Sunny"
            case 1: night ? "Mostly Clear" : "Mostly Sunny"
            case 2: "Partly Cloudy"
            case 3: "Cloudy"
            case 45...48: "Fog"
            case 51...55: "Drizzle"
            case 56...57, 66...67: "Freezing Rain"
            case 61: "Light Rain"
            case 65: "Heavy Rain"
            case 71: "Light Snow"
            case 75: "Heavy Snow"
            case 72...77: "Snow"
            case 80...81: "Showers"
            case 82: "Heavy Showers"
            case 85...86: "Snow Showers"
            case 95...99: "Thunderstorm"
            default: "Rain"
            }
        }

        // A small chance is not worth a line.
        var rainText: String? { rain.flatMap { $0 >= 10 ? "\(Int($0.rounded()))%" : nil } }
    }
    struct Hourly: Decodable {
        let time: [Double]
        let temperature: [Double?]
        let code: [Int?]
        let day: [Int?]?
        let rain: [Double?]?
        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case code = "weather_code"
            case day = "is_day"
            case rain = "precipitation_probability"
        }
    }
    struct Daily: Decodable {
        let high: [Double?]
        let low: [Double?]
        enum CodingKeys: String, CodingKey {
            case high = "temperature_2m_max"
            case low = "temperature_2m_min"
        }
    }
    struct Hour: Identifiable {
        let time: Double
        let reading: Reading
        var id: Double { time }
    }
    let current: Reading
    let hourly: Hourly
    let daily: Daily?

    var hours: [Hour] {
        let count = min(hourly.time.count, hourly.temperature.count, hourly.code.count)
        return (0..<count).compactMap { place in
            func value<Value>(_ list: [Value?]?) -> Value? { list.flatMap { $0.indices.contains(place) ? $0[place] : nil } }
            guard let temperature = hourly.temperature[place], let code = hourly.code[place] else { return nil }
            return Hour(time: hourly.time[place], reading: Reading(temperature: temperature, code: code,
                                                                   day: value(hourly.day), rain: value(hourly.rain)))
        }
    }

    // The highest and lowest of the day, and how it feels outside.
    var summary: String {
        var parts: [String] = []
        if let high = daily?.high.first ?? nil, let low = daily?.low.first ?? nil {
            parts.append("H:" + Self.degrees(high) + "  L:" + Self.degrees(low))
        }
        if let feels = current.feels { parts.append("Feels " + Self.degrees(feels)) }
        return parts.joined(separator: "  ·  ")
    }

    // In the unit the person chose for their Mac, such as 23° or 74°.
    static func degrees(_ celsius: Double, locale: Locale = .current) -> String {
        let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        let text = Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, hidesScaleName: true, numberFormatStyle: number).locale(locale))
        // Just below zero is still zero, without a minus.
        return text.filter(\.isNumber) == "0" ? "0°" : text
    }
}

@MainActor
final class IslandForecast: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var forecast: ForecastResponse?
    @Published var message: String?
    @Published var loading = false
    @Published private(set) var denied = false
    private let manager = CLLocationManager()
    private var waitingForPermission = false
    private var requestedLocation = false
    private var fetchedAt = Date.distantPast

    // Opening the page is enough once the location was allowed.
    func refreshIfStale() {
        let age = Date().timeIntervalSince(fetchedAt)
        guard !loading, age > 900, forecast != nil || manager.authorizationStatus == .authorizedAlways else { return }
        // Weather from this morning is worse than none.
        if age > 10_800 { forecast = nil }
        request()
    }

    func request() {
        guard !loading else { return }
        loading = true
        denied = false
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
            denied = true
            message = "Allow Location access in System Settings."
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requestedLocation = false
        loading = false
        message = "Location not found."
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requestedLocation else { return }
        requestedLocation = false
        guard let location = locations.last else {
            loading = false
            message = "Location not found."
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
                .init(name: "current", value: "temperature_2m,weather_code,apparent_temperature,is_day"),
                .init(name: "hourly", value: "temperature_2m,weather_code,is_day,precipitation_probability"),
                .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
                .init(name: "forecast_hours", value: "7"), .init(name: "forecast_days", value: "1"),
                .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime")
            ]
            guard let url = request.url else { return }
            do {
                let (data, response) = try await MediaNetwork.session.data(for: URLRequest(url: url, timeoutInterval: 10))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                forecast = try JSONDecoder().decode(ForecastResponse.self, from: data)
                fetchedAt = Date()
            } catch {
                message = "No forecast right now."
            }
        }
    }
}
