import Foundation

/// OnThisDay finds the same calendar day in earlier years.
enum OnThisDay {
    /// YearsBack is how many earlier years On This Day searches.
    static let yearsBack = 40
    /// DaysAhead is how many days, starting today, one preparation covers.
    static let daysAhead = 7

    /// Window returns the days one preparation covers, today first, with their keys.
    static func window(from date: Date, calendar: Calendar) -> [(key: String, date: Date)] {
        (0..<daysAhead).compactMap { ahead in
            calendar.date(byAdding: .day, value: ahead, to: date).map { (dayKey($0, calendar: calendar), $0) }
        }
    }

    /// Spread returns positions in years so that every year comes once before any comes again. Held counts
    /// the photos already there from each year.
    static func spread(_ years: [Int], held: [Int: Int]) -> [Int] {
        var turns = held
        let ranked = years.enumerated().map { position, year -> (turn: Int, position: Int) in
            turns[year, default: 0] += 1
            return (turns[year, default: 0], position)
        }
        return ranked.sorted { $0 < $1 }.map(\.position)
    }

    /// DayKey returns the month and day of date, such as "06-04".
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return String(format: "%02d-%02d", parts.month ?? 0, parts.day ?? 0)
    }

    /// Intervals returns one day-long interval for each earlier year that has date's month and
    /// day. February 29 only matches leap years.
    static func intervals(for date: Date, yearsBack: Int, calendar: Calendar) -> [DateInterval] {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return [] }
        var result: [DateInterval] = []
        for back in stride(from: 1, through: yearsBack, by: 1) {
            let wanted = DateComponents(year: year - back, month: month, day: day)
            guard let start = calendar.date(from: wanted) else { continue }
            let found = calendar.dateComponents([.month, .day], from: start)
            guard found.month == month, found.day == day else { continue }
            let dayStart = calendar.startOfDay(for: start)
            guard let end = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            result.append(DateInterval(start: dayStart, end: end))
        }
        return result
    }
}

/// CaptionText builds the words drawn over a photo.
enum CaptionText {
    /// Text returns the caption for mode, or nil when nothing should be drawn.
    static func text(mode: CaptionMode, date: Date?, place: String?, locale: Locale, timeZone: TimeZone) -> String? {
        var parts: [String] = []
        if mode.showsDate, let date {
            var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
            style.locale = locale
            style.timeZone = timeZone
            parts.append(date.formatted(style))
        }
        if mode.showsPlace, let place, !place.isEmpty {
            parts.append(place)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
