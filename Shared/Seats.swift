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

    /// Take puts a new photo into the pool, in place of the one at old when there is one. A shuffled pool
    /// takes it there or at the end. Otherwise it goes in by date, except that a fresh photo goes right
    /// after the photo on screen, behind any newer one still waiting there.
    mutating func take(_ item: PoolItem, replacing old: Int?, shown: PoolPlan.Shown) {
        guard spec.order != .shuffle else {
            if let old { items[old] = item } else { items.append(item) }
            return
        }
        let leader = leader(of: shown.current).map { items[$0].file }
        let waiting = Set(items.indices.filter { items[$0].fresh == true && shown.last[$0] == nil }.map { items[$0].file })
        if let old { items.remove(at: old) }
        if item.fresh == true, let place = items.firstIndex(where: { $0.file == leader }) {
            let next = items[(place + 1)...].firstIndex { !waiting.contains($0.file) || precedes(item, $0) }
            items.insert(item, at: next ?? items.count)
        } else {
            let next = items.firstIndex { $0.fresh != true && precedes(item, $0) }
            items.insert(item, at: next ?? items.count)
        }
    }

    /// Leader returns the position furthest along among those on screen: the one with the longest way to
    /// the next.
    private func leader(of current: Set<Int>) -> Int? {
        let sorted = current.sorted()
        guard let first = sorted.first else { return nil }
        let gaps = zip(sorted, sorted.dropFirst() + [first + items.count]).map { ($0, $1 - $0) }
        return gaps.max { $0.1 < $1.1 }?.0
    }

    /// Precedes reports whether left comes before right by date. Undated photos count as the oldest.
    private func precedes(_ left: PoolItem, _ right: PoolItem) -> Bool {
        let (one, two) = (left.date ?? .distantPast, right.date ?? .distantPast)
        let newer = one == two ? left.assetID < right.assetID : one > two
        return spec.order == .oldestFirst ? !newer : newer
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
