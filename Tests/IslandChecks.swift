import AppKit

// The pages of the open Island. No bell rings and nothing is requested here.
@MainActor
func checkIsland() throws {
    checkTimer()
    try checkForecast()
    checkCalendar()
    print("Island timer, wheels, forecast, degrees and calendar checks passed.")
}

@MainActor
private func checkTimer() {
    let timer = IslandTimer()
    timer.hours = 0; timer.minutes = 0; timer.seconds = 0
    timer.start()
    precondition(!timer.active)
    timer.start(minutes: 90)
    precondition(timer.hours == 1 && timer.minutes == 30 && timer.length == 5400 && timer.paused == nil)
    // The first thing to see is the full time.
    precondition(IslandTimer.text(timer.remaining(at: Date())) == "1:30:00")
    let end = timer.end!
    timer.add(60)
    precondition(timer.end == end.addingTimeInterval(60) && timer.length == 5460)
    timer.pause()
    let left = timer.paused!
    precondition(timer.active && timer.end == nil && abs(left - 5460) < 1)
    // A paused timer stands still.
    precondition(timer.remaining(at: Date().addingTimeInterval(500)) == left)
    timer.pause()
    timer.add(60)
    precondition(timer.paused == left + 60 && timer.end == nil)
    timer.resume()
    precondition(timer.paused == nil && abs(timer.end!.timeIntervalSinceNow - left - 60) < 1)
    precondition(timer.remaining(at: timer.end!.addingTimeInterval(5)) == 0)
    // A day is the most, also with added minutes.
    timer.hours = 23; timer.minutes = 59; timer.seconds = 30
    timer.start()
    let last = timer.end!
    timer.add(60)
    timer.add(60)
    precondition(timer.length == IslandTimer.longest && timer.end == last.addingTimeInterval(30))
    timer.cancel()
    timer.add(60)
    timer.resume()
    precondition(!timer.active && timer.duration == 86_370)

    // The closed Island keeps room for the longest text on the way down.
    precondition(timer.compactWidth == 0)
    for minutes in [1, 25, 90, 700] {
        timer.start(minutes: minutes)
        let text = IslandTimer.text(timer.length) as NSString
        precondition(timer.compactWidth >= text.size(withAttributes: [.font: IslandTimer.font]).width)
    }
    timer.cancel()
    timer.finished = true
    precondition(timer.compactWidth > 0)

    let texts: [(Double, String)] = [(86_400, "24:00:00"), (3600, "1:00:00"), (3599, "59:59"), (300, "5:00"), (299.995, "5:00"), (299.5, "5:00"),
                                     (299, "4:59"), (0.3, "0:01"), (0, "0:00"), (-4, "0:00")]
    for (left, text) in texts { precondition(IslandTimer.text(left) == text, text) }
    precondition(IslandTimer.name(300) == "5 min" && IslandTimer.name(6300) == "1 hr 45 min" && IslandTimer.name(3605) == "1 hr 5 sec")

    // The numbers go round at both ends.
    precondition(IslandTimer.turned(59, by: 1, count: 60) == 0 && IslandTimer.turned(0, by: -1, count: 60) == 59)
    precondition(IslandTimer.turned(55, by: 5, count: 60) == 0 && IslandTimer.turned(0, by: -5, count: 60) == 55)
    precondition(IslandTimer.turned(23, by: 1, count: 24) == 0 && IslandTimer.turned(3, by: -130, count: 60) == 53)
    // A notch of a wheel is a step. Fingers move further, and a change of direction starts over.
    var counter = ScrollSteps.Counter()
    precondition(counter.add(0.1, precise: false) == 1 && counter.add(-3, precise: false) == -1 && counter.add(0, precise: false) == 0)
    precondition(counter.add(5, precise: true) == 0 && counter.add(5, precise: true) == 0 && counter.add(2, precise: true) == 1)
    precondition(counter.add(9, precise: true) == 0 && counter.add(-2, precise: true) == 0 && counter.add(-9, precise: true) == -1)
    precondition(counter.add(33, precise: true) == 3)
}

private func checkForecast() throws {
    func decode(_ json: String) throws -> ForecastResponse { try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8)) }
    let full = try decode("""
        {"current":{"temperature_2m":4.2,"weather_code":0,"apparent_temperature":1.4,"is_day":0},
         "hourly":{"time":[100,200,300],"temperature_2m":[4,3.6,-2],"weather_code":[61,2,71],"is_day":[1,0,0],"precipitation_probability":[70,4,10]},
         "daily":{"time":[0],"temperature_2m_max":[6.1],"temperature_2m_min":[-3.4]}}
        """)
    precondition(full.current.icon == "moon.stars.fill" && full.current.name == "Clear" && full.summary.contains("H:") && full.summary.contains("Feels"))
    precondition(full.hours.map(\.time) == [100, 200, 300] && full.hours.map(\.reading.rainText) == ["70%", nil, "10%"])
    precondition(full.hours[1].reading.icon == "cloud.moon.fill")
    // A forecast without the newer fields still shows, as daytime.
    let old = try decode(#"{"current":{"temperature_2m":4.2,"weather_code":0},"hourly":{"time":[100],"temperature_2m":[4],"weather_code":[2]}}"#)
    precondition(old.current.icon == "sun.max.fill" && old.summary.isEmpty && old.hours.count == 1 && old.hours[0].reading.rainText == nil)
    // Gaps in the answer cost only their hour.
    let gaps = try decode("""
        {"current":{"temperature_2m":4.2,"weather_code":3,"apparent_temperature":null,"is_day":null},
         "hourly":{"time":[100,200,300],"temperature_2m":[4,null,5],"weather_code":[61,2,1],"is_day":[null,0,0],"precipitation_probability":null},
         "daily":{"temperature_2m_max":[null],"temperature_2m_min":[]}}
        """)
    precondition(gaps.hours.map(\.time) == [100, 300] && gaps.summary.isEmpty && gaps.hours[1].reading.icon == "cloud.moon.fill")
    // Every kind of weather has a picture that exists.
    for code in 0...99 {
        for day in 0...1 {
            let reading = ForecastResponse.Reading(temperature: 0, code: code, day: day)
            precondition(NSImage(systemSymbolName: reading.icon, accessibilityDescription: nil) != nil && !reading.name.isEmpty, reading.icon)
            precondition(day == 1 || !reading.icon.contains("sun"), reading.icon)
        }
    }

    func degrees(_ celsius: Double) -> [String] {
        ["en_US", "en_GB", "de_DE"].map { ForecastResponse.degrees(celsius, locale: Locale(identifier: $0)) }
    }
    precondition(degrees(23.4) == ["74°", "23°", "23°"])
    precondition(degrees(-0.3) == ["31°", "0°", "0°"])
    precondition(degrees(-17.9)[0] == "0°" && degrees(-5)[0] == "23°" && degrees(-5)[1].hasSuffix("5°") && degrees(-5)[1].count == 3)
}

private func checkCalendar() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    // Wednesday, December 23, 2026, 9:17 PM.
    func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    let now = date(23, 21, 17)
    func event(_ start: Date, _ end: Date, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: "\(start)", title: "", start: start, end: end, allDay: allDay)
    }
    func when(_ event: CalendarEvent, _ locale: String = "en_US") -> String {
        // The system puts thin and narrow spaces into times.
        String(event.when(now, calendar: calendar, locale: Locale(identifier: locale)).map { $0.isWhitespace ? " " : $0 })
    }
    let soon = event(date(23, 21, 54), date(23, 22, 54)), late = event(date(23, 23, 48), date(24, 0, 48))
    precondition(when(soon) == "9:54 – 10:54 PM" && when(soon, "en_GB") == "21:54 – 22:54")
    // Across midnight both times stand without a date.
    precondition(when(late) == "11:48 PM – 12:48 AM" && when(event(date(23, 23, 48), date(24, 10, 48)), "de_DE") == "23:48 – 10:48" && when(event(date(23, 22), date(24, 0))) == "10:00 PM – 12:00 AM")
    precondition(when(event(date(24, 2, 18), date(24, 2, 48))) == "Tomorrow, 2:18 – 2:48 AM")
    precondition(when(event(date(24, 18), date(25, 1))) == "Tomorrow, 6:00 PM – 1:00 AM")
    precondition(when(event(date(24, 18), date(26, 14))) == "Tomorrow, 6:00 PM – Sat, 2:00 PM")
    precondition(when(event(date(23, 22), date(24, 17))) == "10:00 PM – tomorrow, 5:00 PM" && when(event(date(23, 22), date(31, 17))) == "10:00 PM – Dec 31")
    // What already runs only says when it ends.
    precondition(when(event(date(23, 20), date(23, 22))) == "Until 10:00 PM" && when(event(date(23, 20), date(24, 2))) == "Until 2:00 AM"
                 && when(event(date(23, 20), date(23, 22)), "en_GB") == "Until 22:00")
    precondition(when(event(date(21, 9), date(24, 17))) == "Until tomorrow, 5:00 PM" && when(event(date(21, 9), date(26, 17))) == "Until Sat, 5:00 PM")
    precondition(when(event(date(21, 9), date(31, 17)), "en_GB") == "Until 31 Dec")
    // Days that end one second early or exactly at midnight are the same days.
    for close in [date(24, 0), date(24, 0).addingTimeInterval(-1)] { precondition(when(event(date(23, 0), close, allDay: true)) == "All day") }
    precondition(when(event(date(22, 0), date(25, 0), allDay: true)) == "All day until tomorrow")
    precondition(when(event(date(22, 0), date(27, 0), allDay: true)) == "All day until Sat")
    precondition(when(event(date(24, 0), date(25, 0), allDay: true)) == "Tomorrow, all day" && when(event(date(24, 0), date(27, 0), allDay: true)) == "Tomorrow – Sat")

    precondition(soon.countdown(now) == "in 37 min" && soon.countdown(date(23, 21, 53)) == "in 1 min" && soon.countdown(date(23, 21, 54)) == "Now")
    precondition(late.countdown(now) == "in 3 hr" && soon.countdown(date(23, 22, 54)) == nil && event(date(24, 9), date(24, 10)).countdown(now) == nil)
    precondition(event(date(24, 0), date(25, 0), allDay: true).countdown(now) == nil)

    // Meetings come before a birthday on the same day, and today before tomorrow.
    let birthday = event(date(23, 0), date(24, 0), allDay: true), holiday = event(date(24, 0), date(25, 0), allDay: true)
    let running = event(date(21, 9), date(26, 17)), over = event(date(23, 20), date(23, 21)), breakfast = event(date(24, 8), date(24, 9))
    let next = CalendarEvent.next([holiday, breakfast, birthday, over, late, soon, running], now: now, count: 5, calendar: calendar)
    precondition(next.map(\.id) == [running, soon, late, birthday, breakfast].map(\.id))
}
