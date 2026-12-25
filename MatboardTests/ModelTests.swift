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

    /// Set returns a set of ids.
    private func set(_ name: String, _ ids: [String], keep: Bool = false) -> PhotoSet {
        PhotoSet(id: UUID(), name: name, items: ids.map { SetItem(assetID: $0, focus: nil) }, keep: keep)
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
}
