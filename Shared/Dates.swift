import Foundation

/// OnThisDay finds the same calendar day in earlier years.
enum OnThisDay {
    /// YearsBack is how many earlier years On This Day searches.
    static let yearsBack = 40
    /// DaysAhead is how many days, starting today, one preparation covers.
    static let daysAhead = 7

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
