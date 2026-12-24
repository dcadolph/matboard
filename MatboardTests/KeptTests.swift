import XCTest

@testable import Matboard

/// KeptTests check the store of kept copies, above all that it never deletes a copy still needed.
final class KeptTests: XCTestCase {
    /// MakeStore returns a store in a fresh temporary directory.
    private func makeStore() -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Store(root: root)
    }

    /// Photo returns a kept photo named by id.
    private func photo(_ id: String, provisional: Bool = true) -> KeptPhoto {
        KeptPhoto(
            assetID: id, file: "\(id).heic", date: nil, latitude: nil, longitude: nil, place: nil, width: 4, height: 3,
            provisional: provisional
        )
    }

    /// Set returns a set of ids, Kept or Live.
    private func set(_ ids: [String], keep: Bool) -> PhotoSet {
        PhotoSet(id: UUID(), name: "Set", items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
    }

    /// Files returns the image files in the kept directory.
    private func files(_ store: Store) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.keptDirectory.path)) ?? []
        return Set(names).subtracting(["index.json"])
    }

    /// TestAdd checks a copy is written once and a second one never replaces it.
    func testAdd() throws {
        let store = makeStore()
        XCTAssertTrue(try store.addKept(photo("a", provisional: false), data: Data([1])))
        XCTAssertFalse(try store.addKept(photo("a"), data: Data([2])))
        let kept = try XCTUnwrap(try store.kept()["a"])
        XCTAssertFalse(kept.provisional)
        XCTAssertEqual(try Data(contentsOf: store.keptURL(kept)), Data([1]))
    }

    /// TestDropProvisional checks cancel and launch cleanup delete only marked copies that no
    /// saved Kept set uses.
    func testDropProvisional() throws {
        let tests: [(ids: Set<String>?, wantLeft: Set<String>)] = [
            (["new"], ["saved.heic", "used.heic", "other.heic"]), // Test 0: Cancel drops its own copies.
            (["saved", "used"], ["saved.heic", "used.heic", "new.heic", "other.heic"]), // Test 1: Needed or unmarked.
            (nil, ["saved.heic", "used.heic"]), // Test 2: Launch drops every marked copy not in use.
        ]
        for (testNum, test) in tests.enumerated() {
            let store = makeStore()
            try store.addKept(photo("saved", provisional: false), data: Data([1]))
            for id in ["used", "new", "other"] {
                try store.addKept(photo(id), data: Data([1]))
            }
            try store.saveSets([set(["used"], keep: true), set(["new"], keep: false)])
            try store.dropProvisional(test.ids)
            XCTAssertEqual(files(store), test.wantLeft, "test \(testNum)")
            XCTAssertEqual(Set(try store.kept().values.map(\.file)), test.wantLeft, "test \(testNum)")
        }
    }

    /// TestSharedCopy checks a photo in two Kept sets stays until neither needs it.
    func testSharedCopy() throws {
        let store = makeStore()
        try store.addKept(photo("a"), data: Data([1]))
        var first = set(["a"], keep: true)
        try store.saveSets([first, set(["a"], keep: true)])
        try store.confirmKept()
        XCTAssertEqual(try store.kept()["a"]?.provisional, false)
        first.keep = false
        try store.saveSets([first, set(["a"], keep: true)])
        XCTAssertEqual(try store.removeKept(["a"]), 0)
        XCTAssertEqual(files(store), ["a.heic"])
        try store.saveSets([first])
        XCTAssertEqual(try store.removeKept(["a"]), 1)
        XCTAssertEqual(files(store), [])
    }

    /// TestDamagedIndex checks a damaged index or set list stops every change, so no copy is lost.
    func testDamagedIndex() throws {
        for (testNum, path) in ["kept/index.json", "config/sets.json"].enumerated() {
            let store = makeStore()
            try store.saveSets([])
            try store.addKept(photo("a"), data: Data([1]))
            try Data("broken".utf8).write(to: store.root.appendingPathComponent(path))
            XCTAssertThrowsError(try store.dropProvisional(), "test \(testNum)")
            XCTAssertThrowsError(try store.removeKept(["a"]), "test \(testNum)")
            XCTAssertEqual(files(store), ["a.heic"], "test \(testNum)")
        }
    }

    /// TestBytes checks kept copies count toward the total but not the cap on prepared photos,
    /// and that clearing pools leaves them alone.
    func testBytes() throws {
        let store = makeStore()
        try store.saveSets([])
        let before = store.preparedBytes()
        try store.addKept(photo("a", provisional: false), data: Data(count: 500_000))
        XCTAssertGreaterThanOrEqual(store.keptBytes(), 500_000)
        XCTAssertEqual(store.keptBytes(), store.keptBytes(["a"]))
        XCTAssertEqual(store.bytes(), store.preparedBytes() + store.keptBytes())
        let list = Store.fileBytes(store.root.appendingPathComponent("kept/index.json"))
        XCTAssertEqual(store.preparedBytes(), before + list)
        store.removePools(except: [])
        XCTAssertEqual(files(store), ["a.heic"])
        let lock = store.root.appendingPathComponent("locks/\(Store.keptLock).lock")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
    }

    /// TestStorageReport checks the Storage page adds up to the total, lists only Kept sets with the
    /// largest first, and counts only photos that have a copy.
    func testStorageReport() throws {
        let store = makeStore()
        let sets = [set(["a"], keep: true), set(["a", "b", "missing"], keep: true), set(["b"], keep: false)]
        try store.saveSets(sets)
        try store.addKept(photo("a"), data: Data(count: 1_000))
        try store.addKept(photo("b"), data: Data(count: 5_000))
        let report = StorageReport(store: store, sets: sets)
        XCTAssertEqual(report.widgetBytes + report.keptBytes, store.bytes())
        XCTAssertEqual(report.rows.map(\.id), [sets[1].id, sets[0].id])
        XCTAssertEqual(report.rows.map(\.photos), [2, 1])
        XCTAssertGreaterThanOrEqual(report.rows[0].bytes, 6_000)
        XCTAssertGreaterThanOrEqual(report.rows[1].bytes, 1_000)
        XCTAssertGreaterThan(report.rows[0].bytes, report.rows[1].bytes)
        XCTAssertLessThanOrEqual(report.rows[0].bytes, report.keptBytes)
        XCTAssertEqual(StorageReport(store: makeStore(), sets: []).rows, [])
    }

    /// TestOldSets checks sets saved before Keep existed load as Live.
    func testOldSets() throws {
        let store = makeStore()
        let old = #"[{"id":"\#(UUID().uuidString)","items":[{"assetID":"a"}],"name":"Trips"}]"#
        let url = store.root.appendingPathComponent("config/sets.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(old.utf8).write(to: url)
        let sets = try store.sets()
        XCTAssertEqual(sets.map(\.isKept), [false])
        XCTAssertEqual(PhotoSet.keptIDs(sets), [])
    }
}
