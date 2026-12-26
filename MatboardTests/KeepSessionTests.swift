import UIKit
import XCTest

@testable import Matboard

/// KeepSessionTests check that copying starts early, deleting never does, and the owner is asked
/// before a photo is lost.
final class KeepSessionTests: XCTestCase {
    /// Set returns a set of ids, Kept or Live.
    private func set(_ ids: [String], keep: Bool) -> PhotoSet {
        PhotoSet(id: UUID(), name: "Set", items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
    }

    /// MakeStore returns a store in a fresh temporary directory.
    private func makeStore() -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Store(root: root)
    }

    /// Files returns every kept file and its contents.
    private func files(_ store: Store) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: store.keptDirectory.path) {
            found[name] = try Data(contentsOf: store.keptDirectory.appendingPathComponent(name))
        }
        return found
    }

    /// Original returns a small photo.
    private func original() throws -> Keeper.Original {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).image { context in
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        }
        return Keeper.Original(image: try XCTUnwrap(image.cgImage), date: nil, latitude: nil, longitude: nil)
    }

    /// One is the warning that one copy may be the only one.
    private let one = "If it was deleted there, and not just hidden, this is the only copy."
    /// Many is the warning that several copies may be the only ones.
    private let many = "If they were deleted there, and not just hidden, these are the only copies."

    /// TestSavingLoss checks what Save would delete and the question it asks. The library has
    /// every photo but the ones named gone.
    func testSavingLoss() {
        let tests: [(
            before: PhotoSet?, after: PhotoSet, others: [PhotoSet], made: Set<String>, wantCopies: Set<String>,
            wantLost: Set<String>, wantTitle: String?, wantMessage: String?
        )] = [
            ( // Test 0: Keep turned off, all still in Photos.
                set(["a", "b"], keep: true), set(["a", "b"], keep: false), [], [], ["a", "b"], [],
                "Remove 2 kept copies?", "Photos still in your library stay in the set."
            ),
            ( // Test 1: Keep turned off with photos gone from Photos.
                set(["a", "gone1", "gone2"], keep: true), set(["a", "gone1", "gone2"], keep: false), [], [],
                ["a", "gone1", "gone2"], ["gone1", "gone2"], "Remove 3 kept copies?",
                "Photos still in your library stay in the set. Matboard can't see 2 of them in Photos. " + many
            ),
            ( // Test 2: An only copy removed with Keep still on.
                set(["a", "gone1"], keep: true), set(["a"], keep: true), [], [], ["gone1"], ["gone1"],
                "Remove 1 kept copy?", "Matboard can't see this photo in Photos. " + one
            ),
            ( // Test 3: A photo still in Photos removed with Keep on needs no question.
                set(["a", "b"], keep: true), set(["a"], keep: true), [], [], ["b"], [], nil, nil
            ),
            ( // Test 4: Another Kept set still needs every copy.
                set(["a", "gone1"], keep: true), set(["a"], keep: false), [set(["a", "gone1"], keep: true)], [], [], [],
                nil, nil
            ),
            ( // Test 5: Keep turned on and off again in the editor.
                set(["a"], keep: false), set(["a"], keep: false), [], ["a"], [], [], nil, nil
            ),
            ( // Test 6: A new Kept set.
                nil, set(["a"], keep: true), [], ["a"], [], [], nil, nil
            ),
        ]
        for (testNum, test) in tests.enumerated() {
            let loss = KeepLoss.saving(
                test.after, over: test.before, others: test.others, copies: ["a", "b", "gone1", "gone2"],
                made: test.made, inLibrary: { $0.filter { !$0.hasPrefix("gone") } }
            )
            XCTAssertEqual(loss.copies, test.wantCopies, "test \(testNum)")
            XCTAssertEqual(loss.lost, test.wantLost, "test \(testNum)")
            XCTAssertEqual(loss.saveWarning?.title, test.wantTitle, "test \(testNum)")
            XCTAssertEqual(loss.saveWarning?.message, test.wantMessage, "test \(testNum)")
        }
    }

    /// TestDeletingLoss checks deleting a set asks only when a photo would be lost.
    func testDeletingLoss() {
        let tests: [(set: PhotoSet, others: [PhotoSet], wantMessage: String?)] = [
            (set(["a"], keep: true), [], nil), // Test 0: Still in Photos.
            (set(["a", "gone1"], keep: true), [], "Matboard can't see 1 of its photos in Photos. " + one), // Test 1.
            (set(["gone1"], keep: true), [set(["gone1"], keep: true)], nil), // Test 2: Another set keeps it.
            (set(["gone1"], keep: false), [], nil), // Test 3: A Live set has no copies.
        ]
        for (testNum, test) in tests.enumerated() {
            let loss = KeepLoss.deleting(
                test.set, others: test.others, copies: ["a", "gone1"],
                inLibrary: { $0.filter { !$0.hasPrefix("gone") } }
            )
            XCTAssertEqual(loss.deleteWarning?.message, test.wantMessage, "test \(testNum)")
        }
    }

    /// TestUncertainWords checks that no question says a photo is gone, since it may only be hidden or
    /// not shared, for one photo and for more.
    func testUncertainWords() {
        let tests: [(lost: Set<String>, turnedOff: Bool, wantSave: KeepLoss.Words, wantDelete: String)] = [
            ( // Test 0: One photo, Keep turned off.
                ["a"], true,
                .init(
                    title: "Remove 1 kept copy?",
                    message: "Photos still in your library stay in the set. Matboard can't see 1 of them in Photos. "
                        + one,
                    button: "Turn off"
                ),
                "Matboard can't see 1 of its photos in Photos. " + one
            ),
            ( // Test 1: Two photos, Keep turned off.
                ["a", "b"], true,
                .init(
                    title: "Remove 2 kept copies?",
                    message: "Photos still in your library stay in the set. Matboard can't see 2 of them in Photos. "
                        + many,
                    button: "Turn off"
                ),
                "Matboard can't see 2 of its photos in Photos. " + many
            ),
            ( // Test 2: One photo removed.
                ["a"], false,
                .init(
                    title: "Remove 1 kept copy?",
                    message: "Matboard can't see this photo in Photos. " + one,
                    button: "Remove"
                ),
                "Matboard can't see 1 of its photos in Photos. " + one
            ),
            ( // Test 3: Two photos removed.
                ["a", "b"], false,
                .init(
                    title: "Remove 2 kept copies?",
                    message: "Matboard can't see these photos in Photos. " + many,
                    button: "Remove"
                ),
                "Matboard can't see 2 of its photos in Photos. " + many
            ),
        ]
        for (testNum, test) in tests.enumerated() {
            let loss = KeepLoss(copies: test.lost, lost: test.lost, turnedOff: test.turnedOff)
            XCTAssertEqual(loss.saveWarning, test.wantSave, "test \(testNum)")
            XCTAssertEqual(loss.deleteWarning?.message, test.wantDelete, "test \(testNum)")
            XCTAssertEqual(loss.deleteWarning?.button, "Delete set", "test \(testNum)")
        }
    }

    /// TestCancelMidCopy checks Cancel at 12 of 40 leaves only what was there before, byte for
    /// byte.
    @MainActor
    func testCancelMidCopy() async throws {
        let store = makeStore()
        let original = try original()
        try store.saveSets([set(["saved"], keep: true)])
        await Keeper(store: store) { _ in original }.keepMissing()
        let before = try files(store)
        let reached = expectation(description: "12 copied")
        let session = KeepSession(keeper: Keeper(store: store) { id in
            if id == "photo12" {
                reached.fulfill()
                try? await Task.sleep(for: .seconds(60))
            }
            return original
        })
        session.start(["saved"] + (0..<40).map { "photo\($0)" })
        await fulfillment(of: [reached], timeout: 20)
        XCTAssertEqual(try store.kept().count, 13)
        await session.cancel()
        XCTAssertEqual(try files(store), before)
        XCTAssertNil(session.progress)
    }

    /// Gate holds back one photo's load until it is opened, whatever happens to the task that waits.
    private actor Gate {
        /// Opened is true once the load may end.
        private var opened = false
        /// Waiting are the loads held back.
        private var waiting: [CheckedContinuation<Void, Never>] = []

        /// Pass returns once the gate is open.
        func pass() async {
            if opened { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        /// Open lets every load go on.
        func open() {
            opened = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// Relaunch opens the store as the next launch does, before any copying.
    @MainActor
    private func relaunch(_ store: Store) -> AppModel {
        Keeper(store: store).cleanUp()
        let model = AppModel(store: store)
        model.load()
        return model
    }

    /// TestSaveMidCopy checks that Save writes a new set, or changes to a saved one, without waiting
    /// for the photo being copied, that only whole copies count, and that the next launch copies the
    /// rest.
    @MainActor
    func testSaveMidCopy() async throws {
        let original = try original()
        for existing in [false, true] {
            let store = makeStore()
            var chosen = set(["a", "b", "c"], keep: true)
            if existing {
                var old = chosen
                old.name = "Old"
                old.items = [SetItem(assetID: "old", focus: nil)]
                old.keep = false
                try store.saveSets([old])
                chosen.name = "New"
            }
            let gate = Gate()
            let reached = expectation(description: "copying b, existing \(existing)")
            let session = KeepSession(keeper: Keeper(store: store) { id in
                if id == "b" {
                    reached.fulfill()
                    await gate.pass()
                }
                return original
            })
            let model = AppModel(store: store)
            model.load()
            session.start(["a", "b", "c"])
            await fulfillment(of: [reached], timeout: 20)
            try session.save { try model.saveSet(chosen, made: $0) }

            // What is on disk now is all there is if the app ends here.
            XCTAssertEqual(try store.sets(), [chosen], "existing \(existing)")
            XCTAssertEqual(model.sets, [chosen], "existing \(existing)")
            XCTAssertEqual(relaunch(store).sets, [chosen], "existing \(existing)")
            XCTAssertEqual(try store.kept().mapValues(\.provisional), ["a": false], "existing \(existing)")

            await Keeper(store: store) { _ in original }.keepMissing()
            XCTAssertEqual(
                try store.kept().mapValues(\.provisional), ["a": false, "b": false, "c": false], "existing \(existing)"
            )
            await gate.open()
            await session.waitUntilDone()
        }
    }

    /// TestSaveDropsUnused checks that a copy finished around Save goes again when the saved set does
    /// not use it, and that no photo after it is copied.
    @MainActor
    func testSaveDropsUnused() async throws {
        let store = makeStore()
        try store.saveSets([])
        let original = try original()
        let gate = Gate()
        let reached = expectation(description: "copying b")
        let session = KeepSession(keeper: Keeper(store: store) { id in
            if id == "b" {
                reached.fulfill()
                await gate.pass()
            }
            return original
        })
        session.start(["a", "b", "c"])
        await fulfillment(of: [reached], timeout: 20)
        let live = set(["a", "b", "c"], keep: false)
        try session.save { _ in try store.saveSets([live]) }
        XCTAssertEqual(try store.sets(), [live])
        await gate.open()
        await session.waitUntilDone()
        XCTAssertEqual(try store.kept(), [:])
        XCTAssertNil(session.progress)
    }

    /// TestFailedSaveKeepsCopying checks that a Save that cannot be written says so at once and leaves
    /// the copying as it was, for the editor that stays open.
    @MainActor
    func testFailedSaveKeepsCopying() async throws {
        let store = makeStore()
        try store.saveSets([])
        let original = try original()
        let gate = Gate()
        let reached = expectation(description: "copying b")
        let session = KeepSession(keeper: Keeper(store: store) { id in
            if id == "b" {
                reached.fulfill()
                await gate.pass()
            }
            return original
        })
        session.start(["a", "b", "c"])
        await fulfillment(of: [reached], timeout: 20)
        XCTAssertThrowsError(try session.save { _ in throw StoreError.full })
        XCTAssertEqual(try store.sets(), [])
        await gate.open()
        await session.waitUntilDone()
        XCTAssertEqual(session.made, ["a", "b", "c"])
        XCTAssertEqual(try Set(store.kept().keys), ["a", "b", "c"])
    }

    /// TestRestart checks adding photos during a run replaces it and remembers every copy made.
    @MainActor
    func testRestart() async throws {
        let store = makeStore()
        try store.saveSets([])
        let original = try original()
        let session = KeepSession(keeper: Keeper(store: store) { _ in original })
        session.start(["a", "b"])
        session.start(["a", "b", "c"])
        await session.waitUntilDone()
        XCTAssertEqual(session.made, ["a", "b", "c"])
        await session.cancel()
        XCTAssertEqual(try store.kept(), [:])
    }

    /// TestUnlisted checks photos the picker cannot show stay in the set, focus point and all.
    func testUnlisted() {
        let items = [
            SetItem(assetID: "gone", focus: FocusPoint(x: 0.2, y: 0.3)), SetItem(assetID: "a", focus: nil),
            SetItem(assetID: "b", focus: nil),
        ]
        let result = SetMerge.apply(items, chosen: ["b", "c"], unlisted: ["gone"])
        XCTAssertEqual(result.items, [items[0], items[2], SetItem(assetID: "c", focus: nil)])
        XCTAssertEqual(result.removed, [items[1]])
    }
}
