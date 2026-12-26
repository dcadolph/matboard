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

    /// TestRemovedCopy checks a kept photo taken out of its set leaves the set, the widget and the
    /// disk, and that a copy another set uses stays on disk.
    func testRemovedCopy() throws {
        let store = try makeStore()
        for id in ["a", "b", "shared"] {
            try keep(store, id, date: nil)
        }
        let old = set("Old", ["a", "b", "shared"], keep: true), other = set("Other", ["shared"], keep: true)
        try store.saveSets([old, other])
        let spec = PoolSpec(
            source: Source(kind: .handPicked, collectionID: old.id.uuidString),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: .newestFirst, rotation: .interval(minutes: 60), look: .standard, shape: .square
        )
        let items = ["a", "b", "shared"].map {
            PoolItem(assetID: $0, file: "\($0).heic", date: nil, place: nil, dayKey: nil, stamp: "", bytes: 1)
        }
        try store.saveManifest(PoolManifest(key: spec.key, spec: spec, createdAt: Date(), startSlot: 0, items: items))
        try FileManager.default.createDirectory(at: store.poolDirectory(spec.key), withIntermediateDirectories: true)
        let drawn = store.poolDirectory(spec.key).appendingPathComponent("b.heic")
        try Data([1]).write(to: drawn)
        let copy = store.keptURL(try XCTUnwrap(try store.kept()["b"]))
        let model = AppModel(store: store)
        model.load()

        var smaller = old
        smaller.items.removeAll { $0.assetID != "a" }
        try model.saveSet(smaller)
        XCTAssertEqual(try store.manifest(spec.key)?.items.map(\.assetID), ["a"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: drawn.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(Set(try store.kept().keys), ["a", "shared"])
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

    /// TestUnreadableFile checks that a damaged file is reported, does not hide the other one, is
    /// never written over by a save, and leaves the draft for later.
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
            XCTAssertEqual(model.asking, name == "sets" ? .set : .preset, name)
            XCTAssertNil(model.problem, name)
            XCTAssertNil(model.draft, name)
            model.asking = nil
            model.showNext()
            XCTAssertNil(model.asking, "the alert came up twice")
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

    /// Lock makes a settings file impossible to read, or readable again.
    private func lock(_ store: Store, _ name: String, _ locked: Bool) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: locked ? 0o000 : 0o644],
            ofItemAtPath: store.root.appendingPathComponent("config/\(name).json").path
        )
    }

    /// Keep adds a kept copy to store.
    private func keep(_ store: Store, _ id: String, date: Date?, provisional: Bool = false) throws {
        try store.addKept(
            KeptPhoto(assetID: id, file: "\(id).heic", date: date, width: 1, height: 1, provisional: provisional),
            data: Data(id.utf8)
        )
    }

    /// Damage writes nonsense over a settings file.
    private func damage(_ store: Store, _ name: String) throws {
        try Data("broken \(name)".utf8).write(to: store.root.appendingPathComponent("config/\(name).json"))
    }

    /// Bytes returns what a settings file holds, or nil when there is none.
    private func bytes(_ store: Store, _ name: String) -> String? {
        (try? Data(contentsOf: store.root.appendingPathComponent("config/\(name).json")))
            .map { String(decoding: $0, as: UTF8.self) }
    }

    /// TestUnreadFile checks a file that cannot be read for now keeps today's alert, offers no way to
    /// start over, and is read again when the app comes to the front.
    func testUnreadFile() throws {
        for name in ["sets", "presets"] {
            let store = try makeStore()
            let saved = set("Saved", ["a"]), look = preset("Look"), draft = set("Draft", ["d"])
            try store.saveSets([saved])
            try store.savePresets([look])
            try store.saveDraft(SetDraft(date: Date(), set: draft))
            try lock(store, name, true)
            let model = AppModel(store: store)
            model.load()
            XCTAssertEqual(model.problem, .unreadable, name)
            XCTAssertEqual(model.unread, name == "sets" ? [.set] : [.preset])
            XCTAssertEqual(model.damaged, [], name)
            model.problem = nil
            model.showNext()
            XCTAssertNil(model.asking, name)
            XCTAssertEqual(model.draft, name == "sets" ? nil : draft, name)
            model.retry()
            XCTAssertNil(model.problem, "\(name): coming back repeated the alert")

            try lock(store, name, false)
            model.retry()
            XCTAssertEqual(model.unread, [], name)
            XCTAssertEqual(model.sets, [saved], name)
            XCTAssertEqual(model.presets, [look], name)
            XCTAssertEqual(model.draft, draft, name)
        }
    }

    /// TestBothDamaged checks the sets alert comes first, then the presets alert, each once.
    func testBothDamaged() throws {
        let store = try makeStore()
        try damage(store, "sets")
        try damage(store, "presets")
        let model = AppModel(store: store)
        model.load()
        XCTAssertEqual(model.asking, .set)
        model.showNext()
        XCTAssertEqual(model.asking, .set, "an alert replaced the one on screen")
        model.asking = nil
        model.showNext()
        XCTAssertEqual(model.asking, .preset)
        model.asking = nil
        model.showNext()
        XCTAssertTrue(model.quiet)
        XCTAssertEqual(model.damaged, [.set, .preset])
        model.askToStartOver(.set)
        XCTAssertEqual(model.asking, .set)
    }

    /// TestStartOver checks starting over sets the damaged file aside, puts every kept copy in one
    /// set, oldest first, deletes none, and then opens the draft.
    func testStartOver() throws {
        let store = try makeStore()
        let draft = set("Draft", ["d"])
        try store.saveDraft(SetDraft(date: Date(), set: draft))
        try keep(store, "undated", date: nil)
        try keep(store, "new", date: Date(timeIntervalSince1970: 200))
        try keep(store, "old", date: Date(timeIntervalSince1970: 100))
        try keep(store, "unsaved", date: Date(timeIntervalSince1970: 50), provisional: true)
        for name in ["sets", "presets"] {
            try damage(store, name)
            try Data("older".utf8).write(to: store.root.appendingPathComponent("config/\(name)-damaged.json"))
        }
        let model = AppModel(store: store)
        model.load()
        model.startOver(.set)
        model.asking = nil
        XCTAssertEqual(model.sets.map(\.name), ["Kept photos"])
        XCTAssertEqual(model.sets.first?.items.map(\.assetID), ["old", "new", "undated"])
        XCTAssertEqual(model.sets.first?.isKept, true)
        XCTAssertEqual(try store.sets(), model.sets)
        XCTAssertEqual(bytes(store, "sets-damaged"), "broken sets")
        XCTAssertEqual(model.damaged, [.preset])
        model.showNext()
        XCTAssertEqual(model.asking, .preset)
        model.startOver(.preset)
        model.asking = nil
        XCTAssertEqual(try store.presets(), [])
        XCTAssertEqual(bytes(store, "presets-damaged"), "broken presets")
        XCTAssertEqual(model.damaged, [])
        model.showNext()
        XCTAssertEqual(model.draft, draft)
        XCTAssertNil(model.problem)
        Keeper(store: store).cleanUp()
        XCTAssertEqual(try Set(store.kept().keys), ["old", "new", "undated"])
    }

    /// TestStartOverEmpty checks the new list is empty when nothing is kept or the copies cannot be
    /// listed, and that their folder is then left alone.
    func testStartOverEmpty() throws {
        for broken in [false, true] {
            let store = try makeStore()
            let index = store.keptDirectory.appendingPathComponent("index.json")
            if broken {
                try keep(store, "a", date: nil)
                try Data("broken".utf8).write(to: index)
            }
            try damage(store, "sets")
            let model = AppModel(store: store)
            model.load()
            XCTAssertFalse(model.damageWords(.set).message.contains("Kept photos"))
            model.startOver(.set)
            XCTAssertEqual(try store.sets(), [])
            XCTAssertEqual(model.damaged, [])
            if broken {
                XCTAssertEqual(try Data(contentsOf: index), Data("broken".utf8))
                XCTAssertTrue(FileManager.default.fileExists(atPath: store.keptDirectory.appendingPathComponent("a.heic").path))
            }
        }
    }

    /// TestStartOverFails checks a start over that cannot be written leaves the damaged file as it
    /// was and says so, and that one which finds the file fine again just shows it.
    func testStartOverFails() throws {
        for (name, kind) in [("sets", Problem.Kind.set), ("presets", .preset)] {
            let store = try makeStore()
            try damage(store, name)
            let model = AppModel(store: store)
            model.load()
            try block(store, true)
            model.startOver(kind)
            model.asking = nil
            model.showNext()
            XCTAssertEqual(model.problem, .notStartedOver, name)
            XCTAssertEqual(bytes(store, name), "broken \(name)")
            XCTAssertEqual(model.damaged, [kind])
            try block(store, false)
            model.problem = nil

            let saved = set("Saved", ["a"]), look = preset("Look")
            if kind == .set { try store.saveSets([saved]) } else { try store.savePresets([look]) }
            model.startOver(kind)
            XCTAssertEqual(model.damaged, [], name)
            XCTAssertEqual(model.sets, kind == .set ? [saved] : [], name)
            XCTAssertEqual(model.presets, kind == .set ? [] : [look], name)
            XCTAssertNil(bytes(store, "\(name)-damaged"))
        }
    }

    /// TestDamagedKeepsCopies checks launch deletes no kept copy while either list cannot be opened
    /// or read.
    func testDamagedKeepsCopies() throws {
        for name in ["sets", "presets"] {
            for locked in [false, true] {
                let store = try makeStore()
                try store.saveSets([])
                try store.savePresets([])
                try keep(store, "a", date: nil, provisional: true)
                if locked { try lock(store, name, true) } else { try damage(store, name) }
                Keeper(store: store).cleanUp()
                XCTAssertEqual(try Set(store.kept().keys), ["a"], "\(name), locked \(locked)")
            }
        }
    }

    /// TestDamageWords checks the damage alerts.
    func testDamageWords() {
        let sets = "Matboard can't open it. You can start over with an empty list and make your sets again. Your photos"
            + " in Photos aren't affected. Widgets that show a set will need a new one."
        let presets = "Matboard can't open it. You can start over with an empty list and make your presets again. Your"
            + " sets and photos aren't affected. Widgets that use a preset will use their own settings until you choose a"
            + " new one."
        let tests: [(got: Problem, wantTitle: String, wantMessage: String)] = [
            (.damaged(.set, kept: false), "Matboard's list of sets is damaged", sets), // Test 0: Nothing kept.
            (.damaged(.set, kept: true), "Matboard's list of sets is damaged",
             sets + " Photos Matboard kept will be in a set called Kept photos."), // Test 1: Kept copies.
            (.damaged(.preset, kept: true), "Matboard's list of presets is damaged", presets), // Test 2: Presets.
        ]
        for (testNum, test) in tests.enumerated() {
            XCTAssertEqual(test.got, Problem(title: test.wantTitle, message: test.wantMessage), "test \(testNum)")
        }
    }
}
