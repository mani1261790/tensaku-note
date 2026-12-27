import XCTest

final class PadInteractions: XCTestCase {
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testAnnotateText() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let add=app.buttons["addAnnotation"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout:20))
        // PDFKit can scroll as the keyboard and large navigation title change.
        // Resolve the heading again after editing instead of tapping the old screen position.
        let heading=app.staticTexts["地域イベントの参加者数"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout:12))
        func headingPoint(_ fraction:CGFloat) -> XCUICoordinate {
            let frame=heading.frame
            return app.coordinate(withNormalizedOffset:.zero).withOffset(
                CGVector(dx:frame.minX+frame.width*fraction,dy:frame.midY))
        }
        let start=headingPoint(0.24)
        let end=headingPoint(0.525)
        add.tap()
        XCTAssertTrue(app.buttons["stopRegion"].firstMatch.waitForExistence(timeout:12))
        start.press(forDuration:0.2,thenDragTo:end)
        let quote=app.staticTexts["selectedText"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:12))
        XCTAssertEqual(quote.label,"イベント")
        let input=app.textViews["コメント本文"].firstMatch
        input.tap()
        input.typeText("Check wording.")
        app.buttons["applyAnnotation"].firstMatch.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout:12))
        capture("iPad-text-underline")
        XCTAssertTrue(heading.waitForExistence(timeout:12))
        headingPoint(0.38).tap()
        XCTAssertTrue(input.waitForExistence(timeout:12))
        XCTAssertEqual(input.value as? String,"Check wording.")
        app.buttons["cancelAnnotation"].firstMatch.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout:12))
    }

    @MainActor func testDirectFigureDrag() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-testPointerDrag"]
        app.launch()
        let heading=app.staticTexts["地域イベントの参加者数"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout:20))
        let start=app.coordinate(withNormalizedOffset:CGVector(dx:0.37,dy:0.35))
        let end=app.coordinate(withNormalizedOffset:CGVector(dx:0.56,dy:0.54))
        let input=app.textViews["コメント本文"].firstMatch
        start.tap()
        XCTAssertFalse(input.exists)
        start.press(forDuration:0.2,thenDragTo:end)
        XCTAssertTrue(input.waitForExistence(timeout:12))
        XCTAssertFalse(app.staticTexts["selectedText"].firstMatch.exists)
        input.tap()
        input.typeText("Chart area.")
        app.buttons["applyAnnotation"].firstMatch.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout:12))
        XCTAssertFalse(app.buttons["stopRegion"].firstMatch.exists)
    }

    @MainActor func testAnnotateChart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let addButton = app.buttons["addAnnotation"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 20))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.37, dy: 0.35))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.54))
        let input = app.textViews["コメント本文"].firstMatch
        // A regular finger drag still scrolls instead of adding a comment.
        start.press(forDuration:0.2,thenDragTo:end)
        XCTAssertFalse(input.exists)
        addButton.tap()
        XCTAssertTrue(app.buttons["stopRegion"].firstMatch.waitForExistence(timeout: 12))
        start.press(forDuration: 0.2, thenDragTo: end)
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
