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

    /// TestFirstRunAndSet grants access, then makes a two-photo set with a focus point.
    func testFirstRunAndSet() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.navigationBars["Matboard"].waitForExistence(timeout: 10))
        snap(app, "1-first-run")
        let choose = app.buttons["Choose photos"]
        if choose.exists {
            choose.tap()
            allowPhotos(app)
        }
        XCTAssertFalse(app.buttons["Choose photos"].waitForExistence(timeout: 2))
        snap(app, "2-home")

        app.buttons["New set"].tap()
        snap(app, "3-new-set")
        app.textFields.firstMatch.tap()
        dismissKeyboardTip(app)
        app.textFields.firstMatch.typeText("Trips\n")
        app.buttons["Add photos"].tap()
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 5))
        app.buttons["Photo 1"].tap()
        app.buttons["Photo 2"].tap()
        snap(app, "4-picker")
        XCTAssertTrue(app.navigationBars["2 selected"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        snap(app, "5-set")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Trips"].waitForExistence(timeout: 5))

        app.buttons["New preset"].tap()
        snap(app, "6-preset")
        app.buttons["Cancel"].tap()
        snap(app, "7-home-after")
    }
}
