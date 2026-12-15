import XCTest

final class LibraryUITests: BrowserUITests {
    func testHistoryFromEmptyOverviewSettingsShowsTheChosenPage() throws {
        let url = try readingFixture().appendingPathComponent("saved")
        seedLibrary("-browser.history.v1", Data("""
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Saved page","url":"\(url.absoluteString)","lastVisitedAt":720014400,"visitCount":1}]
        """.utf8))
        openSettingsFromEmptyOverview()
        openSettingsPage("History")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved page,'")).firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Saved destination"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["Tab options"].waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.isHittable)
    }

    func testBookmarkEditorFromSettingsNeedsNoOpenTab() throws {
        seedLibrary("-browser.bookmarks.v1", Data("""
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Saved bookmark","url":"https://a.test","createdAt":720014400}]
        """.utf8))
        openSettingsFromEmptyOverview()
        openSettingsPage("Bookmarks")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved bookmark,'")).firstMatch.press(forDuration: 1)
        app.buttons["Edit Bookmark"].tap()
        XCTAssertTrue(app.navigationBars["Edit Bookmark"].waitForExistence(timeout: uiTimeout))
    }

    func testBookmarkConfirmationUndoesTheSaveInThePresentingTab() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Add Bookmark")
        let undo = app.buttons["Undo bookmark"]
        XCTAssertTrue(undo.waitForExistence(timeout: uiTimeout), "Saving a bookmark must offer Undo over the page")
        undo.tap()
        app.buttons["Xenon menu"].tap()
        XCTAssertTrue(app.buttons["Add Bookmark"].waitForExistence(timeout: uiTimeout))
    }

    @MainActor func testLibraryActionsUseTheDuoRail() throws {
        seedLibrary("-browser.history.v1", Data("""
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Library page","url":"https://a.test","lastVisitedAt":720014400,"visitCount":1}]
        """.utf8))
        // The UI runner has its own traits. Exercise the actual Duo cover in the app.
        let size = app.frame.size
        try XCTSkipUnless([size.width, size.height].sorted() == [466, 678], "Requires the Duo cover display")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "History")
        let filter = app.buttons["Filter"]
        let clear = app.buttons["Clear history"]
        let close = app.buttons["Close"]
        XCTAssertTrue(filter.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(clear.isHittable && close.isHittable)
        XCTAssertEqual(close.frame.midX, filter.frame.midX, accuracy: 2, "Sheet actions should share the vertical rail")
        XCTAssertEqual(clear.frame.midX, filter.frame.midX, accuracy: 2)
        let picker = app.segmentedControls.firstMatch.frame
        XCTAssertFalse(picker.intersects(filter.frame))
        let bottom = max(close.frame.maxY, filter.frame.maxY, clear.frame.maxY)
        XCTAssertLessThan(app.frame.maxY - bottom, close.frame.height * 1.5,
                          "Keep the library actions at the bottom of the rail")
        close.tap()
        XCTAssertTrue(filter.waitForNonExistence(timeout: uiTimeout))
    }

    @MainActor func testLibraryFilterClosesWithoutDiscardingTheQuery() throws {
        seedLibrary("-browser.bookmarks.v1", Data("""
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Atlas","url":"https://a.test","createdAt":720014400},
         {"id":"F04182DE-E7DA-4EB6-AC79-189FD29C6D90","title":"Birch","url":"https://b.test","createdAt":719755200}]
        """.utf8))
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Bookmarks")
        let filter = app.buttons["Filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: uiTimeout))
        filter.tap()
        let field = app.textFields["Title or address"]
        XCTAssertTrue(field.waitForExistence(timeout: uiTimeout))
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout), "Opening Filter must focus the field without a second tap")
        // The keyboard frame can omit the suggestion strip. The field must sit below the
        // library picker, in the lower part of the usable screen, without covering the keys.
        let screen = app.frame
        let bottom = min(keyboard.frame.minY, screen.maxY)
        let picker = app.segmentedControls.firstMatch
        let header = picker.exists ? picker : app.navigationBars.firstMatch
        XCTAssertGreaterThanOrEqual(field.frame.minY, header.frame.maxY)
        XCTAssertGreaterThan(field.frame.midY, (header.frame.minY + bottom) / 2)
        XCTAssertLessThanOrEqual(field.frame.maxY, bottom)
        let dismiss = app.buttons["Close filter"]
        dismiss.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: controlTimeout), "The X should dismiss an empty filter")

        filter.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
        app.typeText("Atlas")
        dismiss.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: controlTimeout))
        let remove = app.buttons["Remove filter Atlas"]
        XCTAssertTrue(remove.isHittable)
        XCTAssertTrue(app.buttons["Atlas, a.test"].exists)
        XCTAssertFalse(app.buttons["Birch, b.test"].exists)
        filter.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: uiTimeout))
        app.typeText("Birch")
        dismiss.tap()
        let replacement = app.buttons["Remove filter Birch"]
        XCTAssertTrue(replacement.waitForExistence(timeout: controlTimeout), "Reopening should select the existing query for replacement")
        replacement.tap()
        XCTAssertTrue(app.buttons["Atlas, a.test"].waitForExistence(timeout: controlTimeout))
        XCTAssertTrue(app.buttons["Birch, b.test"].waitForExistence(timeout: controlTimeout))
    }

    func testClearLatestDayKeepsEarlierHistory() throws {
        seedLibrary("-browser.history.v1", Data("""
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Latest","url":"https://a.test","lastVisitedAt":720014400,"visitCount":1},
         {"id":"F04182DE-E7DA-4EB6-AC79-189FD29C6D90","title":"Earlier","url":"https://b.test","lastVisitedAt":719755200,"visitCount":1}]
        """.utf8))
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "History")
        let latest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Latest,'")).firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: uiTimeout))
        app.buttons["Clear history"].tap()
        let clear = app.buttons["Clear Selected Dates"]
        XCTAssertTrue(clear.waitForExistence(timeout: uiTimeout), "Offer a date range before clearing history")
        clear.tap()
        app.buttons["Confirm Clear"].tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Earlier,'")).firstMatch.exists)
    }
}
