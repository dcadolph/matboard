import XCTest

/// FlowTests drive the app the way a person would: grant photo access, look at each screen, and
/// build a set. Screenshots are attached to the result for review.
final class FlowTests: XCTestCase {
    /// Snap attaches a screenshot of the app under name.
    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// AllowPhotos taps the system prompt's full-access button, wherever the system hosts it.
    private func allowPhotos(_ app: XCUIApplication) {
        let full = NSPredicate(format: "label CONTAINS[c] 'Full Access' OR label CONTAINS[c] 'All Photos'")
        let hosts = [
            app,
            XCUIApplication(bundleIdentifier: "com.apple.springboard"),
            XCUIApplication(bundleIdentifier: "com.apple.PhotosUIPrivate.PhotosPosterProvider"),
        ]
        for _ in 0..<8 {
            for host in hosts {
                let button = host.buttons.matching(full).firstMatch
                if button.exists {
                    button.tap()
                    return
                }
            }
            sleep(1)
        }
    }

    /// DismissKeyboardTip closes the one-time keyboard tip that covers the screen on a fresh device.
    private func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) {
            tip.tap()
        }
    }

    /// TapCenter taps the middle of element. Apple's photo picker runs in another process, so
    /// its cells never report themselves hittable.
    private func tapCenter(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// PickerCells returns the photo cells in Apple's picker, leaving out larger photos behind it.
    private func pickerCells(_ app: XCUIApplication) -> [XCUIElement] {
        app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).allElementsBoundByIndex
            .filter { $0.frame.width < 200 && $0.frame.minY > 100 }
    }

    /// WaitForPickerCells waits up to ten seconds for Apple's picker to show at least two photos.
    private func waitForPickerCells(_ app: XCUIApplication) -> [XCUIElement] {
        for _ in 0..<20 {
            let cells = pickerCells(app)
            if cells.count >= 2 { return cells }
            usleep(500_000)
        }
        XCTFail("the photo picker showed no photos")
        return []
    }

    /// TapContinue taps the Continue button on the card on screen, since nearby cards have one too.
    private func tapContinue(_ app: XCUIApplication) {
        let visible = app.buttons.matching(identifier: "Continue").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(visible, "no Continue button on screen")
        visible?.tap()
    }

    /// KeptLine finds the line under the Keep switch that starts with text.
    private func keptLine(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// FlipKeep scrolls to the Keep switch and taps the switch itself, not its label.
    private func flipKeep(_ app: XCUIApplication) {
        let keep = app.switches.firstMatch
        for _ in 0..<4 where !keep.isHittable { app.swipeUp() }
        XCTAssertTrue(keep.waitForExistence(timeout: 3))
        keep.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    /// CheckKeepOff turns Keep off in the saved set and checks that a swipe down and Save both ask
    /// first, and that Cancel leaves the copies in place.
    private func checkKeepOff(_ app: XCUIApplication) {
        app.staticTexts["Trips"].tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForExistence(timeout: 5))
        flipKeep(app)
        let bar = app.navigationBars["Trips"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.1, thenDragTo: bar.withOffset(CGVector(dx: 0, dy: 600)))
        XCTAssertTrue(app.alerts["Discard changes?"].waitForExistence(timeout: 5))
        snap(app, "7b-discard")
        app.alerts.buttons["Keep Editing"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.alerts["Remove 2 kept copies?"].waitForExistence(timeout: 5))
        snap(app, "7c-remove-copies")
        app.alerts.buttons["Cancel"].tap()
        app.navigationBars["Trips"].buttons["Cancel"].tap()
        app.staticTexts["Trips"].tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !app.switches.firstMatch.isHittable { app.swipeUp() }
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 5))
        app.navigationBars["Trips"].buttons["Cancel"].tap()
    }

    /// CheckStorage opens Storage from the line on the Widgets tab, and the Kept set from there.
    private func checkStorage(_ app: XCUIApplication) {
        app.tabBars.buttons["Widgets"].tap()
        let line = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Matboard is using'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(line.frame.height, 44)
        line.tap()
        XCTAssertTrue(app.navigationBars["Storage"].waitForExistence(timeout: 5))
        snap(app, "7d-storage")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Trips'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Trips"].waitForExistence(timeout: 5))
        app.navigationBars["Trips"].buttons["Cancel"].tap()
        app.navigationBars["Storage"].buttons.firstMatch.tap()
    }

    /// TestFirstRun walks the first-run cards, grants access, and looks at the tabs. On a fresh
    /// simulator it runs before TestKeptSet, which needs the access.
    func testFirstRun() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-first-run"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your photos, framed."].waitForExistence(timeout: 10))
        snap(app, "1-card-welcome")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Choose your photos."].waitForExistence(timeout: 3))
        snap(app, "2-card-access")
        let allow = app.buttons["Allow Photos"]
        if allow.exists {
            allow.tap()
            allowPhotos(app)
        }
        XCTAssertTrue(app.staticTexts["All set"].waitForExistence(timeout: 8))
        snap(app, "2b-card-access-answered")
        tapContinue(app)
        XCTAssertTrue(app.staticTexts["Add a widget."].waitForExistence(timeout: 3))
        sleep(2)
        snap(app, "3-card-add-widget")
        tapContinue(app)
        XCTAssertTrue(app.staticTexts["Make it yours."].waitForExistence(timeout: 3))
        snap(app, "4-card-make-it-yours")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Choose photos"].exists)
        sleep(3)
        snap(app, "5-widgets")

        app.buttons["Help"].tap()
        app.buttons["Adding a widget"].tap()
        XCTAssertTrue(app.staticTexts["Add a widget."].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Presets"].tap()
        snap(app, "8-presets-empty")
        app.buttons["New preset"].tap()
        app.buttons["Cancel"].tap()

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Your photos, framed."].exists)
    }

    /// TestKeptSet makes a two-photo set, keeps it, and checks what asks before copies go.
    func testKeptSet() {
        let app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES", "--reset-sets"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Sets"].tap()
        snap(app, "6-sets-empty")
        app.buttons["New set"].tap()
        app.textFields.firstMatch.tap()
        dismissKeyboardTip(app)
        app.textFields.firstMatch.typeText("Trips\n")
        XCTAssertTrue(app.staticTexts["To show a whole album that keeps up with changes, choose Album as the widget's source."].exists)
        app.buttons["Add photos"].tap()
        let cells = waitForPickerCells(app)
        snap(app, "6b-apple-picker")
        XCTAssertGreaterThanOrEqual(cells.count, 2)
        let firstLabel = cells[0].label
        tapCenter(cells[0])
        tapCenter(cells[1])
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["2 photos"].waitForExistence(timeout: 5))
        app.buttons["Add photos"].tap()
        let again = waitForPickerCells(app).first { $0.label == firstLabel }
        XCTAssertNotNil(again, "picked photo not found again")
        if let again { tapCenter(again) }
        XCTAssertTrue(app.buttons["Collections"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Removed 1 photo"].waitForExistence(timeout: 5))
        snap(app, "6c-undo-banner")
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["2 photos"].waitForExistence(timeout: 3))
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        snap(app, "6d-kept")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Trips"].waitForExistence(timeout: 5))
        snap(app, "7-sets")
        checkKeepOff(app)
        checkStorage(app)
    }
}
