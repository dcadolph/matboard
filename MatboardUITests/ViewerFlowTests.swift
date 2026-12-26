import XCTest

/// ViewerFlowTests open a widget's photo full screen when the full photo is slow, does not come, or is gone.
final class ViewerFlowTests: UITestCase {
    /// CloudLine is the line for a full photo that has not come.
    private let cloudLine = "Matboard couldn't get the full photo from iCloud. Check your internet connection."

    /// OpenPhoto grants access, then opens a photo full screen as if tapped on a widget.
    private func openPhoto(_ arguments: String...) -> XCUIApplication {
        open().terminate()
        let app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES", TestSwitch.openPhoto] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Next photo"].waitForExistence(timeout: 20), "no photo opened")
        return app
    }

    /// OpenGone starts the app from a widget's link to a photo that is not there.
    private func openGone(_ app: XCUIApplication) throws {
        app.launchArguments.removeAll { $0 == TestSwitch.openPhoto }
        app.open(try XCTUnwrap(URL(string: "matboard://photo?pool=none&asset=gone")))
    }

    /// Swipe drags across the photo by a part of the screen.
    private func swipe(_ app: XCUIApplication, _ dx: CGFloat, _ dy: CGFloat) {
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6 + dx, dy: 0.4 + dy))
        middle.press(forDuration: 0.05, thenDragTo: end)
    }

    /// TestSlowPhoto checks Share waits in its place, dimmed, for a slow photo, that a line comes and goes, that
    /// a tap and a swipe both go on to the next photo, and that no button moves, also for a photo not in Photos.
    func testSlowPhoto() {
        let app = openPhoto(TestSwitch.slowPhotos)
        let share = app.buttons["Share"], next = app.buttons["Next photo"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertFalse(share.isEnabled, "Share works before there is a photo")
        for name in ["Close", "Share", "Next photo"] {
            let frame = app.buttons[name].frame
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44, name)
        }
        let places = [share.frame, next.frame]
        snap(app, "viewer-prepared")
        XCTAssertTrue(app.staticTexts[cloudLine].waitForExistence(timeout: 10), "nothing says the photo is slow")
        XCTAssertEqual([share.frame, next.frame], places, "the line moved the buttons")
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 20), "the photo never came")
        XCTAssertFalse(app.staticTexts[cloudLine].exists, "the line stayed")
        XCTAssertEqual([share.frame, next.frame], places, "the photo moved the buttons")
        snap(app, "viewer-full")

        next.tap()
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: false, timeout: 3), "Next did not go on")
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 25))
        // Only Matboard has the second photo, which is mostly white.
        let heart = app.buttons["Add to Favorites"]
        XCTAssertTrue(heart.exists, "the heart left its place")
        XCTAssertFalse(heart.isEnabled, "a photo that is not in Photos can be a favorite")
        XCTAssertEqual([share.frame, next.frame], places, "the photo only Matboard has moved the buttons")
        snap(app, "viewer-light")
        swipe(app, -0.4, 0)
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: false, timeout: 3), "a swipe left did not go on")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Favorites'")).firstMatch.isEnabled)
        XCTAssertEqual([share.frame, next.frame], places, "the photo in Photos moved the buttons")
        swipe(app, 0, 0.4)
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5), "a swipe down did not close")
        XCTAssertTrue(next.waitForNonExistence(timeout: 5))
    }

    /// TestNoPhoto checks the widget's picture stays with a line when the full photo does not come, and that a
    /// photo that is gone says so with nothing left loading.
    func testNoPhoto() throws {
        let app = openPhoto(TestSwitch.failPhotos)
        XCTAssertTrue(app.staticTexts[cloudLine].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Share"].isEnabled)
        snap(app, "viewer-no-full")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))

        try openGone(app)
        let gone = "Matboard can't open this photo. It may have been deleted, or it isn't shared with Matboard."
        XCTAssertTrue(app.staticTexts[gone].waitForExistence(timeout: 10), "nothing says the photo is gone")
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "still loading")
        XCTAssertFalse(app.buttons["Next photo"].isEnabled)
        XCTAssertFalse(app.buttons["Add to Favorites"].isEnabled, "a photo that is gone can be a favorite")
        snap(app, "viewer-gone")
    }

    /// TestLargeWords takes pictures of both sentences at the largest text size, where the buttons must stay on
    /// the screen.
    func testLargeWords() throws {
        let app = openPhoto(
            TestSwitch.failPhotos, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        )
        XCTAssertTrue(app.staticTexts[cloudLine].waitForExistence(timeout: 10))
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(app.staticTexts[cloudLine].frame), "the line runs off the screen")
        XCTAssertTrue(app.buttons["Close"].isHittable && app.buttons["Next photo"].isHittable)
        snap(app, "viewer-no-full-large")
        try openGone(app)
        let gone = keptLine(app, "Matboard can't open this photo.")
        XCTAssertTrue(gone.waitForExistence(timeout: 10))
        XCTAssertTrue(screen.contains(gone.frame), "the sentence runs off the screen")
        XCTAssertTrue(app.buttons["Close"].isHittable)
        snap(app, "viewer-gone-large")
    }

    /// TestFocusPhoto checks the focus point screen says when its photo does not come, and offers another try.
    func testFocusPhoto() {
        let app = open(TestSwitch.resetSets, TestSwitch.failPhotos)
        startSet(app, "Focus") { Array($0.prefix(1)) }
        // The photo has no name yet, and its row is as wide as the screen.
        let row = app.images.allElementsBoundByIndex.last { $0.isHittable && $0.frame.width > 60 }
        XCTAssertNotNil(row, "no photo in the set")
        row?.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Focus point"].waitForExistence(timeout: 5))
        let words = "Matboard couldn't load this photo. Check your internet connection and try again."
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 10), "nothing says the photo did not load")
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "still loading")
        snapBoth(app, "focus-no-photo")
        app.buttons["Try Again"].tap()
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 10))
    }
}
