import CoreGraphics
import XCTest

@testable import Matboard

/// Chicago is a fixed calendar so daily tests do not depend on the machine's zone.
private func chicago() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    return calendar
}

/// Date builds a Chicago date from parts.
private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    chicago().date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

final class ScheduleTests: XCTestCase {
    /// TestIntervalSlots checks slot numbers across interval boundaries.
    func testIntervalSlots() {
        let calendar = chicago()
        let rotation = Rotation.interval(minutes: 15)
        let tests: [(at: TimeInterval, want: Int)] = [
            (0, 0), // Test 0: Epoch is slot zero.
            (899, 0), // Test 1: One second before the boundary stays in slot zero.
            (900, 1), // Test 2: The boundary starts slot one.
            (-1, -1), // Test 3: Before the epoch rounds down.
        ]
        for (testNum, test) in tests.enumerated() {
            let got = Schedule.slot(at: Date(timeIntervalSince1970: test.at), rotation: rotation, calendar: calendar)
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
    }

    /// TestDailySlot checks the daily slot changes at the chosen time, not at midnight.
    func testDailySlot() {
        let calendar = chicago()
        let rotation = Rotation.daily(hour: 7, minute: 30)
        let before = Schedule.slot(at: date(2026, 12, 17, 7, 29), rotation: rotation, calendar: calendar)
        let after = Schedule.slot(at: date(2026, 12, 17, 7, 30), rotation: rotation, calendar: calendar)
        let lateYesterday = Schedule.slot(at: date(2026, 12, 16, 23, 0), rotation: rotation, calendar: calendar)
        XCTAssertEqual(after - before, 1)
        XCTAssertEqual(before, lateYesterday)
    }

    /// TestIndexWraps checks steps wrap in both directions.
    func testIndexWraps() {
        let tests: [(step: Int, count: Int, want: Int)] = [
            (0, 5, 0), // Test 0: The first step shows the first photo.
            (4, 5, 4), // Test 1: Last photo before wrapping.
            (5, 5, 0), // Test 2: Wraps to the first photo.
            (-2, 5, 3), // Test 3: A step before the first wraps backward.
            (-5, 5, 0), // Test 4: A whole pass before the first.
            (3, 0, 0), // Test 5: No photos returns zero.
        ]
        for (testNum, test) in tests.enumerated() {
            let ids = (0..<test.count).map { "p\($0)" }
            XCTAssertEqual(Schedule.index(step: test.step, ids: ids, reshuffle: false), test.want, "test \(testNum)")
        }
    }

    /// TestReshuffle checks later passes show every photo once in a new order, with no photo
    /// shown twice in a row across a pass boundary.
    func testReshuffle() {
        let ids = (0..<7).map { "p\($0)" }
        let passes = (0..<40).map { cycle in
            ids.indices.map { Schedule.index(step: cycle * ids.count + $0, ids: ids, reshuffle: true) }
        }
        XCTAssertEqual(passes[0], Array(ids.indices))
        for (cycle, pass) in passes.enumerated() {
            XCTAssertEqual(Set(pass), Set(ids.indices), "pass \(cycle)")
            if cycle > 0 {
                XCTAssertNotEqual(pass.first, passes[cycle - 1].last, "pass \(cycle)")
            }
        }
        XCTAssertGreaterThan(Set(passes).count, 35)
        XCTAssertEqual(Schedule.index(step: 9, ids: ids, reshuffle: false), 2)
        XCTAssertEqual(Schedule.index(step: 0, ids: ["a"], reshuffle: true), 0)
    }

    /// TestPassKeepsOrder checks the other photos stay in order when one leaves, apart from the two that
    /// may trade places at the start of a pass.
    func testPassKeepsOrder() {
        let ids = (0..<12).map { "p\($0)" }
        let fewer = ids.filter { $0 != "p5" }
        for cycle in 1..<20 {
            let all = Schedule.pass(cycle, ids: ids, reshuffle: true).map { ids[$0] }.filter { $0 != "p5" }
            let left = Schedule.pass(cycle, ids: fewer, reshuffle: true).map { fewer[$0] }
            XCTAssertEqual(Array(left.dropFirst(3)), Array(all.dropFirst(3)), "pass \(cycle)")
        }
    }

    /// TestDatesQuarterHour checks a day of 15-minute changes.
    func testDatesQuarterHour() {
        let now = Date(timeIntervalSince1970: 900 * 1000 + 60)
        let dates = Schedule.dates(from: now, rotation: .interval(minutes: 15), calendar: chicago())
        XCTAssertEqual(dates.count, 97)
        XCTAssertEqual(dates.first, now)
        XCTAssertEqual(dates[1], Date(timeIntervalSince1970: 900 * 1001))
        XCTAssertLessThanOrEqual(dates.last!.timeIntervalSince(now), Schedule.horizon)
    }

    /// TestDatesDailyAndManual checks daily yields the next change and manual yields only now.
    func testDatesDailyAndManual() {
        let now = date(2026, 12, 17, 12, 0)
        let daily = Schedule.dates(from: now, rotation: .daily(hour: 7, minute: 0), calendar: chicago())
        XCTAssertEqual(daily, [now, date(2026, 12, 18, 7, 0)])
        XCTAssertEqual(Schedule.dates(from: now, rotation: .manual, calendar: chicago()), [now])
    }
}

final class SelectionTests: XCTestCase {
    /// TestShuffleSkipsShown checks shuffle never repeats shown photos while unseen ones remain.
    func testShuffleSkipsShown() {
        var rng = SplitMix64(state: 7)
        let history = History(shown: Set((0..<5).map { "p\($0)" }), cursor: 0)
        let result = Selection.pick(
            count: 10, limit: 5, order: .shuffle, history: history, id: { "p\($0)" }, eligible: { _ in true },
            rng: &rng
        )
        XCTAssertEqual(Set(result.positions), Set(5..<10))
        XCTAssertEqual(result.history.shown.count, 10)
    }

    /// TestShuffleStartsNewPass checks a used-up source starts over without duplicates in a pool.
    func testShuffleStartsNewPass() {
        var rng = SplitMix64(state: 11)
        let history = History(shown: Set((0..<8).map { "p\($0)" }), cursor: 0)
        let result = Selection.pick(
            count: 10, limit: 6, order: .shuffle, history: history, id: { "p\($0)" }, eligible: { _ in true },
            rng: &rng
        )
        XCTAssertEqual(result.positions.count, 6)
        XCTAssertEqual(Set(result.positions).count, 6)
        XCTAssertTrue(result.positions.contains(8))
        XCTAssertTrue(result.positions.contains(9))
        XCTAssertEqual(result.history.shown, Set(result.positions.map { "p\($0)" }))
    }

    /// TestEligibleFilter checks ineligible photos are never picked in any order.
    func testEligibleFilter() {
        for order in PhotoOrder.allCases {
            var rng = SplitMix64(state: 3)
            let result = Selection.pick(
                count: 20, limit: 20, order: order, history: .empty, id: { "p\($0)" }, eligible: { $0 % 2 == 0 },
                rng: &rng
            )
            XCTAssertEqual(Set(result.positions), Set(stride(from: 0, to: 20, by: 2)), "\(order)")
        }
    }

    /// TestWalkOrders checks newest and oldest first walk from the cursor and wrap.
    func testWalkOrders() {
        var rng = SplitMix64(state: 1)
        let tests: [(order: PhotoOrder, cursor: Int, want: [Int], wantCursor: Int)] = [
            (.newestFirst, 0, [0, 1, 2], 3), // Test 0: Newest first from the start.
            (.newestFirst, 4, [4, 0, 1], 2), // Test 1: Wraps past the oldest photo.
            (.oldestFirst, 0, [4, 3, 2], 3), // Test 2: Oldest first walks backward.
            (.oldestFirst, 9, [4, 3, 2], 3), // Test 3: A stale cursor restarts.
        ]
        for (testNum, test) in tests.enumerated() {
            let result = Selection.pick(
                count: 5, limit: 3, order: test.order, history: History(shown: [], cursor: test.cursor),
                id: { "p\($0)" }, eligible: { _ in true }, rng: &rng
            )
            XCTAssertEqual(result.positions, test.want, "test \(testNum)")
            XCTAssertEqual(result.history.cursor, test.wantCursor, "test \(testNum)")
        }
    }

    /// TestEmpty checks an empty source picks nothing.
    func testEmpty() {
        var rng = SplitMix64(state: 1)
        let result = Selection.pick(
            count: 0, limit: 96, order: .shuffle, history: .empty, id: { "p\($0)" }, eligible: { _ in true },
            rng: &rng
        )
        XCTAssertEqual(result.positions, [])
    }
}

final class GeometryTests: XCTestCase {
    /// TestCropRect checks crop size, centering, and clamping.
    func testCropRect() {
        let tests: [(size: CGSize, aspect: CGFloat, focus: CGRect?, want: CGRect)] = [
            // Test 0: Square crop of a portrait photo, centered.
            (CGSize(width: 300, height: 400), 1, nil, CGRect(x: 0, y: 50, width: 300, height: 300)),
            // Test 1: Wide crop of a portrait photo keeps the full width.
            (CGSize(width: 300, height: 400), 2, nil, CGRect(x: 0, y: 125, width: 300, height: 150)),
            // Test 2: A focus near the top pulls the crop up and clamps at the edge.
            (CGSize(width: 300, height: 400), 1, CGRect(x: 0.4, y: 0.02, width: 0.2, height: 0.05),
             CGRect(x: 0, y: 0, width: 300, height: 300)),
            // Test 3: A focus point on the right of a landscape photo.
            (CGSize(width: 400, height: 200), 1, CGRect(x: 0.75, y: 0.5, width: 0, height: 0),
             CGRect(x: 200, y: 0, width: 200, height: 200)),
            // Test 4: An empty image returns itself.
            (CGSize.zero, 1, nil, CGRect.zero),
        ]
        for (testNum, test) in tests.enumerated() {
            let focus = test.focus.map { FocusArea(subject: $0, keep: nil) }
            let got = CropMath.cropRect(imageSize: test.size, aspect: test.aspect, focus: focus)
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
        let keeps: [(focus: FocusArea, want: CGRect)] = [
            // Test 5: A person and dog filling the frame center the crop on both.
            (FocusArea(subject: CGRect(x: 0.2, y: 0.25, width: 0.6, height: 0.5), keep: CGRect(x: 0.4, y: 0.3, width: 0.1, height: 0.1)),
             CGRect(x: 0, y: 50, width: 300, height: 300)),
            // Test 6: A subject taller than the crop still keeps the face near its top in view.
            (FocusArea(subject: CGRect(x: 0.2, y: 0.02, width: 0.6, height: 0.96), keep: CGRect(x: 0.4, y: 0.02, width: 0.1, height: 0.08)),
             CGRect(x: 0, y: 8, width: 300, height: 300)),
            // Test 7: Faces too tall for the crop fall back to the subject's center.
            (FocusArea(subject: CGRect(x: 0, y: 0, width: 1, height: 1), keep: CGRect(x: 0, y: 0, width: 1, height: 0.9)),
             CGRect(x: 0, y: 50, width: 300, height: 300)),
        ]
        for (testNum, test) in keeps.enumerated() {
            let got = CropMath.cropRect(imageSize: CGSize(width: 300, height: 400), aspect: 1, focus: test.focus)
            XCTAssertEqual(got, test.want, "test \(testNum + 5)")
        }
    }

    /// TestFitAndFill checks scaling keeps the aspect.
    func testFitAndFill() {
        XCTAssertEqual(
            CropMath.fitSize(CGSize(width: 400, height: 200), in: CGSize(width: 100, height: 100)),
            CGSize(width: 100, height: 50)
        )
        XCTAssertEqual(
            CropMath.fillSize(CGSize(width: 400, height: 200), covering: CGSize(width: 100, height: 100)),
            CGSize(width: 200, height: 100)
        )
        XCTAssertEqual(CropMath.fitSize(.zero, in: CGSize(width: 10, height: 10)), .zero)
    }

    /// TestWidgetMetrics checks phone sizes cover the real widget sizes on a 430-point screen.
    func testWidgetMetrics() {
        let screen = CGSize(width: 430, height: 932)
        let real: [Family: CGSize] = [
            .small: CGSize(width: 170, height: 170),
            .medium: CGSize(width: 364, height: 170),
            .large: CGSize(width: 364, height: 382),
        ]
        for (family, size) in real {
            let got = WidgetMetrics.pointSize(for: family, screen: screen, isPad: false)
            XCTAssertGreaterThanOrEqual(got.width, size.width, "\(family)")
            XCTAssertGreaterThanOrEqual(got.height, size.height, "\(family)")
            XCTAssertLessThan(got.width, size.width * 1.05, "\(family)")
        }
        let pixels = WidgetMetrics.pixelSize(for: .small, screen: screen, scale: 3, isPad: false)
        XCTAssertEqual(pixels, CGSize(width: 574, height: 574))
    }
}

final class DatesTests: XCTestCase {
    /// TestDayKey checks month and day formatting.
    func testDayKey() {
        XCTAssertEqual(OnThisDay.dayKey(date(2026, 6, 4, 23, 59), calendar: chicago()), "06-04")
    }

    /// TestIntervals checks earlier years and the February 29 rule.
    func testIntervals() {
        let calendar = chicago()
        let normal = OnThisDay.intervals(for: date(2026, 12, 17), yearsBack: 3, calendar: calendar)
        XCTAssertEqual(normal.map(\.start), [date(2025, 12, 17), date(2024, 12, 17), date(2023, 12, 17)])
        XCTAssertTrue(normal.allSatisfy { $0.duration == 86400 })
        let leap = OnThisDay.intervals(for: date(2028, 2, 29), yearsBack: 8, calendar: calendar)
        XCTAssertEqual(leap.map(\.start), [date(2024, 2, 29), date(2020, 2, 29)])
    }

    /// TestCaption checks each caption mode.
    func testCaption() {
        let locale = Locale(identifier: "en_US")
        let zone = TimeZone(identifier: "America/Chicago")!
        let taken = date(2019, 6, 4, 12)
        let tests: [(mode: CaptionMode, place: String?, want: String?)] = [
            (.off, "Austin, TX", nil), // Test 0: Off draws nothing.
            (.date, "Austin, TX", "Jun 4, 2019"), // Test 1: Date only.
            (.place, "Austin, TX", "Austin, TX"), // Test 2: Place only.
            (.both, "Austin, TX", "Jun 4, 2019 · Austin, TX"), // Test 3: Both, joined.
            (.place, nil, nil), // Test 4: No place known draws nothing.
            (.both, "", "Jun 4, 2019"), // Test 5: An empty place is skipped.
        ]
        for (testNum, test) in tests.enumerated() {
            let got = CaptionText.text(mode: test.mode, date: taken, place: test.place, locale: locale, timeZone: zone)
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
    }
}

final class SpecAndLinkTests: XCTestCase {
    /// Spec builds a spec with one changed field.
    private func spec(caption: CaptionMode = .off, family: Family = .small) -> PoolSpec {
        var look = Look.standard
        look.caption = caption
        return PoolSpec(
            source: Source(kind: .library, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: .shuffle, rotation: .interval(minutes: 60), look: look, shape: family.shape
        )
    }

    /// TestKey checks which changes make a new pool.
    func testKey() {
        XCTAssertEqual(spec().key, spec().key)
        XCTAssertEqual(spec().key.count, 16)
        XCTAssertEqual(spec(caption: .date).key, spec().key)
        XCTAssertEqual(spec(caption: .both).key, spec(caption: .place).key)
        XCTAssertNotEqual(spec(caption: .place).key, spec().key)
        XCTAssertNotEqual(spec(family: .medium).key, spec().key)
        XCTAssertEqual(spec(family: .large).key, spec().key)
        XCTAssertEqual(spec(family: .extraLarge).key, spec(family: .medium).key)
    }

    /// TestLinks checks photo links survive identifiers with slashes.
    func testLinks() {
        let url = Links.photo(poolKey: "abc123", assetID: "9F2C-11/L0/001", start: 0)
        XCTAssertEqual(Links.parse(url), .photo(poolKey: "abc123", assetID: "9F2C-11/L0/001", start: 0))
        XCTAssertEqual(Links.parse(Links.setup), .setup)
        XCTAssertEqual(Links.parse(Links.prepare(poolKey: "abc123")), .prepare(poolKey: "abc123"))
        XCTAssertNil(Links.parse(URL(string: "https://example.com")!))
    }

    /// TestRotationChoice checks the editor's choices map to rotations.
    func testRotationChoice() {
        let calendar = chicago()
        XCTAssertEqual(RotationChoice.quarterHour.rotation(dailyTime: nil, calendar: calendar), .interval(minutes: 15))
        XCTAssertEqual(RotationChoice.daily.rotation(dailyTime: nil, calendar: calendar), .daily(hour: 7, minute: 0))
        XCTAssertEqual(
            RotationChoice.daily.rotation(dailyTime: date(2026, 1, 1, 21, 45), calendar: calendar),
            .daily(hour: 21, minute: 45)
        )
        XCTAssertEqual(RotationChoice.manual.rotation(dailyTime: nil, calendar: calendar), .manual)
    }
}

final class EditorChoiceTests: XCTestCase {
    /// TestEmptyListsOfferPlaceholder checks that an empty saved list still offers one choice.
    func testEmptyListsOfferPlaceholder() {
        XCTAssertEqual(AlbumQuery.choices([]).map(\.id), [placeholderID])
        XCTAssertEqual(PhotoSetQuery.choices([]).map(\.id), [placeholderID])
        XCTAssertEqual(PresetQuery.choices([]).map(\.id), [placeholderID])
    }

    /// TestSavedListsHidePlaceholder checks that saved items replace the placeholder.
    func testSavedListsHidePlaceholder() {
        let set = PhotoSet(id: UUID(), name: "Trips", items: [])
        XCTAssertEqual(PhotoSetQuery.choices([set]).map(\.name), ["Trips"])
        let album = AlbumRef(id: "a1", title: "Favorites", isSmart: true)
        XCTAssertEqual(AlbumQuery.choices([album]).map(\.title), ["Favorites"])
        let preset = Preset(id: UUID(), name: "Gallery", look: Look(fill: .fill, mat: .white, filter: .original, caption: .off))
        XCTAssertEqual(PresetQuery.choices([preset]).map(\.name), ["Gallery"])
    }

    /// TestPlaceholderResolvesToGuidance checks that a chosen placeholder tells the owner what to do.
    func testPlaceholderResolvesToGuidance() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let tests: [(source: SourceKind, want: Resolution)] = [
            (.handPicked, .incomplete("Make a set in Matboard, then edit the widget to choose it.")), // Test 0: Set.
            (.album, .incomplete("Open Matboard, then edit the widget to choose an album.")), // Test 1: Album.
        ]
        for (testNum, test) in tests.enumerated() {
            let intent = PhotoWidgetIntent()
            intent.source = test.source
            intent.photoSet = PhotoSetEntity.placeholder
            intent.album = AlbumEntity.placeholder
            let got = intent.resolve(family: .small, store: store, calendar: .current)
            XCTAssertEqual(got, test.want, "test \(testNum)")
        }
    }
}

final class CurrentPhotoTests: XCTestCase {
    /// TestSeatAndOffset checks a widget's photo comes from the time, the Next taps, and its own seat.
    func testSeatAndOffset() {
        let items = (0..<7).map { PoolItem(assetID: "a\($0)", file: "f\($0).jpg", date: nil, place: nil, dayKey: nil, stamp: "", bytes: 0) }
        let tests: [(start: Int, offset: Int, hours: Double, want: String)] = [
            (0, 0, 0, "a0"), // Test 0: The first photo when the pool is made.
            (0, 0, 9, "a2"), // Test 1: Nine hours on, into the second pass.
            (0, 3, 0, "a3"), // Test 2: Three Next taps.
            (4_321, 0, 0, "a5"), // Test 3: A widget with a seat.
            (4_321, 1, 2, "a1"), // Test 4: A seat, a tap, and two hours.
            (99, 0, 1, "a1"), // Test 5: A widget without a seat.
        ]
        let at = Date(timeIntervalSince1970: 3600 * 11)
        let spec = PoolSpec(
            source: Source(kind: .library, collectionID: ""),
            filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
            order: .newestFirst, rotation: .interval(minutes: 60), look: .standard, shape: .square
        )
        let manifest = PoolManifest(
            key: spec.key, spec: spec, createdAt: at, startSlot: 11, items: items, seats: [4_321: 5]
        )
        for (testNum, test) in tests.enumerated() {
            let got = CurrentPhoto.item(
                manifest, start: test.start, offset: test.offset, now: at.addingTimeInterval(test.hours * 3600),
                calendar: chicago()
            )
            XCTAssertEqual(got?.assetID, test.want, "test \(testNum)")
        }
    }

    /// TestOnThisDayUsesToday checks On This Day picks from the day's photos when it has any.
    func testOnThisDayUsesToday() {
        let calendar = chicago()
        let at = date(2026, 12, 18, 10)
        let items = [
            PoolItem(assetID: "old", file: "a.jpg", date: nil, place: nil, dayKey: "12-17", stamp: "", bytes: 0),
            PoolItem(assetID: "today", file: "b.jpg", date: nil, place: nil, dayKey: "12-18", stamp: "", bytes: 0),
        ]
        let manifest = PoolManifest(
            key: "k",
            spec: PoolSpec(
                source: Source(kind: .onThisDay, collectionID: ""),
                filter: SourceFilter(includeLivePhotos: true, skipScreenshots: true, orientation: .all),
                order: .newestFirst, rotation: .daily(hour: 7, minute: 0), look: .standard, shape: .square
            ),
            createdAt: at, startSlot: 0, items: items
        )
        XCTAssertEqual(CurrentPhoto.items(manifest, on: at, calendar: calendar).map(\.assetID), ["today"])
        let none = date(2026, 6, 1)
        XCTAssertEqual(CurrentPhoto.items(manifest, on: none, calendar: calendar).count, 2)
        var library = manifest
        library.spec.source.kind = .library
        XCTAssertEqual(CurrentPhoto.items(library, on: at, calendar: calendar).count, 2)
    }
}

final class SetMergeTests: XCTestCase {
    /// TestApply checks keeps, adds, removals, and focus points across a pick.
    func testApply() {
        let focus = FocusPoint(x: 0.2, y: 0.8)
        let items = [SetItem(assetID: "a", focus: focus), SetItem(assetID: "b", focus: nil), SetItem(assetID: "c", focus: nil)]
        let tests: [(chosen: [String], wantIDs: [String], wantRemoved: [String])] = [
            (["a", "b", "c"], ["a", "b", "c"], []), // Test 0: Nothing changed.
            (["a", "b", "c", "d"], ["a", "b", "c", "d"], []), // Test 1: One added at the end.
            (["c", "a"], ["a", "c"], ["b"]), // Test 2: One removed, kept order stays.
            ([], [], ["a", "b", "c"]), // Test 3: Everything removed.
            (["d", "d", "a"], ["a", "d"], ["b", "c"]), // Test 4: A repeated pick is added once.
        ]
        for (testNum, test) in tests.enumerated() {
            let got = SetMerge.apply(items, chosen: test.chosen)
            XCTAssertEqual(got.items.map(\.assetID), test.wantIDs, "test \(testNum)")
            XCTAssertEqual(got.removed.map(\.assetID), test.wantRemoved, "test \(testNum)")
        }
        XCTAssertEqual(SetMerge.apply(items, chosen: ["a"]).items.first?.focus, focus)
        XCTAssertEqual(SetMerge.apply(items, chosen: ["b"]).removed.first?.focus, focus)
    }
}
