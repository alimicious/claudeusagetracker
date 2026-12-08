import Foundation

enum ForecastPeriod: String, CaseIterable, Identifiable {
    case week = "Week"
    case month = "Month"
    var id: String { rawValue }
}

/// Cumulative usage through the current week or month, and where it's heading.
///
/// The daily rate is the average of the last seven full days. The fan around the forecast uses
/// the spread of the last 14 days: the likely range is one standard deviation, the possible range
/// two, both widening with the square root of the days ahead.
struct Forecast {
    struct Point: Identifiable {
        let index: Int
        let date: Date
        /// Usage so far, through the end of this day (past days and today only).
        let used: Double?
        /// Projected usage by the end of this day (today and later).
        let forecast: Double?
        let likely: ClosedRange<Double>?
        let possible: ClosedRange<Double>?
        var id: Int { index }
    }

    struct Event: Identifiable {
        let index: Int
        let model: String
        var id: String { model }
    }

    let period: ForecastPeriod
    let points: [Point]
    let todayIndex: Int
    let usedSoFar: Double
    let projected: Double
    let today: Double
    let dailyRate: Double
    let events: [Event]
    /// How much faster you've been using it since the newest model arrived, when there's
    /// data from before to compare with.
    let growth: (model: String, change: Double)?

    static func make(period: ForecastPeriod, days: [DayUsage], unit: DisplayUnit,
                     debuts: [ModelDebut], now: Date = Date()) -> Forecast {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let interval: DateInterval
        switch period {
        case .week:
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = cal.timeZone
            interval = iso.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: today, duration: 7 * 86400)
        case .month:
            interval = cal.dateInterval(of: .month, for: now) ?? DateInterval(start: today, duration: 30 * 86400)
        }
        let start = cal.startOfDay(for: interval.start)
        let count = max(1, cal.dateComponents([.day], from: start, to: cal.startOfDay(for: interval.end)).day ?? 1)
        let todayIndex = min(count - 1, max(0, cal.dateComponents([.day], from: start, to: today).day ?? 0))

        var byDay: [Date: Double] = [:]
        for day in days { byDay[cal.startOfDay(for: day.date), default: 0] += unit.value(day.totals) }
        func value(_ daysAgo: Int) -> Double { byDay[cal.date(byAdding: .day, value: -daysAgo, to: today)!] ?? 0 }

        let todayValue = value(0)
        let recent = (1...14).map(value)
        let weekAverage = recent.prefix(7).reduce(0, +) / 7
        let rate = weekAverage > 0 ? weekAverage : todayValue
        let mean = recent.reduce(0, +) / 14
        let spread = (recent.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / 14).squareRoot()

        var points: [Point] = []
        var cumulative = 0.0
        var usedSoFar = 0.0
        for i in 0..<count {
            let date = cal.date(byAdding: .day, value: i, to: start)!
            var used: Double?
            if i <= todayIndex {
                cumulative += byDay[date] ?? 0
                used = cumulative
                if i == todayIndex { usedSoFar = cumulative }
            }
            var forecast: Double?, likely: ClosedRange<Double>?, possible: ClosedRange<Double>?
            if i >= todayIndex {
                let ahead = Double(i - todayIndex)
                let f = usedSoFar + rate * ahead
                let s = spread * ahead.squareRoot()
                forecast = f
                likely = max(usedSoFar, f - s)...(f + s)
                possible = max(usedSoFar, f - 2 * s)...(f + 2 * s)
            }
            points.append(Point(index: i, date: date, used: used, forecast: forecast, likely: likely, possible: possible))
        }

        let events = debuts.compactMap { debut -> Event? in
            let day = cal.startOfDay(for: debut.date)
            guard day >= start, day < cal.startOfDay(for: interval.end) else { return nil }
            return Event(index: cal.dateComponents([.day], from: start, to: day).day ?? 0, model: debut.model)
        }

        return Forecast(period: period, points: points, todayIndex: todayIndex, usedSoFar: usedSoFar,
                        projected: points.last?.forecast ?? usedSoFar, today: todayValue, dailyRate: rate,
                        events: events, growth: growth(days: days, unit: unit, debuts: debuts, today: today))
    }

    /// Average daily use since the newest model's first day against the days before it.
    private static func growth(days: [DayUsage], unit: DisplayUnit, debuts: [ModelDebut], today: Date) -> (String, Double)? {
        let cal = Calendar.current
        guard let first = days.first(where: { $0.totals.requests > 0 })?.date,
              let debut = debuts.last(where: { cal.startOfDay(for: $0.date) > cal.startOfDay(for: first) }) else { return nil }
        let pivot = cal.startOfDay(for: debut.date)
        let before = days.filter { $0.date >= first && $0.date < pivot }.map { unit.value($0.totals) }
        let after = days.filter { $0.date >= pivot && $0.date < today }.map { unit.value($0.totals) }
        guard !before.isEmpty, !after.isEmpty else { return nil }
        let b = before.reduce(0, +) / Double(before.count)
        let a = after.reduce(0, +) / Double(after.count)
        guard b > 0 else { return nil }
        return (debut.model, a / b - 1)
    }
}
