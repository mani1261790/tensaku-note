import XCTest

final class PadInteractions: XCTestCase {
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testAnnotateChart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let addButton = app.buttons["addAnnotation"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 20))
        addButton.tap()
        XCTAssertTrue(app.buttons["stopRegion"].firstMatch.waitForExistence(timeout: 12))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.35))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.54))
        start.press(forDuration: 0.2, thenDragTo: end)
        let input = app.textViews["コメント本文"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 12))
        input.tap()
        input.typeText("Check the scale.")
        let done = app.buttons["applyAnnotation"].firstMatch
        XCTAssertTrue(done.isEnabled)
        capture("iPad-editor")
        done.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 12))
        let margins = app.buttons["toggleMargins"].firstMatch
        margins.tap()
        let show = app.buttons.matching(NSPredicate(format:"identifier == %@ AND value == %@", "toggleMargins", "表示中")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 12))
        capture("iPad-margins")
        margins.tap()
        XCTAssertTrue(show.waitForNonExistence(timeout: 12))
        addButton.tap()
        XCTAssertTrue(app.buttons["stopRegion"].firstMatch.waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.45)).tap()
        XCTAssertTrue(input.waitForExistence(timeout: 12))
        app.buttons["cancelAnnotation"].firstMatch.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 12))
    }
}
