import XCTest

@testable import Matboard

/// ModelTests check that the app never loses a saved set or preset, whatever goes wrong with a
/// write, a file, or the photo library.
@MainActor
final class ModelTests: XCTestCase {
    /// MakeStore returns a store in a fresh temporary directory.
    private func makeStore() throws -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: config.path)
            try? FileManager.default.removeItem(at: root)
        }
        return Store(root: root)
    }

    /// Block makes every write to the store's settings fail, or lets them work again.
    private func block(_ store: Store, _ blocked: Bool) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: blocked ? 0o555 : 0o755], ofItemAtPath: store.root.appendingPathComponent("config").path
        )
    }

    /// Set returns a set of ids.
    private func set(_ name: String, _ ids: [String], keep: Bool = false) -> PhotoSet {
        PhotoSet(id: UUID(), name: name, items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
    }

    /// Preset returns a preset with the standard look.
    private func preset(_ name: String) -> Preset { Preset(id: UUID(), name: name, look: .standard) }

    /// TestFailedSetSave checks a set that cannot be written is reported, leaves the list as it is on
    /// disk, and costs no kept copy, and that saving again works once there is room.
    func testFailedSetSave() throws {
        let store = try makeStore()
        let old = set("Old", ["a"])
        try store.saveSets([old])
        try store.addKept(
            KeptPhoto(
                assetID: "n", file: "n.heic", date: nil, latitude: nil, longitude: nil, place: nil, width: 4, height: 3,
                provisional: true
            ), data: Data([1])
        )
        let model = AppModel(store: store)
        model.load()
        var renamed = old
        renamed.name = "Renamed"
        let new = set("New", ["n"], keep: true)

        try block(store, true)
        XCTAssertThrowsError(try model.saveSet(new, made: ["n"]))
        XCTAssertEqual(model.sets, [old])
        XCTAssertThrowsError(try model.saveSet(renamed))
        XCTAssertEqual(model.sets, [old])
        XCTAssertThrowsError(try model.deleteSet(old))
        XCTAssertEqual(model.sets, [old])
        XCTAssertEqual(try store.sets(), [old])
        XCTAssertNotNil(try store.kept()["n"])

        try block(store, false)
        try model.saveSet(new, made: ["n"])
        XCTAssertEqual(model.sets, [old, new])
        XCTAssertEqual(try store.sets(), [old, new])
        XCTAssertEqual(try store.kept()["n"]?.provisional, false)
    }

    /// TestFailedPresetSave checks the same for presets.
    func testFailedPresetSave() throws {
        let store = try makeStore()
        let old = preset("Old")
        try store.savePresets([old])
        let model = AppModel(store: store)
        model.load()

        try block(store, true)
        XCTAssertThrowsError(try model.savePreset(preset("New")))
        XCTAssertEqual(model.presets, [old])
        XCTAssertThrowsError(try model.deletePreset(old))
        XCTAssertEqual(model.presets, [old])

        try block(store, false)
        try model.deletePreset(old)
        XCTAssertEqual(try store.presets(), [])
    }

    /// TestProblemWords checks each alert.
    func testProblemWords() {
        let full = "There isn't enough space on this iPad. Free up some space, then tap Save again."
        let again = "Something went wrong. Tap Save to try again."
        let tests: [(got: Problem, wantTitle: String, wantMessage: String)] = [
            (.notSaved(.set, StoreError.full, device: "iPad"), "This set wasn't saved", full), // Test 0: Full disk.
            (.notSaved(.set, StoreError.write), "This set wasn't saved", again), // Test 1: Any other reason.
            (.notSaved(.preset, StoreError.full, device: "iPad"), "This preset wasn't saved", full), // Test 2: Preset.
            (.notSaved(.preset, StoreError.decode), "This preset wasn't saved", again), // Test 3: Unreadable file.
            (.notDeleted(.set), "This set wasn't deleted", "Something went wrong. Try again."), // Test 4: Delete.
            (.notDeleted(.preset), "This preset wasn't deleted", "Something went wrong. Try again."), // Test 5: Delete.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(test.got, Problem(title: test.wantTitle, message: test.wantMessage), "test \(testNum)")
        }
    }

    /// TestMissingPhotosStay checks a set keeps photos the library cannot find, as when the library is
    /// briefly empty or a new iPhone gave every photo a new identifier.
    func testMissingPhotosStay() async throws {
        guard PhotoAccess.whole else { throw XCTSkip("no full photo access") }
        let store = try makeStore()
        let sets = [set("Beach", ["gone-1", "gone-2"]), set("Kept", ["gone-3"], keep: true)]
        try store.saveSets(sets)
        let model = AppModel(store: store)
        model.load()
        await model.refreshAndWait()
        XCTAssertEqual(model.sets, sets)
        XCTAssertEqual(try store.sets(), sets)
        XCTAssertEqual(model.readableCount(sets[0]), 0)
    }

    /// TestUnreadableFile checks that a file that cannot be read is reported, does not hide the other
    /// one, is never written over, and leaves the draft for later.
    func testUnreadableFile() throws {
        let damaged = Data("not json".utf8)
        for name in ["sets", "presets"] {
            let store = try makeStore()
            let saved = set("Saved", ["a"]), look = preset("Look"), draft = set("Draft", ["d"])
            try store.saveSets([saved])
            try store.savePresets([look])
            try store.saveDraft(SetDraft(date: Date(), set: draft))
            let file = store.root.appendingPathComponent("config/\(name).json")
            let good = try Data(contentsOf: file)
            try damaged.write(to: file)
            let model = AppModel(store: store)
            model.load()
            XCTAssertNotNil(model.problem, name)
            XCTAssertEqual(model.sets, name == "sets" ? [] : [saved], name)
            XCTAssertEqual(model.presets, name == "sets" ? [look] : [], name)
            XCTAssertEqual(model.draft, name == "sets" ? nil : draft, name)

            let newSet = set("New", ["b"]), newLook = preset("New")
            if name == "sets" {
                XCTAssertThrowsError(try model.saveSet(newSet))
                XCTAssertThrowsError(try model.deleteSet(saved))
            } else {
                XCTAssertThrowsError(try model.savePreset(newLook))
                XCTAssertThrowsError(try model.deletePreset(look))
            }
            XCTAssertEqual(try Data(contentsOf: file), damaged, name)

            // The file can be read again, and a save keeps what was in it.
            try good.write(to: file)
            if name == "sets" {
                try model.saveSet(newSet)
                XCTAssertEqual(try store.sets(), [saved, newSet])
                XCTAssertEqual(store.takeDraft(now: Date()), draft)
            } else {
                try model.savePreset(newLook)
                XCTAssertEqual(try store.presets(), [look, newLook])
            }
        }
    }
}
