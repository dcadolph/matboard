import Photos
import UIKit
import XCTest

@testable import Matboard

/// PreparerTests run the real preparation path against the simulator's photo library. They
/// skip when the library is empty or access was not granted.
final class PreparerTests: XCTestCase {
    /// Preparer returns a preparer writing to a fresh temporary store.
    private func makePreparer() -> Preparer {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Preparer(
            store: Store(root: root), calendar: .current, screen: CGSize(width: 402, height: 874), scale: 3,
            isPad: false
        )
    }

    /// RequireLibrary skips unless photos are readable.
    private func requireLibrary() throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { throw XCTSkip("no photo access: status \(status.rawValue)") }
        guard PHAsset.fetchAssets(with: .image, options: nil).count > 0 else { throw XCTSkip("empty library") }
    }

    /// TestPrepareLibrary prepares each look and checks the files and sizes written.
    func testPrepareLibrary() async throws {
        try requireLibrary()
        let looks: [Look] = [
            Look(fill: .fill, mat: .bare, filter: .original, caption: .date), // Test 0: Plain fill.
            Look(fill: .fit, mat: .white, filter: .warm, caption: .off), // Test 1: Fit on a white mat.
            Look(fill: .fill, mat: .blurred, filter: .mono, caption: .off), // Test 2: Blurred mat.
        ]
        for (testNum, look) in looks.enumerated() {
            let preparer = makePreparer()
            let spec = PoolSpec(
                source: Source(kind: .library, collectionID: ""),
                filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
                order: .newestFirst, rotation: .interval(minutes: 60), look: look, family: .medium
            )
            var reports: [Int] = []
            try await preparer.prepare(spec, now: Date()) { done, _ in reports.append(done) }
            let manifest = try XCTUnwrap(try preparer.store.manifest(spec.key), "test \(testNum)")
            let total = PHAsset.fetchAssets(with: preparer.fetchOptions(spec.filter)).count
            XCTAssertEqual(manifest.items.count, min(total, Selection.cap), "test \(testNum)")
            XCTAssertEqual(reports.last, manifest.items.count, "test \(testNum)")
            XCTAssertFalse(preparer.needsRefill(spec, now: Date()), "test \(testNum)")
            let target = WidgetMetrics.pixelSize(for: .medium, screen: preparer.screen, scale: 3, isPad: false)
            if let samples = ProcessInfo.processInfo.environment["MATBOARD_SAMPLES"], let first = manifest.items.first {
                let from = preparer.store.poolDirectory(spec.key).appendingPathComponent(first.file)
                let to = URL(fileURLWithPath: samples).appendingPathComponent("look-\(testNum).jpg")
                try? FileManager.default.removeItem(at: to)
                try? FileManager.default.copyItem(at: from, to: to)
            }
            for item in manifest.items {
                let path = preparer.store.poolDirectory(spec.key).appendingPathComponent(item.file).path
                let image = try XCTUnwrap(UIImage(contentsOfFile: path), "test \(testNum)")
                XCTAssertEqual(image.size.width * image.scale, target.width, "test \(testNum)")
                XCTAssertEqual(image.size.height * image.scale, target.height, "test \(testNum)")
            }
        }
    }

    /// TestRefillAfterUse checks a pool asks for a refill once three quarters have been shown.
    func testRefillAfterUse() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let spec = PoolSpec(
            source: Source(kind: .library, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: false, orientation: .all),
            order: .shuffle, rotation: .manual, look: .standard, family: .small
        )
        try await preparer.prepare(spec, now: Date()) { _, _ in }
        let count = try XCTUnwrap(try preparer.store.manifest(spec.key)).items.count
        let needed = (count * 3 + 3) / 4
        for _ in 0..<needed - 1 {
            try preparer.store.advance(spec.key)
        }
        XCTAssertFalse(preparer.needsRefill(spec, now: Date()))
        try preparer.store.advance(spec.key)
        XCTAssertTrue(preparer.needsRefill(spec, now: Date()))
    }

    /// TestMissingAlbum checks a deleted album is reported.
    func testMissingAlbum() async throws {
        try requireLibrary()
        let preparer = makePreparer()
        let spec = PoolSpec(
            source: Source(kind: .album, collectionID: "gone"),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: .shuffle, rotation: .manual, look: .standard, family: .small
        )
        do {
            try await preparer.prepare(spec, now: Date()) { _, _ in }
            XCTFail("expected missing album")
        } catch {
            XCTAssertEqual(error as? PrepareError, .missingAlbum)
        }
    }
}
