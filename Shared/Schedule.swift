import Foundation

/// Schedule maps wall-clock time to rotation slots, and a widget's steps to photos. Every photo is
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

    /// Split returns the pass a step is in and its position in that pass.
    static func split(_ step: Int, count: Int) -> (cycle: Int, position: Int) {
        let position = ((step % count) + count) % count
        return ((step - position) / count, position)
    }

    /// Index returns which of ids is shown at step, or zero when there are none.
    static func index(step: Int, ids: [String], reshuffle: Bool) -> Int {
        guard !ids.isEmpty else { return 0 }
        let (cycle, position) = split(step, count: ids.count)
        return pass(cycle, ids: ids, reshuffle: reshuffle)[position]
    }

    /// Pass returns the order of one pass through ids. The first pass keeps their prepared order. When
    /// reshuffle is set each later pass has its own order, so a pool the app has not refilled keeps
    /// changing. A photo's place in it comes from the photo alone, so the others stay in order when one is
    /// added or removed. A pass never starts with the photo the pass before it ended on.
    static func pass(_ cycle: Int, ids: [String], reshuffle: Bool) -> [Int] {
        let prepared = Array(ids.indices)
        guard reshuffle, cycle > 0, ids.count > 2 else { return prepared }
        func shuffled(_ number: Int) -> [Int] {
            guard number > 0 else { return prepared }
            let ranks = ids.map { rank($0, cycle: number) }
            return prepared.sorted { (ranks[$0], ids[$0]) < (ranks[$1], ids[$1]) }
        }
        var order = shuffled(cycle)
        if order.first == shuffled(cycle - 1).last {
            order.swapAt(0, 1)
        }
        return order
    }

    /// Rank returns a number that places a photo in a pass, the same every time it is asked for.
    private static func rank(_ id: String, cycle: Int) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in "\(cycle):\(id)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        var mixer = SplitMix64(state: hash)
        return mixer.next()
    }

    /// Dates returns when the photo changes from now to the horizon, now first. The next change is always
    /// there, however far off. Midnights adds the start of each day, when On This Day moves on.
    static func dates(from now: Date, rotation: Rotation, midnights: Bool = false, calendar: Calendar) -> [Date] {
        let end = now.addingTimeInterval(horizon)
        func times(_ next: (Date) -> Date?) -> [Date] {
            var times: [Date] = []
            while let time = next(times.last ?? now), times.isEmpty || time <= end { times.append(time) }
            return times
        }
        var dates = Set(times { nextBoundary(after: $0, rotation: rotation, calendar: calendar) })
        if midnights {
            dates.formUnion(times { nextBoundary(after: $0, rotation: .daily(hour: 0, minute: 0), calendar: calendar) })
        }
        return [now] + dates.sorted()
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
