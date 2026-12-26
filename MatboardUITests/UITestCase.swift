import XCTest

/// UITestCase holds the steps the UI walks share.
class UITestCase: XCTestCase {
    /// Springboard is the Home Screen, which also shows system prompts.
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
        // An earlier walk may have left access limited or denied.
        XCUIApplication().resetAuthorizationStatus(for: .photos)
    }

    /// Snap attaches a screenshot of the app under name.
    func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// SnapBoth takes a screenshot in light and in dark.
    func snapBoth(_ app: XCUIApplication, _ name: String) {
        for (mode, label) in [(XCUIDevice.Appearance.dark, "dark"), (.light, "light")] {
            XCUIDevice.shared.appearance = mode
            var tries = 0
            while isDark(app) != (mode == .dark), tries < 20 {
                usleep(500_000)
                tries += 1
            }
            XCTAssertEqual(isDark(app), mode == .dark, "the screen never turned \(label)")
            snap(app, "\(name)-\(label)")
        }
    }

    /// IsDark reports whether the screen as a whole is darker than middle gray.
    private func isDark(_ app: XCUIApplication) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 1)
        guard let image = app.screenshot().image.cgImage,
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0] < 128
    }

    /// AllowPhotos taps the system question's full-access button, and reports whether it was there
    /// within the given number of seconds.
    @discardableResult
    func allowPhotos(seconds: TimeInterval = 10) -> Bool {
        let button = springboard.buttons["Allow Full Access"]
        guard button.waitForExistence(timeout: seconds) else { return false }
        button.tap()
        return true
    }

    /// AskButton returns the button on screen that shows the photo prompt. The Widgets tab behind a card or
    /// an editor has one too.
    func askButton(_ app: XCUIApplication) -> XCUIElement? {
        app.buttons.matching(identifier: "photo-access").allElementsBoundByIndex.first { $0.isHittable }
    }

    /// DismissKeyboardTip closes the one-time keyboard tip that covers the screen on a fresh device.
    func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.buttons.matching(
            NSPredicate(format: "label == 'Continue' AND identifier != 'photo-access'")
        ).firstMatch
        if tip.waitForExistence(timeout: 2) {
            tip.tap()
        }
    }

    /// TapCenter taps the middle of element. Apple's photo picker runs in another process, so
    /// its cells never report themselves hittable.
    func tapCenter(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// PickerCells returns the photo cells in Apple's picker, leaving out larger photos behind it.
    func pickerCells(_ app: XCUIApplication) -> [XCUIElement] {
        app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).allElementsBoundByIndex
            .filter { $0.frame.width < 200 && $0.frame.minY > 100 }
    }

    /// WaitForPickerCells waits up to 40 seconds for Apple's picker to show at least two photos.
    func waitForPickerCells(_ app: XCUIApplication) -> [XCUIElement] {
        for _ in 0..<80 {
            let cells = pickerCells(app)
            if cells.count >= 2 { return cells }
            usleep(500_000)
        }
        XCTFail("the photo picker showed no photos")
        return []
    }

    /// TapContinue taps the Continue button on the card on screen, since nearby cards have one too.
    func tapContinue(_ app: XCUIApplication) {
        let visible = app.buttons.matching(identifier: "Continue").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(visible, "no Continue button on screen")
        visible?.tap()
    }

    /// Reach scrolls down until element can be touched. At the largest text size little fits on a
    /// screen.
    func reach(_ app: XCUIApplication, _ element: XCUIElement) {
        _ = element.waitForExistence(timeout: 2)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    /// KeptLine finds the line under the Keep switch that starts with text.
    func keptLine(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// FlipKeep scrolls to the Keep switch and taps the switch itself, not its label.
    func flipKeep(_ app: XCUIApplication) {
        let keep = app.switches.firstMatch
        for _ in 0..<4 where !keep.isHittable { app.swipeUp() }
        XCTAssertTrue(keep.waitForExistence(timeout: 3))
        keep.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    /// Open launches the app past the first-run cards, with any extra launch arguments.
    func open(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES"] + arguments
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 20))
        if app.buttons["photo-access"].waitForExistence(timeout: 2) {
            app.buttons["photo-access"].tap()
            allowPhotos()
            XCTAssertTrue(app.buttons["photo-access"].waitForNonExistence(timeout: 10), "no photo access")
        }
        return app
    }

    /// StartSet opens a new set with a name and picks the photos that choose returns. The editor
    /// stays open.
    func startSet(_ app: XCUIApplication, _ name: String, choose: ([XCUIElement]) -> [XCUIElement]) {
        app.tabBars.buttons["Sets"].tap()
        app.buttons["New set"].tap()
        reach(app, app.textFields.firstMatch)
        app.textFields.firstMatch.tap()
        dismissKeyboardTip(app)
        app.textFields.firstMatch.typeText(name + "\n")
        reach(app, app.buttons["Add photos"])
        app.buttons["Add photos"].tap()
        let chosen = choose(waitForPickerCells(app))
        XCTAssertFalse(chosen.isEmpty, "no photo to choose")
        chosen.forEach(tapCenter)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
    }
}
