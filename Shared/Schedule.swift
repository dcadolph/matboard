import Foundation

/// ScheduledPhoto is one timeline entry: the time a photo appears and its index in the pool.
struct ScheduledPhoto: Equatable, Sendable {
    /// Date is when the photo appears.
    var date: Date
    /// Index is the photo's position in the pool's display order.
    var index: Int
}

/// Schedule maps wall-clock time to pool positions. A photo's slot depends only on the clock,
/// the rotation, and the Next offset, so the widget needs no running state and every photo is
/// shown once before any repeats.
enum Schedule {
    /// Horizon is how far ahead one timeline reaches.
    static let horizon: TimeInterval = 24 * 60 * 60

    /// Slot returns the rotation slot that contains date.
    static func slot(at date: Date, rotation: Rotation, calendar: Calendar) -> Int {
        switch rotation {
        case .interval(let minutes):
            let seconds = Double(max(minutes, 1) * 60)
            return Int((date.timeIntervalSince1970 / seconds).rounded(.down))
        case .daily(let hour, let minute):
            let reference = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
            let day = calendar.dateComponents(
                [.day], from: reference, to: calendar.startOfDay(for: date)
            ).day ?? 0
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            return now < hour * 60 + minute ? day - 1 : day
        case .manual:
            return 0
        }
    }

    /// NextBoundary returns the first time after date that starts a new slot, or nil for manual.
    static func nextBoundary(after date: Date, rotation: Rotation, calendar: Calendar) -> Date? {
        switch rotation {
        case .interval(let minutes):
            let seconds = Double(max(minutes, 1) * 60)
            let current = slot(at: date, rotation: rotation, calendar: calendar)
            return Date(timeIntervalSince1970: Double(current + 1) * seconds)
        case .daily(let hour, let minute):
            return calendar.nextDate(
                after: date,
                matching: DateComponents(hour: hour, minute: minute, second: 0),
                matchingPolicy: .nextTime
            )
        case .manual:
            return nil
        }
    }

    /// Index returns the pool position shown in slot, wrapping around a pool of count photos.
    static func index(slot: Int, offset: Int, startSlot: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let position = (slot + offset - startSlot) % count
        return position < 0 ? position + count : position
    }

    /// Progress returns how many photos of the pool have come up since it was prepared.
    static func progress(now: Date, rotation: Rotation, offset: Int, startSlot: Int, calendar: Calendar) -> Int {
        slot(at: now, rotation: rotation, calendar: calendar) + offset - startSlot
    }

    /// Timeline returns the entries from now to the horizon. Manual rotation yields one entry.
    static func timeline(
        now: Date,
        rotation: Rotation,
        count: (Date) -> Int,
        offset: Int,
        startSlot: Int,
        calendar: Calendar
    ) -> [ScheduledPhoto] {
        func entry(at date: Date) -> ScheduledPhoto {
            let current = slot(at: date, rotation: rotation, calendar: calendar)
            let position = index(slot: current, offset: offset, startSlot: startSlot, count: count(date))
            return ScheduledPhoto(date: date, index: position)
        }
        var entries = [entry(at: now)]
        let end = now.addingTimeInterval(horizon)
        var cursor = now
        while let next = nextBoundary(after: cursor, rotation: rotation, calendar: calendar), next <= end {
            entries.append(entry(at: next))
            cursor = next
        }
        return entries
    }
}
