import XCTest

final class TabOverviewUITests: BrowserUITests {
    func testSwipingAcrossTheAddressFieldSelectsThePreviousTab() throws {
        let article = try openReadingFixture().staticTexts["Long article"]
        openPrivateTab()
        XCTAssertTrue(app.staticTexts["Private Browsing"].waitForExistence(timeout: uiTimeout))
        // A new tab starts with its address being typed; the swipe belongs to the address at rest.
        app.buttons["Cancel"].tap()
        app.textFields.firstMatch.swipeRight()
        XCTAssertTrue(article.waitForExistence(timeout: uiTimeout))
    }

    func testTabOverviewSelectsAndClosesAPrivateTab() throws {
        let page = try openReadingFixture()
        let pageWidth = page.frame.width
        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        let overview = app.scrollViews["browser.previewGrid"]
        XCTAssertTrue(overview.waitForExistence(timeout: uiTimeout))
        XCTAssertGreaterThanOrEqual(overview.frame.width, pageWidth - 2)
        XCTAssertFalse(app.buttons["Close tab overview"].exists, "The card itself opens the tab")
        let privateTab = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(privateTab.images["browser.pagePreview"].waitForExistence(timeout: uiTimeout))
        privateTab.tap()
        XCTAssertTrue(overview.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(page.staticTexts["Long article"].exists)
        tabs.tap()
        app.buttons["Close private tab, Reading fixture"].firstMatch.tap()
        XCTAssertTrue(privateTab.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].exists)
    }

    func testSwipingTheTabOverviewMovesBetweenThePrivateAndTheRegularTabs() {
        app.buttons["Tabs"].firstMatch.tap()
        let regular = app.buttons["Start Page"].firstMatch
        XCTAssertTrue(regular.waitForExistence(timeout: uiTimeout))
        // A drag across a card browses the stack. Drag the group page above its picker instead.
        let pager = app.scrollViews["browser.previewGrid"]
        let y = app.segmentedControls.firstMatch.frame.minY - pager.frame.minY - 12
        let left = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0))
            .withOffset(CGVector(dx: 0, dy: y))
        let right = left.withOffset(CGVector(dx: pager.frame.width * 0.6, dy: 0))
        left.press(forDuration: 0.05, thenDragTo: right)
        // A page with no tabs says what it is for, and has no tab to go back to.
        let purpose = "Private tabs stay out of your history, and their cookies go when you close them."
        XCTAssertTrue(app.staticTexts[purpose].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].exists)
        right.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertTrue(app.buttons["New tab"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(regular.isHittable)
    }

    @MainActor
    private func openTwoPrivateCards() throws -> (start: XCUIElement, article: XCUIElement) {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        app.buttons["New private tab"].firstMatch.tap()
        waitForAddressKeyboard()
        let cancel = app.buttons["Cancel"]
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout))
        app.buttons["Tabs"].firstMatch.tap()
        let start = app.buttons["Private tab, Start Page"].firstMatch
        let article = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: uiTimeout))
        return (start, article)
    }

    @MainActor
    func testStackBrowsesSidewaysAndClosesTheCenteredTabUpward() throws {
        let (start, article) = try openTwoPrivateCards()
        XCTAssertEqual(start.frame.midX, app.frame.midX, accuracy: 2)
        start.swipeRight()
        XCTAssertTrue(article.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(article.frame.midX, app.frame.midX, accuracy: 2)
        article.swipeUp()
        XCTAssertTrue(article.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(start.isHittable)
        XCTAssertEqual(start.frame.midX, app.frame.midX, accuracy: 2)
    }

    @MainActor
    private func pullPastFirstCard(_ card: XCUIElement) {
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let end = card.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    func testPullingPastTheFirstCardAsksBeforeClosingAndCanBeCancelled() throws {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        let card = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: uiTimeout))
        pullPastFirstCard(card)
        XCTAssertTrue(app.staticTexts["Close Private Tab?"].waitForExistence(timeout: uiTimeout))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.midX, app.frame.midX, accuracy: 2)
    }

    @MainActor
    func testConfirmingAPullInPrivateClosesOnlyThePrivateStack() throws {
        let (start, article) = try openTwoPrivateCards()
        let regular = app.segmentedControls.buttons.element(boundBy: 1)
        let before = regular.label
        start.swipeRight()
        XCTAssertTrue(article.waitForExistence(timeout: uiTimeout))
        pullPastFirstCard(article)
        let confirm = app.alerts.buttons["Close All 2 Private Tabs"]
        XCTAssertTrue(confirm.waitForExistence(timeout: uiTimeout))
        confirm.tap()
        XCTAssertTrue(article.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(start.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].exists)
        XCTAssertEqual(regular.label, before)
    }

    @MainActor func testTabSearchKeepsAMatchReadableAndTappableAboveTheKeyboard() {
        XCUIDevice.shared.orientation = .portrait
        openPrivateTab()
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Tabs"].firstMatch.tap()
        app.buttons["Tab options"].tap()
        chooseMenuItem("Search Tabs")
        waitForAddressKeyboard()
        let field = app.textFields["Search tabs"].firstMatch
        field.typeText("start")
        let match = app.buttons["Private tab, Start Page"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: uiTimeout))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            waitForAddressKeyboard()
            XCTAssertGreaterThan(match.frame.width, field.frame.width / 2, "The match needs room for its title")
            XCTAssertLessThanOrEqual(match.frame.maxY, app.keyboards.firstMatch.frame.minY)
            XCTAssertTrue(match.isHittable)
        }
        match.tap()
        XCTAssertTrue(app.buttons["Tab options"].waitForNonExistence(timeout: uiTimeout))
    }

    @MainActor func testTabActionsCanSelectAndCloseAStackCard() {
        openPrivateTab()
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Tabs"].firstMatch.tap()
        let options = app.buttons["Tab options"]
        XCTAssertTrue(options.waitForExistence(timeout: uiTimeout))
        options.tap()
        chooseMenuItem("Tab Actions", "Select Tabs")
        let card = app.buttons["Private tab, Start Page"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: uiTimeout))
        card.tap()
        options.tap()
        chooseMenuItem("Close 1 Tab")
        XCTAssertTrue(card.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].isHittable)
    }

    func testSwipingATileLeftClosesTheTab() throws {
        configure(["-xenon.tabs.layout": "Tiles"])
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        let card = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: uiTimeout))
        card.swipeLeft()
        XCTAssertTrue(card.waitForNonExistence(timeout: uiTimeout))
        // The swipe took the card and did not turn the page: the private tabs are still up, now empty.
        XCTAssertTrue(app.buttons["New private tab"].exists)
    }

    func testALongPressOnNewTabOffersToCloseThePagesTabs() throws {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        showCloseTabsShortcut(on: "New private tab")
        let closeAll = app.buttons["Close Private Tab"].firstMatch
        XCTAssertTrue(closeAll.waitForExistence(timeout: uiTimeout))
        closeAll.tap()
        // It asks first, under the same words.
        XCTAssertTrue(app.staticTexts["Close Private Tab?"].waitForExistence(timeout: uiTimeout))
        closeAll.tap()
        XCTAssertTrue(app.buttons["Private tab, Reading fixture"].waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].isHittable)
    }

    func testClosingTheLastTabLeavesNoTabsUntilOneIsOpened() {
        openSettingsFromEmptyOverview()
        app.buttons["Done"].tap()
        let empty = app.staticTexts["No Tabs"]
        XCTAssertTrue(empty.waitForExistence(timeout: uiTimeout))
        app.buttons["New tab"].firstMatch.tap()
        XCTAssertTrue(empty.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: uiTimeout))
    }

    @MainActor func testPageNoticesStayCenteredAboveTheAddressWithASideRail() {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.pill.bottom": "NO", "-xenon.pill.onRight": "YES",
                   "-xenon.pill.buttons": "newTab,closeTab,handle,tabs,search,darkPage",
                   "-xenon.pill.fraction": "1", "-xenon.defaultBrowser.offerDone": "YES",
                   "-xenon.address.folded": "Bottom", "-xenon.address.open": "Bottom"])
        app.buttons["New Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiTimeout))
        app.buttons["Close Tab"].firstMatch.tap()
        // Undo Close exposes the full shared notification pill as a single accessible button.
        let notice = app.buttons["Undo close tab"]
        XCTAssertTrue(notice.waitForExistence(timeout: uiTimeout))
        let frame = notice.frame
        XCTAssertEqual(frame.midX, app.frame.midX, accuracy: 1, "The rail must not shift a notice that fits")
        XCTAssertLessThan(frame.maxX, app.buttons["Dark Page"].firstMatch.frame.minX)
        XCTAssertLessThan(frame.maxY, app.textFields.firstMatch.frame.minY)
    }

    func testUndoReopensTheClosedPageAlongsideItsNeighbor() throws {
        let url = try readingFixture(title: "Closed article")
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        let article = app.webViews.firstMatch.staticTexts["Long article"]
        XCTAssertTrue(article.waitForExistence(timeout: uiTimeout))
        let tabs = app.buttons["Tabs"].firstMatch
        let count = try XCTUnwrap(tabs.value as? String)
        tabs.tap()
        app.buttons["Close Closed article"].firstMatch.tap()
        let undo = app.buttons["Undo close tab"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: uiTimeout))
        let reopened = try XCTUnwrap(origin).nextResponse(for: "/")
        undo.tap()
        wait(for: [reopened], timeout: uiTimeout)
        XCTAssertTrue(article.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(tabs.value as? String, count)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions")
        app.buttons["Close Tab"].tap()
    }
}
