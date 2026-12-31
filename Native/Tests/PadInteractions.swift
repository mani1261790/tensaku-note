import XCTest

final class PadInteractions: XCTestCase {
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor private func dismiss(_ app:XCUIApplication) {
        // A point near the right edge puts the editor over that side of the page.
        let input=app.textViews["コメント本文"].firstMatch.frame
        let x:CGFloat=input.midX < app.frame.midX ? 0.94 : 0.06
        app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.30)).tap()
    }

    @MainActor func testAnnotateText() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["REVIEW_FIXTURE"]=UUID().uuidString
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
        let comment=app.buttons["commentSelection"].firstMatch
        XCTAssertTrue(comment.waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["addStrike"].firstMatch.exists)
        comment.tap()
        let quote=app.staticTexts["selectedText"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout:12))
        XCTAssertEqual(quote.label,"イベント")
        let input=app.textViews["コメント本文"].firstMatch
        XCTAssertTrue(app.buttons["横書き"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["自動（横）"].exists)
        let font=app.buttons["commentFont"].firstMatch
        XCTAssertTrue(font.waitForExistence(timeout:5))
        func selectFont(_ name:String) {
            // The menu trigger itself has the saved font as its label on repeat runs.
            if font.label == name { return }
            font.tap()
            let option=app.buttons.matching(NSPredicate(format:"label == %@ AND identifier != %@",name,"commentFont")).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout:5))
            option.tap()
            XCTAssertTrue(app.buttons.matching(NSPredicate(format:"identifier == %@ AND label == %@","commentFont",name)).firstMatch.waitForExistence(timeout:5))
        }
        selectFont("丸ゴシック体")
        input.tap()
        input.typeText("Check wording.")
        XCTAssertFalse(app.buttons["addStrike"].firstMatch.exists)
        let vertical=app.buttons["縦書き"].firstMatch
        XCTAssertTrue(vertical.waitForExistence(timeout:5))
        vertical.tap()
        XCTAssertTrue(vertical.isSelected)
        capture("iPad-writing")
        dismiss(app)
        XCTAssertTrue(input.waitForNonExistence(timeout:12))
        capture("iPad-text-underline")
        XCTAssertTrue(heading.waitForExistence(timeout:12))
        headingPoint(0.38).tap()
        XCTAssertTrue(input.waitForExistence(timeout:12))
        XCTAssertEqual(input.value as? String,"Check wording.")
        XCTAssertTrue(font.label.contains("丸ゴシック体"),font.label)
        XCTAssertTrue(vertical.isSelected)
        app.buttons["横書き"].firstMatch.tap()
        XCTAssertTrue(app.buttons["横書き"].firstMatch.isSelected)
        selectFont("明朝体")
        dismiss(app)
        XCTAssertTrue(input.waitForNonExistence(timeout:12))

        headingPoint(0.38).tap()
        XCTAssertTrue(input.waitForExistence(timeout:10))
        XCTAssertTrue(font.label.contains("明朝体"),font.label)
        XCTAssertTrue(app.buttons["横書き"].firstMatch.isSelected)
        capture("iPad-comment-edit")
        app.buttons["deleteAnnotation"].firstMatch.tap()
        let undo=app.buttons["undoDeletion"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout:10))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout:10))
        headingPoint(0.38).tap()
        XCTAssertTrue(input.waitForExistence(timeout:10))
        XCTAssertEqual(input.value as? String,"Check wording.")
        dismiss(app)

        // Reopen the original without exporting the changes first.
        app.terminate()
        app.launch()
        XCTAssertTrue(heading.waitForExistence(timeout:15))
        headingPoint(0.38).tap()
        XCTAssertTrue(input.waitForExistence(timeout:10))
        XCTAssertEqual(input.value as? String,"Check wording.")
        XCTAssertTrue(font.label.contains("明朝体"),font.label)
        capture("iPad-restored")
        dismiss(app)
        XCTAssertTrue(input.waitForNonExistence(timeout:10))
        // Editing an existing note must not change the default for new notes.
        add.tap()
        XCTAssertTrue(app.buttons["stopRegion"].firstMatch.waitForExistence(timeout:10))
        headingPoint(0.24).press(forDuration:0.2,thenDragTo:headingPoint(0.525))
        XCTAssertTrue(comment.waitForExistence(timeout:10))
        comment.tap()
        XCTAssertTrue(font.waitForExistence(timeout:10))
        XCTAssertTrue(font.label.contains("丸ゴシック体"),font.label)
        XCTAssertTrue(app.buttons["横書き"].firstMatch.isSelected)
        dismiss(app)
    }

    @MainActor func testStrikeOnly() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let heading=app.staticTexts["地域イベントの参加者数"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout:20))
        func point(_ fraction:CGFloat) -> XCUICoordinate {
            let frame=heading.frame
            return app.coordinate(withNormalizedOffset:.zero).withOffset(
                CGVector(dx:frame.minX+frame.width*fraction,dy:frame.midY))
        }
        app.buttons["addAnnotation"].firstMatch.tap()
        XCTAssertTrue(app.buttons["stopRegion"].firstMatch.waitForExistence(timeout:10))
        point(0.24).press(forDuration:0.2,thenDragTo:point(0.525))
        let input=app.textViews["コメント本文"].firstMatch
        let strike=app.buttons["addStrike"].firstMatch
        XCTAssertTrue(strike.waitForExistence(timeout:12))
        XCTAssertFalse(input.exists)
        capture("iPad-text-actions")
        strike.tap()
        XCTAssertTrue(strike.waitForNonExistence(timeout:12))
        XCTAssertFalse(input.exists)
        capture("iPad-strike")
        point(0.38).tap()
        let remove=app.buttons["deleteAnnotation"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout:10))
        capture("iPad-strike-edit")
        XCTAssertFalse(app.menuItems["削除"].firstMatch.exists)
        XCTAssertFalse(app.buttons["削除"].firstMatch.exists)
        XCTAssertFalse(input.exists)
        let blue=app.buttons["青"].firstMatch
        blue.tap()
        app.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.30)).tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout:10))
        point(0.38).tap()
        XCTAssertTrue(remove.waitForExistence(timeout:10))
        XCTAssertTrue(blue.isSelected)
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout:10))
        let undo=app.buttons["undoDeletion"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout:10))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout:10))
        point(0.38).tap()
        XCTAssertTrue(remove.waitForExistence(timeout:10))
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout:10))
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
        dismiss(app)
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
        for id in ["applyAnnotation","cancelAnnotation","addStrike","commentSettings","deleteAnnotation"] {
            XCTAssertFalse(app.buttons[id].firstMatch.exists)
        }
        capture("iPad-editor")
        dismiss(app)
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
        dismiss(app)
        XCTAssertTrue(input.waitForNonExistence(timeout: 12))
    }
}
