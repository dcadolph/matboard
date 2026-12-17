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

    /// Index returns the pool position shown in slot. The first pass shows the pool in its
    /// prepared order. When reshuffle is set, each later pass shows it in a new order, so a pool
    /// the app has not refilled keeps changing instead of repeating the same sequence.
    static func index(slot: Int, offset: Int, startSlot: Int, count: Int, reshuffle: Bool = false) -> Int {
        guard count > 0 else { return 0 }
        let step = slot + offset - startSlot
        let position = ((step % count) + count) % count
        let cycle = step >= 0 ? step / count : (step + 1) / count - 1
        guard reshuffle, cycle > 0, count > 2 else { return position }
        return passOrder(cycle: cycle, count: count)[position]
    }

    /// PassOrder returns the order of a later pass. The same cycle always yields the same order,
    /// and a pass never starts with the photo the pass before it ended on.
    static func passOrder(cycle: Int, count: Int) -> [Int] {
        func shuffled(_ number: Int) -> [Int] {
            guard number > 0 else { return Array(0..<count) }
            var rng = SplitMix64(state: UInt64(number) &* 0x9E37_79B9_7F4A_7C15)
            return Array(0..<count).shuffled(using: &rng)
        }
        var order = shuffled(cycle)
        if order.first == shuffled(cycle - 1).last {
            order.swapAt(0, 1)
        }
        return order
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
        reshuffle: Bool = false,
        calendar: Calendar
    ) -> [ScheduledPhoto] {
        func entry(at date: Date) -> ScheduledPhoto {
            let current = slot(at: date, rotation: rotation, calendar: calendar)
            let position = index(
                slot: current, offset: offset, startSlot: startSlot, count: count(date), reshuffle: reshuffle
            )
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

/// SplitMix64 is a small seeded generator, so a pass order is the same every time it is built.
struct SplitMix64: RandomNumberGenerator {
    /// State is the generator's running state.
    var state: UInt64

    /// Next returns the next pseudo-random value.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
