import XCTest

/// AccessFlowTests walk through the app while it may not see any photos.
final class AccessFlowTests: UITestCase {
    /// Settings is the Settings app.
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")

    /// Launch opens the app past the first-run cards and leaves photo access alone.
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES"] + arguments
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 20))
        return app
    }

    /// Deny taps the access card's button and answers no.
    private func deny(_ app: XCUIApplication) {
        app.buttons["photo-access"].tap()
        // XCTest answers a prompt that interrupts it with no, so the answer may already be in.
        let button = springboard.buttons["Don’t Allow"]
        if button.waitForExistence(timeout: 5) { button.tap() }
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout: 10))
    }

    /// DontAllow answers the system prompt with no.
    private func dontAllow() {
        let button = springboard.buttons["Don’t Allow"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no prompt")
        button.tap()
    }

    /// CheckNoPrompt fails when the system prompt is on screen within a few seconds.
    private func checkNoPrompt(_ moment: String) {
        XCTAssertFalse(springboard.buttons["Don’t Allow"].waitForExistence(timeout: 4), "a prompt \(moment)")
    }

    /// FindKeep scrolls the editor until the Keep switch can be touched.
    private func findKeep(_ app: XCUIApplication) -> XCUIElement {
        let keep = app.switches.firstMatch
        reach(app, keep)
        XCTAssertTrue(keep.exists)
        return keep
    }

    /// AllowInSettings gives Matboard full access the way a person would.
    private func allowInSettings() {
        settings.launch()
        let privacy = settings.buttons["com.apple.settings.privacyAndSecurity"]
        for _ in 0..<4 where !privacy.isHittable { settings.swipeUp() }
        tapCenter(privacy)
        let photos = settings.buttons["PHOTOS"]
        for _ in 0..<4 where !photos.isHittable { settings.swipeUp() }
        tapCenter(photos)
        let matboard = settings.staticTexts["Matboard"].firstMatch
        XCTAssertTrue(matboard.waitForExistence(timeout: 5))
        tapCenter(matboard)
        let full = settings.staticTexts["Full Access"].firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        tapCenter(full)
        XCTAssertTrue(allowPhotos(), "no question about full access")
        sleep(2)
    }

    /// TestNeverAsked checks no prompt shows by itself, and that Continue in the editor fills it
    /// in place.
    func testNeverAsked() {
        let app = launch(TestSwitch.resetSets)
        checkNoPrompt("at launch")
        XCTAssertTrue(app.buttons["photo-access"].exists)
        app.swipeDown()
        checkNoPrompt("on pull to refresh")
        app.tabBars.buttons["Presets"].tap()
        XCUIDevice.shared.press(.home)
        checkNoPrompt("in the background")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        sleep(2)
        startSet(app, "Later") { Array($0.prefix(2)) }
        checkNoPrompt("in a new set")
        XCTAssertTrue(app.staticTexts["2 photos picked. Matboard can't show them yet."].waitForExistence(timeout: 5))
        snap(app, "never-asked")
        let ask = askButton(app)
        XCTAssertEqual(ask?.label, "Continue")
        ask?.tap()
        XCTAssertTrue(allowPhotos(), "no prompt")
        XCTAssertTrue(app.buttons["photo-access"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["2 photos"].exists)
        XCTAssertFalse(keptLine(app, "2 photos picked").exists)
        snap(app, "just-allowed")
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
    }

    /// TestSkipCards checks skipping the first-run cards shows no prompt.
    func testSkipCards() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-first-run"]
        app.launch()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 20))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["photo-access"].waitForExistence(timeout: 5))
        checkNoPrompt("after Skip")
    }

    /// OpenCards launches the app on the first-run cards.
    private func openCards() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-first-run"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your photos, framed."].waitForExistence(timeout: 20))
        return app
    }

    /// Shows checks which card is in the middle of the screen.
    private func shows(_ app: XCUIApplication, _ title: String, _ moment: String) {
        let text = app.staticTexts[title]
        XCTAssertTrue(text.waitForExistence(timeout: 20) && text.isHittable, "\(title) is not on screen \(moment)")
    }

    /// TestPhotoCard checks nobody swipes past the photo card before an answer, that quitting there brings the
    /// cards back, and that both answers stay on the card and open the way on.
    func testPhotoCard() {
        var app = openCards()
        app.swipeLeft()
        shows(app, "Choose your photos.", "after a swipe")
        for _ in 0..<2 { app.swipeLeft() }
        shows(app, "Choose your photos.", "after a swipe with no answer")
        XCTAssertFalse(app.staticTexts["Add a widget."].exists, "VoiceOver can reach a later card")
        snap(app, "photo-card-no-answer")
        app.swipeRight()
        shows(app, "Your photos, framed.", "after a swipe back")
        app.terminate()

        app = XCUIApplication()
        app.launchArguments = []
        app.launch()
        shows(app, "Your photos, framed.", "after quitting on the photo card")
        app.swipeLeft()
        askButton(app)?.tap()
        dontAllow()
        XCTAssertTrue(app.staticTexts["You can turn on photo access later in Settings."].waitForExistence(timeout: 8))
        shows(app, "Choose your photos.", "after Don't Allow")
        snap(app, "photo-card-refused")
        app.swipeLeft()
        shows(app, "Add a widget.", "after a swipe once refused")
        app.swipeRight()
        shows(app, "Choose your photos.", "after a swipe back once refused")
        tapContinue(app)
        shows(app, "Add a widget.", "after Continue once refused")
        app.terminate()

        app.resetAuthorizationStatus(for: .photos)
        app = openCards()
        app.swipeLeft()
        askButton(app)?.tap()
        XCTAssertTrue(allowPhotos(), "no prompt")
        XCTAssertTrue(app.staticTexts["All set"].waitForExistence(timeout: 8))
        shows(app, "Choose your photos.", "after Allow")
        app.swipeLeft()
        shows(app, "Add a widget.", "after a swipe once allowed")
    }

    /// TestShowMeAgain checks the cards opened from the Widgets tab have no photo card while Photos was never
    /// asked.
    func testShowMeAgain() {
        let app = launch(TestSwitch.noWidgets)
        let again = app.buttons["Show me again"]
        reach(app, again)
        again.tap()
        shows(app, "Add a widget.", "after Show me again")
        app.swipeRight()
        shows(app, "Your photos, framed.", "before Add a widget")
        tapContinue(app)
        shows(app, "Add a widget.", "after Continue")
        tapContinue(app)
        shows(app, "Make it yours.", "after Continue")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))
        checkNoPrompt("after the cards")
    }

    /// TestKeepRefused checks the Keep switch asks for access, and stays off and dimmed after a no.
    func testKeepRefused() {
        let app = launch(TestSwitch.resetSets)
        startSet(app, "Refused") { Array($0.prefix(1)) }
        flipKeep(app)
        dontAllow()
        let keep = findKeep(app)
        XCTAssertTrue(keep.wait(for: \.isEnabled, toEqual: false, timeout: 10))
        XCTAssertEqual(keep.value as? String, "0")
        XCTAssertTrue(keep.label.contains("Needs photo access."), keep.label)
        snap(app, "keep-refused")
    }

    /// TestDeniedNewSet makes a set without access, which says why nothing shows, saves it whole, and
    /// reads the same at the largest text size. Apple's picker covers its photos at that size, so the
    /// picking comes first.
    func testDeniedNewSet() {
        var app = launch(TestSwitch.resetSets)
        deny(app)
        startSet(app, "Denied") { Array($0.prefix(3)) }
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Denied"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Needs photo access"].exists)
        snap(app, "denied-sets")
        app.terminate()

        app = launch("-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Denied"].tap()
        let card = keptLine(app, "Matboard can't see your photos.")
        for _ in 0..<8 where !card.isHittable { app.swipeDown() }
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        snap(app, "denied-top")
        reach(app, keptLine(app, "3 photos picked."))
        XCTAssertTrue(keptLine(app, "3 photos picked.").exists)
        XCTAssertFalse(app.descendants(matching: .any)["Not kept yet"].exists)
        let keep = findKeep(app)
        XCTAssertFalse(keep.isEnabled)
        XCTAssertTrue(keep.label.contains("Needs photo access."), keep.label)
        snap(app, "denied-keep")
    }

    /// TestDraft turns access on in Settings with an unsaved set open. iOS closes the app, and the
    /// next launch opens the set again, once.
    func testDraft() {
        var app = launch(TestSwitch.resetSets)
        deny(app)
        startSet(app, "Draft") { Array($0.prefix(2)) }
        app.buttons["Open Settings"].tap()
        sleep(2)
        allowInSettings()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), "iOS no longer closes the app when its access changes")
        app = XCUIApplication()
        app.launchArguments = ["-seenFirstRun", "YES"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Draft"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["2 photos"].waitForExistence(timeout: 5))
        XCTAssertFalse(keptLine(app, "Matboard can't see your photos.").exists)
        snap(app, "draft-back")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.navigationBars["Draft"].waitForExistence(timeout: 3))
    }

    /// TestAccessTakenAway keeps two of three photos, takes access away, and checks the copies stay,
    /// the reason is given, and the third is kept once access is back.
    func testAccessTakenAway() {
        var app = open(TestSwitch.resetSets)
        startSet(app, "Half") { Array($0.prefix(2)) }
        flipKeep(app)
        XCTAssertTrue(keptLine(app, "2 photos kept").waitForExistence(timeout: 20))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Half"].waitForExistence(timeout: 5))
        app.terminate()

        app = launch(TestSwitch.failCopies)
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Half"].tap()
        XCTAssertTrue(app.navigationBars["Half"].waitForExistence(timeout: 5))
        app.buttons["Add photos"].tap()
        tapCenter(waitForPickerCells(app)[2])
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["3 photos"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Half"].waitForExistence(timeout: 5))
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)

        app = launch()
        deny(app)
        app.tabBars.buttons["Sets"].tap()
        XCTAssertTrue(app.staticTexts["2 photos"].exists)
        app.staticTexts["Half"].tap()
        XCTAssertTrue(app.staticTexts["Kept copy"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "Kept copy").count, 2)
        snap(app, "taken-away-top")
        let keep = findKeep(app)
        XCTAssertEqual(keep.value as? String, "1")
        XCTAssertTrue(keep.isEnabled)
        let line = keptLine(app, "2 of 3 photos kept")
        reach(app, line)
        XCTAssertTrue(line.exists)
        XCTAssertTrue(line.label.hasSuffix("Matboard needs photo access for the rest."), line.label)
        snap(app, "taken-away-keep")
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)

        app = open()
        app.tabBars.buttons["Sets"].tap()
        app.staticTexts["Half"].tap()
        _ = findKeep(app)
        XCTAssertTrue(keptLine(app, "3 photos kept").waitForExistence(timeout: 20))
    }
}
