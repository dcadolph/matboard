import Foundation

/// Selection picks which photos go into a pool. Candidates are positions 0 through count-1 of
/// a source sorted newest first, so the same code serves any PhotoKit fetch and the tests.
enum Selection {
    /// Pick is what was picked and what a new pass costs.
    struct Pick: Equatable {
        /// Positions are the photos picked, in the order to take them.
        var positions: [Int]
        /// Renewed is where in Positions the photos of a new pass begin.
        var renewed: Int
        /// Forget holds the used photos to forget once a photo of the new pass is taken.
        var forget: Set<String>
    }

    /// Pick returns up to limit eligible positions that are not in shown: in random order for shuffle,
    /// and in date order otherwise. When too few are left a new pass starts, and the rest come from the
    /// used photos in the same order.
    static func pick<R: RandomNumberGenerator>(
        count: Int, limit: Int, order: PhotoOrder, shown: Set<String>, id: (Int) -> String, eligible: (Int) -> Bool,
        rng: inout R
    ) -> Pick {
        var pick = Pick(positions: [], renewed: 0, forget: [])
        guard count > 0, limit > 0 else { return pick }
        let shuffled = order == .shuffle ? Array(0..<count).shuffled(using: &rng) : []
        var used: [Int] = []
        for step in 0..<count where pick.positions.count < limit {
            let position: Int
            switch order {
            case .shuffle: position = shuffled[step]
            case .newestFirst: position = step
            case .oldestFirst: position = count - 1 - step
            }
            if shown.contains(id(position)) {
                used.append(position)
            } else if eligible(position) {
                pick.positions.append(position)
            }
        }
        pick.renewed = pick.positions.count
        guard pick.positions.count < limit else { return pick }
        for position in used where eligible(position) {
            pick.forget.insert(id(position))
            if pick.positions.count < limit { pick.positions.append(position) }
        }
        return pick
    }
}
