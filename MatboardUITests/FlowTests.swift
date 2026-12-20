import XCTest

/// FlowTests drive the app the way a person would: grant photo access, build a set, and look
/// at each screen. Screenshots are attached to the result for review.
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

    /// TapContinue taps the Continue button on the card on screen, since nearby cards have one too.
    private func tapContinue(_ app: XCUIApplication) {
        let visible = app.buttons.matching(identifier: "Continue").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(visible, "no Continue button on screen")
        visible?.tap()
    }

    /// TestFirstRunAndSet walks the first-run cards, grants access, then makes a two-photo set.
    func testFirstRunAndSet() {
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

        app.tabBars.buttons["Sets"].tap()
        snap(app, "6-sets-empty")
        app.buttons["New set"].tap()
        app.textFields.firstMatch.tap()
        dismissKeyboardTip(app)
        app.textFields.firstMatch.typeText("Trips\n")
        app.buttons["Add photos"].tap()
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 5))
        app.buttons["Photo 1"].tap()
        app.buttons["Photo 2"].tap()
        XCTAssertTrue(app.navigationBars["2 selected"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Trips"].waitForExistence(timeout: 5))
        snap(app, "7-sets")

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
}
