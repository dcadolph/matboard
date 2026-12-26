import Foundation

/// A seat is a widget's own place in the pool it shares with other widgets. The pool saves one for each
/// widget, named by the widget's hidden start, so photos can come and go without any widget's photo
/// changing.
extension PoolManifest {
    /// Reshuffles reports whether each later pass shows the photos in a new order.
    var reshuffles: Bool { spec.order == .shuffle }

    /// Tick returns how many times the pool's photo has changed since it was prepared. Offset counts the
    /// Next taps.
    func tick(at date: Date, offset: Int, calendar: Calendar) -> Int {
        Schedule.slot(at: date, rotation: spec.rotation, calendar: calendar) + offset - startSlot
    }

    /// Rearrange moves the seats after the pool's photos changed from old's, so each widget keeps its photo.
    /// It first writes down what has come up, since that cannot be worked out from the new photos.
    mutating func rearrange(from old: PoolManifest, offset: Int, now: Date, calendar: Calendar) {
        guard old.items.map(\.assetID) != items.map(\.assetID) else { return }
        settle(from: old, offset: offset, now: now, calendar: calendar)
        moveSeats(
            from: CurrentPhoto.items(old, on: now, calendar: calendar).map(\.assetID),
            to: CurrentPhoto.items(self, on: now, calendar: calendar).map(\.assetID),
            tick: tick(at: now, offset: offset, calendar: calendar)
        )
    }

    /// Seat gives each of starts that has no seat one on the first photo no other widget shows, or on the
    /// first photo when there are too few.
    mutating func seat(_ starts: [Int], offset: Int, now: Date, calendar: Calendar) {
        let missing = starts.filter { seats?[$0] == nil }
        let ids = CurrentPhoto.items(self, on: now, calendar: calendar).map(\.assetID)
        guard !missing.isEmpty, !ids.isEmpty else { return }
        settle(from: self, offset: offset, now: now, calendar: calendar)
        let tick = tick(at: now, offset: offset, calendar: calendar)
        var places = seats ?? [:]
        let cycle = places.min { $0.key < $1.key }.map { Schedule.split(tick + $0.value, count: ids.count).cycle } ?? 0
        var used = Set(places.values.map { ids[Schedule.index(step: tick + $0, ids: ids, reshuffle: reshuffles)] })
        for start in missing where places[start] == nil {
            let position = free(in: cycle, ids: ids, used: used) ?? 0
            let step = cycle * ids.count + position
            places[start] = step - tick
            used.insert(ids[Schedule.index(step: step, ids: ids, reshuffle: reshuffles)])
        }
        seats = places
    }

    /// Settle writes what old's widgets have shown so far into the photos still here.
    private mutating func settle(from old: PoolManifest, offset: Int, now: Date, calendar: Calendar) {
        let last = PoolPlan.lastShown(old, offset: offset, now: now, calendar: calendar).last
        let ticks = Dictionary(last.map { (old.items[$0.key].assetID, $0.value) }, uniquingKeysWith: max)
        for index in items.indices {
            if let tick = ticks[items[index].assetID] { items[index].shown = tick }
        }
        since = tick(at: now, offset: offset, calendar: calendar)
    }

    /// Settled returns the pool with what has come up so far written down.
    func settled(offset: Int, now: Date, calendar: Calendar) -> PoolManifest {
        var copy = self
        copy.settle(from: self, offset: offset, now: now, calendar: calendar)
        return copy
    }

    /// MoveSeats finds every seat's place among the new photos. A widget keeps its photo and its pass. One
    /// whose photo went takes the next photo of the pass that no other widget shows, or starts the next
    /// pass. Widgets that shared a photo because there were too few part once there are enough.
    private mutating func moveSeats(from old: [String], to new: [String], tick: Int) {
        guard var places = seats, !new.isEmpty else { return }
        defer { seats = places }
        let starts = places.keys.sorted()
        guard !old.isEmpty else {
            for (number, start) in starts.enumerated() { places[start] = number % new.count - tick }
            return
        }
        /// Spot is where a seat was: its pass, its position in it, and its photo.
        typealias Spot = (cycle: Int, position: Int, id: String)
        var used = Set<String>()
        var waiting: [(start: Int, spot: Spot)] = []
        func place(_ start: Int, cycle: Int, position: Int) {
            places[start] = cycle * new.count + position - tick
            used.insert(new[Schedule.pass(cycle, ids: new, reshuffle: reshuffles)[position]])
        }
        func position(of id: String, in cycle: Int) -> Int? {
            Schedule.pass(cycle, ids: new, reshuffle: reshuffles).firstIndex { new[$0] == id }
        }
        for start in starts {
            let step = tick + (places[start] ?? 0)
            let (cycle, at) = Schedule.split(step, count: old.count)
            let spot: Spot = (cycle, at, old[Schedule.index(step: step, ids: old, reshuffle: reshuffles)])
            let shared = old.count < starts.count && used.contains(spot.id)
            if !shared, let position = position(of: spot.id, in: cycle) {
                place(start, cycle: cycle, position: position)
            } else {
                waiting.append((start, spot))
            }
        }
        for (start, spot) in waiting {
            if let own = position(of: spot.id, in: spot.cycle) {
                place(start, cycle: spot.cycle, position: free(in: spot.cycle, ids: new, used: used) ?? own)
                continue
            }
            let later = Schedule.pass(spot.cycle, ids: old, reshuffle: reshuffles).dropFirst(spot.position + 1)
            let next = later.filter { !used.contains(old[$0]) }.compactMap { position(of: old[$0], in: spot.cycle) }.first
            if let next {
                place(start, cycle: spot.cycle, position: next)
            } else {
                place(start, cycle: spot.cycle + 1, position: free(in: spot.cycle + 1, ids: new, used: used) ?? 0)
            }
        }
    }

    /// Free returns the first position in a pass whose photo is not in used.
    private func free(in cycle: Int, ids: [String], used: Set<String>) -> Int? {
        Schedule.pass(cycle, ids: ids, reshuffle: reshuffles).firstIndex { !used.contains(ids[$0]) }
    }
}
