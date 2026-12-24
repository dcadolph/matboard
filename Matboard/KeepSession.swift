import Foundation
import Photos

/// KeepLoss is what saving or deleting a set would delete from Matboard's kept copies.
struct KeepLoss: Equatable {
    /// Words are the title and message of a warning.
    struct Words: Equatable {
        /// Title asks the question.
        var title: String
        /// Message says what is lost.
        var message: String
    }

    /// Copies are the kept copies that go.
    var copies: Set<String>
    /// Lost are the photos Matboard cannot find in Photos, so its copy may be the only one.
    var lost: Set<String>
    /// Certain is true with full access, when a photo not found is known to be deleted. Without it
    /// the photo may only be unshared, and the words say so.
    var certain: Bool
    /// TurnedOff is true when Keep was turned off, which removes every copy in the set.
    var turnedOff: Bool

    /// Saving works out what goes when set replaces saved. Copies lists every photo with a copy,
    /// and made those copied since the editor opened, which are no loss while Photos has them.
    /// InLibrary returns which of the given photos the library has.
    static func saving(
        _ set: PhotoSet, over saved: PhotoSet?, others: [PhotoSet], copies: Set<String>, made: Set<String>,
        certain: Bool, inLibrary: (Set<String>) -> Set<String>
    ) -> KeepLoss {
        let unused = PhotoSet.keptIDs([saved].compactMap { $0 }).union(made).intersection(copies)
            .subtracting(PhotoSet.keptIDs(others + [set]))
        return KeepLoss(
            copies: unused.subtracting(made), lost: unused.subtracting(inLibrary(unused)), certain: certain,
            turnedOff: saved?.isKept == true && !set.isKept
        )
    }

    /// Deleting works out what goes when a whole set is deleted.
    static func deleting(
        _ set: PhotoSet, others: [PhotoSet], copies: Set<String>, certain: Bool,
        inLibrary: (Set<String>) -> Set<String>
    ) -> KeepLoss {
        let unused = PhotoSet.keptIDs([set]).intersection(copies).subtracting(PhotoSet.keptIDs(others))
        return KeepLoss(copies: unused, lost: unused.subtracting(inLibrary(unused)), certain: certain, turnedOff: false)
    }

    /// SaveWarning is what to ask before Save, or nil when nothing worth asking about goes.
    var saveWarning: Words? {
        if turnedOff, !copies.union(lost).isEmpty {
            let count = copies.union(lost).count
            var message = "Photos still in your library stay in the set."
            if !lost.isEmpty, !certain {
                message += lost.count == 1
                    ? " Matboard can't see 1 of them in Photos. If it was deleted there, this is the only copy."
                    : " Matboard can't see \(lost.count) of them in Photos. If they were deleted there, these are the"
                        + " only copies."
            } else if !lost.isEmpty {
                message += lost.count == 1
                    ? " 1 is no longer in Photos and will be gone for good."
                    : " \(lost.count) are no longer in Photos and will be gone for good."
            }
            return Words(title: count == 1 ? "Remove 1 kept copy?" : "Remove \(count) kept copies?", message: message)
        }
        guard !lost.isEmpty else { return nil }
        guard certain else {
            return lost.count == 1
                ? Words(
                    title: "Remove 1 kept copy?",
                    message: "Matboard can't see this photo in Photos. If it was deleted there, this is the only copy."
                )
                : Words(
                    title: "Remove \(lost.count) kept copies?",
                    message: "Matboard can't see these photos in Photos. If they were deleted there, these are the"
                        + " only copies."
                )
        }
        return lost.count == 1
            ? Words(
                title: "Remove 1 photo for good?",
                message: "It is no longer in Photos, so Matboard has the only copy."
            )
            : Words(
                title: "Remove \(lost.count) photos for good?",
                message: "They are no longer in Photos, so Matboard has the only copies."
            )
    }

    /// DeleteWarning is what to ask before deleting the set, or nil when no photo is lost.
    var deleteWarning: Words? {
        guard !lost.isEmpty else { return nil }
        guard certain else {
            return Words(
                title: "Delete this set?",
                message: lost.count == 1
                    ? "Matboard can't see 1 of its photos in Photos. If it was deleted there, this is the only copy."
                    : "Matboard can't see \(lost.count) of its photos in Photos. If they were deleted there, these are"
                        + " the only copies."
            )
        }
        return Words(
            title: "Delete this set?",
            message: lost.count == 1
                ? "1 photo is no longer in Photos and will be gone for good."
                : "\(lost.count) photos are no longer in Photos and will be gone for good."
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
    private(set) var made: Set<String> = []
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
            let outcome = await keeper.keep(ids) { done, total in
                Task { @MainActor in
                    guard self.round == mine, self.running != nil else { return }
                    self.progress = (done, total)
                }
            }
            made.formUnion(outcome.made)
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
        progress = nil
        running?.cancel()
        await running?.value
        running = nil
        return made
    }

    /// Cancel ends any copying and deletes only the copies this session made.
    func cancel() async {
        await stop()
        guard !made.isEmpty else { return }
        _ = try? keeper.store.dropProvisional(made)
        made = []
    }

    /// WaitUntilDone returns once the current run has ended.
    func waitUntilDone() async { await running?.value }
}
