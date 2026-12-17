import Foundation

/// Selection picks which photos go into a pool. Candidates are positions 0 through count-1 of
/// a source sorted newest first, so the same code serves any PhotoKit fetch and the tests.
enum Selection {
    /// Cap is the most photos a pool holds.
    static let cap = 96

    /// Pick returns up to limit positions in display order and the history to save.
    ///
    /// Shuffle takes photos not yet shown, in random order, and starts a new pass once every
    /// eligible photo has been shown. Newest first and oldest first walk the source from the
    /// saved cursor and wrap at the end.
    static func pick<R: RandomNumberGenerator>(
        count: Int,
        limit: Int,
        order: PhotoOrder,
        history: History,
        id: (Int) -> String,
        eligible: (Int) -> Bool,
        rng: inout R
    ) -> (positions: [Int], history: History) {
        guard count > 0, limit > 0 else { return ([], history) }
        switch order {
        case .shuffle:
            return shuffled(count: count, limit: limit, history: history, id: id, eligible: eligible, rng: &rng)
        case .newestFirst:
            return walked(count: count, limit: limit, history: history, map: { $0 }, id: id, eligible: eligible)
        case .oldestFirst:
            return walked(
                count: count, limit: limit, history: history, map: { count - 1 - $0 }, id: id, eligible: eligible
            )
        }
    }

    /// Shuffled picks unseen eligible positions at random, starting a new pass when they run out.
    private static func shuffled<R: RandomNumberGenerator>(
        count: Int,
        limit: Int,
        history: History,
        id: (Int) -> String,
        eligible: (Int) -> Bool,
        rng: inout R
    ) -> (positions: [Int], history: History) {
        let order = Array(0..<count).shuffled(using: &rng)
        var shown = history.shown
        var picked: [Int] = []
        var taken = Set<Int>()
        var checked: [Int: Bool] = [:]
        func isEligible(_ position: Int) -> Bool {
            if let known = checked[position] { return known }
            let result = eligible(position)
            checked[position] = result
            return result
        }
        for position in order where picked.count < limit {
            guard !shown.contains(id(position)), isEligible(position) else { continue }
            picked.append(position)
            taken.insert(position)
        }
        if picked.count < limit, !shown.isEmpty {
            shown.removeAll()
            for position in order where picked.count < limit {
                guard !taken.contains(position), isEligible(position) else { continue }
                picked.append(position)
                taken.insert(position)
            }
        }
        for position in picked {
            shown.insert(id(position))
        }
        return (picked, History(shown: shown, cursor: history.cursor))
    }

    /// Walked takes eligible positions in source order from the cursor, wrapping once.
    private static func walked(
        count: Int,
        limit: Int,
        history: History,
        map: (Int) -> Int,
        id: (Int) -> String,
        eligible: (Int) -> Bool
    ) -> (positions: [Int], history: History) {
        let start = history.cursor >= 0 && history.cursor < count ? history.cursor : 0
        var picked: [Int] = []
        var step = 0
        var cursor = start
        while step < count, picked.count < limit {
            let position = map(cursor)
            if eligible(position) {
                picked.append(position)
            }
            cursor = (cursor + 1) % count
            step += 1
        }
        return (picked, History(shown: history.shown, cursor: cursor))
    }
}
