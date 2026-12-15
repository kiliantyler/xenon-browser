import XCTest

final class PageToolsUITests: BrowserUITests {
    func testReaderExplainsWhenThePageHasNoArticle() throws {
        let page = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        app.buttons["Show Reader"].tap()

        XCTAssertTrue(app.staticTexts["Reader isn’t available for this page."].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(page.staticTexts["Long article"].exists)
    }

    func testLeavingReaderRestoresTheOriginalPageScrollPosition() throws {
        let page = try openReadingFixture(path: "reader-scroll")
        let prefix = "Scroll position "
        let position = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        let savedPosition = page.staticTexts[prefix + String(Self.fixtureScroll)]
        XCTAssertTrue(savedPosition.waitForExistence(timeout: uiTimeout), "The live fixture must reach its starting scroll position")

        app.buttons["Xenon menu"].tap()
        app.buttons["Show Reader"].tap()
        XCTAssertTrue(position.waitForNonExistence(timeout: uiTimeout))
        app.buttons["Xenon menu"].tap()
        app.buttons["Hide Reader"].tap()

        XCTAssertTrue(savedPosition.waitForExistence(timeout: uiTimeout),
                      "Reader must restore the original page’s scroll position")
    }

    func testTranslationFailureLeavesThePageAndFormAvailable() throws {
        let url = try readingFixture(onlyAForm: true)
        openPrivateTab()
        openAddress(url.absoluteString)
        let page = app.webViews.firstMatch
        let note = page.textFields["Fixture note"]
        XCTAssertTrue(note.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(note.value as? String, "Keep this note")
        app.buttons["Xenon menu"].tap()
        let translate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Translate to ")).firstMatch
        translate.tap()

        XCTAssertTrue(app.staticTexts["Couldn’t translate page"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["Retry Translation"].exists)
        XCTAssertTrue(note.isHittable)
        XCTAssertEqual(note.value as? String, "Keep this note")
    }

    func testReadingOfflineAfterOriginStops() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Add to Reading List")
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Reading List")
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reading fixture'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: uiTimeout))
        item.press(forDuration: 1)
        let save = app.buttons["Save Offline"]
        XCTAssertTrue(save.waitForExistence(timeout: uiTimeout), "A saved link needs an explicit offline action")
        save.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Available offline'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        origin = nil
        saved.tap()
        XCTAssertTrue(app.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
        app.buttons["Close offline article"].tap()
        item.press(forDuration: 1)
        app.buttons["Remove Offline Copy"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reading fixture' AND label CONTAINS 'Online only'"))
            .firstMatch.waitForExistence(timeout: uiTimeout))
    }

    func testPromptShowsTheRequestingOriginAndReturnsTheEditedText() throws {
        let local = try LocalPageFixture { _ in
            let html = """
            <meta name="viewport" content="width=device-width">
            <main style="padding:120px"><button onclick="this.textContent=prompt('Name', 'First') || 'Cancelled'">Ask</button></main>
            """
            return ("text/html", Data(html.utf8))
        }
        origin = local
        openPrivateTab()
        let page = try local.url()
        openAddress(page.absoluteString)
        let ask = app.webViews.buttons["Ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: uiTimeout))
        ask.tap()
        let panel = app.alerts["http://127.0.0.1:\(try XCTUnwrap(page.port))"]
        XCTAssertTrue(panel.waitForExistence(timeout: uiTimeout), "The prompt must identify the requesting origin")
        let field = panel.textFields.firstMatch
        field.tap()
        field.typeText(" choice")
        panel.buttons["OK"].tap()
        XCTAssertTrue(app.webViews.buttons["First choice"].waitForExistence(timeout: uiTimeout))
    }

    func testInterruptedDownloadOffersRetryAndReplacesTheFailure() throws {
        let name = "Notes-\(UUID().uuidString).txt"
        let file = "/" + name
        let local = try LocalPageFixture(truncateFirst: file) { path in
            if path == file { return ("application/octet-stream", Data(repeating: 65, count: 16384)) }
            return ("text/html", Data("<main style='padding:100px'><a download href='\(file)'>Get notes</a></main>".utf8))
        }
        origin = local
        openPrivateTab()
        openAddress(try local.url().absoluteString)
        let link = app.webViews.links["Get notes"]
        XCTAssertTrue(link.waitForExistence(timeout: uiTimeout))
        let sent = local.nextResponse(for: file)
        link.tap()
        wait(for: [sent], timeout: uiTimeout)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Downloads")
        let retry = app.buttons["Retry \(name)"]
        XCTAssertTrue(retry.waitForExistence(timeout: uiTimeout), "An interrupted download must offer retry for its file")
        XCTAssertFalse(app.staticTexts["No downloads"].exists)
        retry.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        let size = Int64(16384).formatted(.byteCount(style: .file))
        XCTAssertTrue(saved.label.contains(size), "Only the complete retry belongs in Files, got \(saved.label)")
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(local.count(file), 2)
        saved.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(saved.waitForNonExistence(timeout: uiTimeout))
    }

    func testSecondPaneBookmarkKeepsTheFirstFormAndScroll() throws {
        configure(["-xenon.pill.buttons": "tabs,bookmarks,newPrivateTab"])
        let url = try readingFixture(title: "Saved section")
        app.buttons["New Private Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        openAddress(url.absoluteString + "saved")
        XCTAssertTrue(app.webViews.staticTexts["Saved destination"].waitForExistence(timeout: uiTimeout))
        app.buttons["Xenon menu"].tap()
        app.buttons["Add Bookmark"].tap()
        app.webViews.links["Continue"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
        app.buttons["New Private Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        openAddress(url.absoluteString + "primary")
        XCTAssertTrue(app.webViews.staticTexts["Primary page"].waitForExistence(timeout: uiTimeout))
        app.buttons["Tabs"].firstMatch.tap()
        // Bring the companion out from behind the front card before opening its context menu.
        app.buttons["Private tab, Primary fixture"].firstMatch.swipeRight()
        app.buttons["Private tab, Companion"].firstMatch.press(forDuration: 1)
        app.buttons["Open in Split View"].tap()
        let second = app.buttons.matching(identifier: "Bookmarks").element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: uiTimeout))
        app.webViews.buttons["Edit note"].tap()
        let marker = app.webViews.staticTexts["Edited at 320"]
        XCTAssertTrue(marker.waitForExistence(timeout: uiTimeout))
        second.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved section'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        saved.tap()
        let target = app.webViews.staticTexts["Saved destination"]
        XCTAssertTrue(target.waitForExistence(timeout: uiTimeout))
        XCTAssertGreaterThan(target.frame.midX, app.frame.midX)
        XCTAssertTrue(marker.exists)
        XCTAssertLessThan(marker.frame.midX, app.frame.midX)
        XCTAssertEqual(app.webViews.textFields["Note"].value as? String, "Edited")
    }

    func testSecondPaneWebsiteSettingsReportItsPrivatePage() throws {
        let url = try readingFixture(title: "Companion fixture")
        openPrivateTab()
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
        openTab(named: "New Tab")
        openAddress(url.absoluteString + "primary")
        XCTAssertTrue(app.webViews.staticTexts["Primary page"].waitForExistence(timeout: uiTimeout))
        app.buttons["Tabs"].firstMatch.tap()
        app.segmentedControls.buttons["Private"].tap()
        app.buttons["Private tab, Companion fixture"].firstMatch.press(forDuration: 1)
        app.buttons["Open in Split View"].tap()
        let right = app.buttons.matching(identifier: "Xenon menu").element(boundBy: 1)
        XCTAssertTrue(right.waitForExistence(timeout: uiTimeout))
        right.tap()
        chooseMenuItem("More Page Tools", "Website Settings")
        XCTAssertTrue(app.navigationBars["Website Settings"].waitForExistence(timeout: uiTimeout))
        let report = app.buttons["Report a Problem with This Page"]
        for _ in 0..<2 where !report.isHittable { app.collectionViews.firstMatch.swipeUp() }
        report.tap()
        XCTAssertTrue(app.navigationBars["Report a Problem"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.staticTexts["Private tab: site address and page screenshot are omitted."].exists)
    }
}
