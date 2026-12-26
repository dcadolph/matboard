import XCTest

/// CardFlowTests check that every first-run card can be read and left at any text size. Run them on the
/// smallest iPhone as well.
final class CardFlowTests: UITestCase {
    /// Check looks at the card on screen: its button is whole and can be touched before any scrolling, and
    /// scrolling brings the last of its text above the button.
    private func check(_ app: XCUIApplication, _ title: String, ends: String, button: String, name: String) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 20), "no card \(title)")
        sleep(1)
        snap(app, name)
        let found = app.buttons.matching(identifier: button).allElementsBoundByIndex.first { $0.isHittable }
            ?? askButton(app)
        guard let found else { return XCTFail("no \(button) button can be touched on \(name)") }
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(found.frame), "\(button) runs off the screen on \(name)")
        XCTAssertGreaterThanOrEqual(found.frame.height, 44, name)

        let text = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ends)).firstMatch
        XCTAssertTrue(text.exists, "no text on \(name)")
        for _ in 0..<8 where text.frame.maxY > found.frame.minY { app.swipeUp() }
        XCTAssertLessThanOrEqual(text.frame.maxY, found.frame.minY, "the text of \(name) cannot be read to its end")
        XCTAssertTrue(found.isHittable, "\(button) scrolled away on \(name)")
        snap(app, "\(name)-end")
    }

    /// Walk goes through every card at one text size.
    private func walk(_ size: String, _ arguments: [String]) {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["--reset-first-run"] + arguments
        app.launch()
        check(app, "Your photos, framed.", ends: "never uploads your photos.", button: "Continue", name: "\(size)-1")
        tapContinue(app)
        check(app, "Choose your photos.", ends: "will ask you next.", button: "Continue", name: "\(size)-2")
        askButton(app)?.tap()
        // The prompt is slow to draw on a new simulator.
        XCTAssertTrue(allowPhotos(seconds: 40), "no prompt")
        let answer = app.staticTexts["All set"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        sleep(2)
        snap(app, "\(size)-2-answered")
        XCTAssertTrue(answer.isHittable, "the answer is off the screen at \(size)")
        tapContinue(app)
        check(app, "Add a widget.", ends: "nothing else to set up.", button: "Continue", name: "\(size)-3")
        tapContinue(app)
        check(app, "Make it yours.", ends: "if you want that.", button: "Done", name: "\(size)-4")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))
        app.terminate()
    }

    /// TestCards walks the cards at the normal text size.
    func testCards() { walk("normal", []) }

    /// TestCardsLarge walks them at the largest.
    func testCardsLarge() {
        walk("largest", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
}
