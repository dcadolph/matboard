import CoreGraphics
import SwiftUI
import UIKit
import XCTest

@testable import Matboard

final class StoreTests: XCTestCase {
    /// Store returns a store in a fresh temporary directory.
    private func makeStore() throws -> Store {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Store(root: root)
    }

    /// TestMissingFiles checks missing files read as empty defaults.
    func testMissingFiles() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.sets(), [])
        XCTAssertNil(try store.manifest("none"))
        XCTAssertEqual(try store.state("none"), WidgetState(offset: 0))
        XCTAssertEqual(try store.history("none"), .empty)
        XCTAssertNil(try store.access())
    }

    /// TestCorruptFile checks a broken file is reported, not read as empty.
    func testCorruptFile() throws {
        let store = try makeStore()
        let url = store.root.appendingPathComponent("config/sets.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        XCTAssertThrowsError(try store.sets()) { XCTAssertEqual($0 as? StoreError, .decode) }
    }

    /// TestAdvance checks Next taps accumulate.
    func testAdvance() throws {
        let store = try makeStore()
        try store.advance("k")
        try store.advance("k")
        XCTAssertEqual(try store.state("k").offset, 2)
    }

    /// TestManifestPrunes checks saving a manifest removes images it no longer lists.
    func testManifestPrunes() throws {
        let store = try makeStore()
        let directory = store.poolDirectory("k")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["g1-0.jpg", "g2-0.jpg"] {
            try Data([1]).write(to: directory.appendingPathComponent(name))
        }
        let spec = PoolSpec(
            source: Source(kind: .library, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: .shuffle, rotation: .manual, look: .standard, family: .small
        )
        let item = PoolItem(assetID: "a", file: "g2-0.jpg", date: Date(timeIntervalSince1970: 0), place: nil, dayKey: nil)
        try store.saveManifest(PoolManifest(key: "k", spec: spec, createdAt: Date(), startSlot: 0, items: [item]))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(names, ["g2-0.jpg", "manifest.json"])
        XCTAssertEqual(try store.manifest("k")?.items, [item])
    }

    /// TestRemovePools checks only pools in use survive.
    func testRemovePools() throws {
        let store = try makeStore()
        try store.advance("keep")
        try store.advance("drop")
        try store.saveHistory(.empty, "drop")
        store.removePools(except: ["keep"])
        XCTAssertEqual(try store.state("keep").offset, 1)
        XCTAssertEqual(try store.state("drop").offset, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.appendingPathComponent("history/drop.json").path))
    }
}

final class RendererTests: XCTestCase {
    /// Solid returns an image of one color.
    private func solid(_ color: UIColor, size: CGSize) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            color.setFill()
            drawing.fill(CGRect(origin: .zero, size: size))
        }.cgImage!
    }

    /// Average returns the mean red, green, and blue of an image.
    private func average(_ image: CGImage) -> (red: Double, green: Double, blue: Double) {
        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sums = (0.0, 0.0, 0.0)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            sums.0 += Double(pixels[index])
            sums.1 += Double(pixels[index + 1])
            sums.2 += Double(pixels[index + 2])
        }
        let count = Double(width * height)
        return (sums.0 / count, sums.1 / count, sums.2 / count)
    }

    /// TestSizes checks each framing renders at the expected size.
    func testSizes() {
        let photo = solid(.gray, size: CGSize(width: 300, height: 400))
        let target = CGSize(width: 200, height: 100)
        let tests: [(look: Look, want: CGSize)] = [
            (Look(fill: .fill, mat: .bare, filter: .original, caption: .off), target), // Test 0: Fill covers.
            (Look(fill: .fit, mat: .bare, filter: .original, caption: .off), CGSize(width: 75, height: 100)), // Test 1: Fit keeps the photo's shape.
            (Look(fill: .fit, mat: .white, filter: .original, caption: .off), target), // Test 2: A mat fills the widget.
            (Look(fill: .fill, mat: .blurred, filter: .original, caption: .off), target), // Test 3: Blurred fills the widget.
        ]
        for (testNum, test) in tests.enumerated() {
            let image = Renderer.render(photo, target: target, look: test.look, focus: nil)
            XCTAssertEqual(image.size, test.want, "test \(testNum)")
        }
    }

    /// TestFilters checks each filter moves color the right way.
    func testFilters() {
        let photo = solid(UIColor(red: 0.6, green: 0.5, blue: 0.4, alpha: 1), size: CGSize(width: 64, height: 64))
        let base = average(photo)
        let warm = average(Renderer.applyFilter(.warm, to: photo)!)
        let cool = average(Renderer.applyFilter(.cool, to: photo)!)
        let mono = average(Renderer.applyFilter(.mono, to: photo)!)
        XCTAssertGreaterThan(warm.red / warm.blue, base.red / base.blue)
        XCTAssertLessThan(cool.red / cool.blue, base.red / base.blue)
        XCTAssertEqual(mono.red, mono.blue, accuracy: 2)
        XCTAssertNil(Renderer.applyFilter(.original, to: photo))
        XCTAssertNotNil(Renderer.applyFilter(.fade, to: photo))
    }

    /// TestWhiteMat checks the mat border is drawn in the mat color.
    func testWhiteMat() {
        let photo = solid(.black, size: CGSize(width: 100, height: 100))
        let image = Renderer.render(
            photo, target: CGSize(width: 100, height: 100),
            look: Look(fill: .fill, mat: .white, filter: .original, caption: .off), focus: nil
        )
        let corner = image.cgImage!.cropping(to: CGRect(x: 0, y: 0, width: 4, height: 4))!
        XCTAssertGreaterThan(average(corner).red, 240)
    }
}

/// IllustrationTests draw each first-run picture, saving them for review when asked.
@MainActor
final class IllustrationTests: XCTestCase {
    /// TestDrawings renders every picture and each Reduce Motion still to a non-empty image.
    func testDrawings() throws {
        var views: [(String, AnyView)] = [
            ("home-screen", AnyView(HomeScreenArt())),
            ("photo-stack", AnyView(PhotoStackArt())),
            ("edit-menu", AnyView(EditMenuArt())),
        ]
        for (index, still) in AddWidgetSteps.stills.enumerated() {
            views.append(("add-widget-\(index)", AnyView(AddWidgetScene(time: still.time))))
        }
        views.append(("add-widget-end", AnyView(AddWidgetScene(time: 6.5))))
        let samples = ProcessInfo.processInfo.environment["MATBOARD_SAMPLES"]
        for (name, view) in views {
            let renderer = ImageRenderer(content: view.frame(width: 320, height: 300).background(Color.white))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage, name)
            XCTAssertEqual(image.size, CGSize(width: 320, height: 300), name)
            if let samples, let data = image.pngData() {
                try data.write(to: URL(fileURLWithPath: samples).appendingPathComponent("\(name).png"))
            }
        }
    }
}
