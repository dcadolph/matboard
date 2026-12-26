import Foundation
import os
import Photos

/// KeepLoss is what saving or deleting a set would delete from Matboard's kept copies.
struct KeepLoss: Equatable {
    /// Words are the title and message of a warning.
    struct Words: Equatable {
        /// Title asks the question.
        var title: String
        /// Message says what is lost.
        var message: String
        /// Button names what goes ahead.
        var button: String
    }

    /// Copies are the kept copies that go.
    var copies: Set<String>
    /// Lost are the photos Matboard cannot find in Photos, so its copy may be the only one.
    var lost: Set<String>
    /// TurnedOff is true when Keep was turned off, which removes every copy in the set.
    var turnedOff: Bool

    /// Saving works out what goes when set replaces saved. Copies lists every photo with a copy,
    /// and made those copied since the editor opened, which are no loss while Photos has them.
    /// InLibrary returns which of the given photos the library has.
    static func saving(
        _ set: PhotoSet, over saved: PhotoSet?, others: [PhotoSet], copies: Set<String>, made: Set<String>,
        inLibrary: (Set<String>) -> Set<String>
    ) -> KeepLoss {
        let unused = PhotoSet.keptIDs([saved].compactMap { $0 }).union(made).intersection(copies)
            .subtracting(PhotoSet.keptIDs(others + [set]))
        return KeepLoss(
            copies: unused.subtracting(made), lost: unused.subtracting(inLibrary(unused)),
            turnedOff: saved?.isKept == true && !set.isKept
        )
    }

    /// Deleting works out what goes when a whole set is deleted.
    static func deleting(
        _ set: PhotoSet, others: [PhotoSet], copies: Set<String>,
        inLibrary: (Set<String>) -> Set<String>
    ) -> KeepLoss {
        let unused = PhotoSet.keptIDs([set]).intersection(copies).subtracting(PhotoSet.keptIDs(others))
        return KeepLoss(copies: unused, lost: unused.subtracting(inLibrary(unused)), turnedOff: false)
    }

    /// SaveWarning is what to ask before Save, or nil when nothing worth asking about goes.
    var saveWarning: Words? {
        let count = turnedOff ? copies.union(lost).count : lost.count
        guard count > 0 else { return nil }
        var message = turnedOff ? "Photos still in your library stay in the set." : ""
        if turnedOff, !lost.isEmpty {
            message += " Matboard can't see \(lost.count) of them in Photos. \(KeptWords.onlyCopy(lost.count))"
        } else if !turnedOff {
            message = "Matboard can't see \(count == 1 ? "this photo" : "these photos") in Photos."
                + " \(KeptWords.onlyCopy(count))"
        }
        return Words(
            title: count == 1 ? "Remove 1 kept copy?" : "Remove \(count) kept copies?", message: message,
            button: turnedOff ? "Turn off" : "Remove"
        )
    }

    /// DeleteWarning is what to ask before deleting the set, or nil when no photo may be lost.
    var deleteWarning: Words? {
        guard !lost.isEmpty else { return nil }
        return Words(
            title: "Delete this set?",
            message: "Matboard can't see \(lost.count) of its photos in Photos. \(KeptWords.onlyCopy(lost.count))",
            button: "Delete set"
        )
    }
}

/// KeepSession copies photos while a set editor is open and remembers which copies it made, so
/// Cancel can take back exactly those.
@MainActor
final class KeepSession: ObservableObject {
    /// AskAbove is the size of all kept copies above which adding more asks first.
    static let askAbove = TestSwitches.on(TestSwitches.askEarly) ? 0 : 1_000_000_000

    /// Progress is how many photos are kept so far and how many there are, or nil when idle.
    @Published private(set) var progress: (done: Int, total: Int)?

    /// Failures holds the photos the last run could not copy, and why.
    @Published private(set) var failures: [String: KeepFailure] = [:]

    /// Made holds the photos copied since the editor opened.
    var made: Set<String> { copied.withLock { $0 } }
    /// Copied backs made. Each copy is added as soon as it is on disk, even while others still run.
    private let copied = OSAllocatedUnfairLock(initialState: Set<String>())
    /// Keeper makes the copies.
    private let keeper: Keeper
    /// Running is the copying in progress.
    private var running: Task<Void, Never>?
    /// Round counts starts and stops, so an older run never reports over a newer one.
    private var round = 0

    /// Init makes a session on the shared store unless another keeper is given.
    init(keeper: Keeper = Keeper(store: .shared)) {
        self.keeper = keeper
    }

    /// Start copies the photos in ids that have no copy yet, replacing any run in progress.
    func start(_ ids: [String]) {
        let previous = running
        previous?.cancel()
        round += 1
        let mine = round
        progress = nil
        failures = [:]
        running = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let outcome = await keeper.keep(ids, copied: { [copied] id in
                copied.withLock { _ = $0.insert(id) }
            }) { done, total in
                Task { @MainActor in
                    guard self.round == mine, self.running != nil else { return }
                    self.progress = (done, total)
                }
            }
            guard round == mine else { return }
            running = nil
            progress = nil
            failures = outcome.failed
        }
    }

    /// Stop ends any copying and returns every photo copied since the editor opened.
    @discardableResult
    func stop() async -> Set<String> {
        round += 1
        let mine = round
        progress = nil
        running?.cancel()
        await running?.value
        // A run started meanwhile is not this one's to forget.
        if round == mine { running = nil }
        return made
    }

    /// Save calls write at once with the photos copied so far, and only then ends the copying, so a
    /// saved set never waits for a photo. When write throws, the copying goes on as it was.
    func save(_ write: (Set<String>) throws -> Void) rethrows {
        try write(made)
        round += 1
        progress = nil
        let last = running
        last?.cancel()
        running = Task { [keeper, copied] in
            await last?.value
            // The last copy may have landed after write, so look at the saved sets again.
            try? keeper.store.confirmKept()
            _ = try? keeper.store.dropProvisional(copied.withLock { $0 })
        }
    }

    /// Cancel ends any copying and deletes only the copies this session made.
    func cancel() async {
        await stop()
        guard !made.isEmpty else { return }
        _ = try? keeper.store.dropProvisional(made)
        copied.withLock { $0 = [] }
    }

    /// WaitUntilDone returns once the current run has ended.
    func waitUntilDone() async { await running?.value }
}
