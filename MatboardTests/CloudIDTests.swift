import os
import Photos
import XCTest

@testable import Matboard

/// CloudIDTests check that Matboard records the identifier each photo has on every device, and that
/// recording never costs a saved set anything.
@MainActor
final class CloudIDTests: XCTestCase {
    /// Lookup stands in for Photos. It notes what it was asked for and can hold its answer back.
    private final class Lookup: Sendable {
        /// Calls holds the photos of each call, sorted.
        let calls = OSAllocatedUnfairLock(initialState: [[String]]())
        /// Answers are the identifiers to return.
        private let answers: [String: String]
        /// Gate holds the answer back until it is opened, or for five seconds.
        private let gate: DispatchSemaphore?

        /// Init makes a lookup with answers.
        init(_ answers: [String: String], gate: DispatchSemaphore? = nil) {
            self.answers = answers
            self.gate = gate
        }

        /// Find returns the answers for ids.
        @Sendable func find(_ ids: [String]) -> [String: String] {
            calls.withLock { $0.append(ids.sorted()) }
            _ = gate?.wait(timeout: .now() + 5)
            return answers.filter { ids.contains($0.key) }
        }
    }

    override func setUp() async throws {
        PhotoAccess.testStatus = .authorized
    }

    override func tearDown() async throws {
        PhotoAccess.testStatus = nil
    }

    /// MakeStore returns a store in a fresh temporary directory that holds sets.
    private func makeStore(_ sets: [PhotoSet]) throws -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        try store.saveSets(sets)
        return store
    }

    /// Set returns a set of photos, each with its cloud identifier or nil.
    private func set(_ name: String, _ photos: KeyValuePairs<String, String?>) -> PhotoSet {
        PhotoSet(id: UUID(), name: name, items: photos.map { SetItem(assetID: $0.key, focus: nil, cloudID: $0.value) })
    }

    /// CloudIDs lists the identifiers saved for each set.
    private func cloudIDs(_ store: Store) throws -> [[String?]] { try store.sets().map { $0.items.map(\.cloudID) } }

    /// TestOldFile checks a list saved before identifiers existed opens, and that a photo without one
    /// adds nothing to the file.
    func testOldFile() throws {
        let store = try makeStore([])
        let old = #"[{"id":"5B2E1F4C-0000-4000-8000-000000000001","items":[{"assetID":"a"}],"name":"Old"}]"#
        let file = store.root.appendingPathComponent("config/sets.json")
        try Data(old.utf8).write(to: file)
        let sets = try store.sets()
        XCTAssertEqual(sets.first?.items, [SetItem(assetID: "a", focus: nil, cloudID: nil)])
        try store.saveSets(sets)
        XCTAssertEqual(String(decoding: try Data(contentsOf: file), as: UTF8.self), old)
    }

    /// TestRecord checks a launch asks for every photo without an identifier in one call, saves the
    /// answers in every set, and does not ask again until the next launch.
    func testRecord() async throws {
        let store = try makeStore([set("One", ["a": nil, "b": nil]), set("Two", ["b": nil, "c": "C"])])
        let first = Lookup(["a": "A", "c": "wrong"])
        let model = AppModel(store: store, cloudIDs: first.find)
        model.load()
        await model.refreshAndWait()
        await model.identifying?.value
        XCTAssertEqual(try cloudIDs(store), [["A", nil], [nil, "C"]])
        XCTAssertEqual(model.sets, try store.sets())
        await model.refreshAndWait()
        await model.identifying?.value
        XCTAssertEqual(first.calls.withLock { $0 }, [["a", "b"]])

        let second = Lookup(["b": "B"])
        let next = AppModel(store: store, cloudIDs: second.find)
        next.load()
        await next.refreshAndWait()
        await next.identifying?.value
        XCTAssertEqual(second.calls.withLock { $0 }, [["b"]])
        XCTAssertEqual(try cloudIDs(store), [["A", "B"], ["B", "C"]])
    }

    /// TestEmptyAnswer checks an empty identifier is not saved.
    func testEmptyAnswer() async throws {
        let store = try makeStore([])
        let model = AppModel(store: store, cloudIDs: Lookup(["a": ""]).find)
        try model.saveSet(set("New", ["a": nil]))
        await model.identifying?.value
        XCTAssertEqual(try cloudIDs(store), [[nil]])
    }

    /// TestSaveDoesNotWait checks Save writes the set before Photos answers, and that the answer changes
    /// nothing saved in the meantime.
    func testSaveDoesNotWait() async throws {
        let store = try makeStore([])
        let gate = DispatchSemaphore(value: 0)
        let model = AppModel(store: store, cloudIDs: Lookup(["a": "A", "b": "B", "c": "C"], gate: gate).find)
        var one = set("One", ["a": nil, "b": nil])
        let two = set("Two", ["c": nil])
        try model.saveSet(one)
        let asked = model.identifying
        XCTAssertEqual(try store.sets(), [one])

        one.name = "Renamed"
        one.items = [SetItem(assetID: "b", focus: FocusPoint(x: 0.1, y: 0.2), cloudID: nil)]
        try model.saveSet(one)
        try model.saveSet(two)
        try model.deleteSet(two)
        for _ in 0..<3 { gate.signal() }
        await asked?.value
        await model.identifying?.value
        one.items[0].cloudID = "B"
        XCTAssertEqual(try store.sets(), [one])
        XCTAssertEqual(model.sets, [one])
    }

    /// TestOpenEditor checks an editor opened before the identifiers came sees no change of its own, and
    /// that saving it keeps them.
    func testOpenEditor() async throws {
        let draft = set("Set", ["a": nil])
        let store = try makeStore([draft])
        let model = AppModel(store: store, cloudIDs: Lookup(["a": "A"]).find)
        model.load()
        await model.refreshAndWait()
        await model.identifying?.value
        let saved = try XCTUnwrap(model.sets.first)
        XCTAssertEqual(saved.items.first?.cloudID, "A")
        XCTAssertFalse(draft.differs(from: saved))

        var edited = draft
        edited.items.append(SetItem(assetID: "b", focus: nil))
        XCTAssertTrue(edited.differs(from: saved))
        try model.saveSet(edited)
        await model.identifying?.value
        XCTAssertEqual(try cloudIDs(store), [["A", nil]])
        try model.saveSet(set("Other", ["a": nil]))
        XCTAssertEqual(try cloudIDs(store).last, ["A"])
    }

    /// TestDiffers checks what counts as a change to a set.
    func testDiffers() {
        let saved = set("Set", ["a": "A", "b": nil])
        let tests: [(change: (inout PhotoSet) -> Void, want: Bool)] = [
            ({ _ in }, false), // Test 0: Nothing.
            ({ $0.items[1].cloudID = "B" }, false), // Test 1: An identifier.
            ({ $0.keep = false }, false), // Test 2: Live, said out loud.
            ({ $0.keep = true }, true), // Test 3: Kept.
            ({ $0.name = "New" }, true), // Test 4: The name.
            ({ $0.items.reverse() }, true), // Test 5: The order.
            ({ $0.items[0].focus = FocusPoint(x: 0, y: 0) }, true), // Test 6: A focus point.
        ]
        for (testNum, test) in tests.enumerated() {
            var changed = saved
            test.change(&changed)
            XCTAssertEqual(changed.differs(from: saved), test.want, "test \(testNum)")
        }
    }

    /// TestNoAccess checks nothing is asked while Matboard cannot read photos, and that the photos are
    /// asked for once it can.
    func testNoAccess() async throws {
        PhotoAccess.testStatus = .denied
        let store = try makeStore([set("Set", ["a": nil])])
        let lookup = Lookup(["a": "A"])
        let model = AppModel(store: store, cloudIDs: lookup.find)
        model.load()
        await model.refreshAndWait()
        await model.identifying?.value
        XCTAssertEqual(lookup.calls.withLock { $0 }, [])
        PhotoAccess.testStatus = .limited
        await model.refreshAndWait()
        await model.identifying?.value
        XCTAssertEqual(try cloudIDs(store), [["A"]])
    }

    /// TestDamagedMeanwhile checks an answer never writes over a list damaged since it was asked for.
    func testDamagedMeanwhile() async throws {
        let store = try makeStore([])
        let gate = DispatchSemaphore(value: 0)
        let model = AppModel(store: store, cloudIDs: Lookup(["a": "A"], gate: gate).find)
        try model.saveSet(set("Set", ["a": nil]))
        let file = store.root.appendingPathComponent("config/sets.json")
        try Data("broken".utf8).write(to: file)
        gate.signal()
        await model.identifying?.value
        XCTAssertEqual(try Data(contentsOf: file), Data("broken".utf8))
        XCTAssertNil(model.problem)
    }

    /// TestPhotos checks Photos gives real photos an identifier that leads back to them, and leaves out a
    /// photo that does not exist.
    func testPhotos() throws {
        PhotoAccess.testStatus = nil
        guard PhotoAccess.whole else { throw XCTSkip("no full photo access") }
        let assets = PhotoAccess.assets(nil)
        guard let id = assets.firstObject?.localIdentifier else { throw XCTSkip("empty library") }
        let found = PhotoAccess.cloudIDs([id, "gone"])
        XCTAssertEqual(Set(found.keys), [id])
        let cloud = PHCloudIdentifier(stringValue: try XCTUnwrap(found[id]))
        let back = PHPhotoLibrary.shared().localIdentifierMappings(for: [cloud])
        XCTAssertEqual(try back[cloud]?.get(), id)
        PhotoAccess.testStatus = .denied
        XCTAssertEqual(PhotoAccess.cloudIDs([id]), [:])
    }
}
