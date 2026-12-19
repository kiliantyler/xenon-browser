import XCTest

final class TabOverviewUITests: BrowserUITests {
    func testOpenAnEarlierPageByItsStackCaption() throws {
        XCUIDevice.shared.orientation = .portrait
        let root = try readingFixture(title: "Ten")
        let names = ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten"]
        let session = names.map { name in
            let path = name == "Nine" ? "saved" : name
            return #"{"title":"\#(name)","url":"\#(root.absoluteString)\#(path)","selected":\#(name == "Ten")}"#
        }
        seedLibrary("-browser.session.v1", Data("[\(session.joined(separator: ","))]".utf8))
        awaitFixtureResponse(for: "/Ten", relaunches: true) { _ = app }
        XCTAssertTrue(app.webViews.staticTexts["Long article"].appears())
        app.buttons["Tabs"].firstMatch.tap()
        let front = app.buttons["Close Ten"]
        XCTAssertTrue(front.appears())
        front.waitForRest()
        let overview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        overview.name = "Ten tabs"
        overview.lifetime = .keepAlways
        add(overview)
        let window = windowFrame
        let count = window.width >= 820 ? 6 : 4
        let tabs = app.scrollViews["browser.previewGrid"].buttons
        for name in names.suffix(count) {
            let text = tabs[name].staticTexts[name].firstMatch
            text.waitForFrame { window.contains($0) && $0.width > 0 }
        }
        awaitFixtureResponse(for: "/saved") {
            tabs["Nine"].staticTexts["Nine"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.webViews.staticTexts["Saved destination"].appears())
    }

    func testSwipingAcrossTheAddressFieldSelectsThePreviousTab() throws {
        let article = try openReadingFixture().staticTexts["Long article"]
        openPrivateTab()
        XCTAssertTrue(app.staticTexts["Private Browsing"].appears())
        // A new tab starts with its address being typed; the swipe belongs to the address at rest.
        endAddressEditing()
        app.textFields.firstMatch.swipeRight()
        XCTAssertTrue(article.appears())
    }

    func testTabOverviewSelectsAndClosesAPrivateTab() throws {
        let page = try openReadingFixture()
        let pageWidth = page.frame.width
        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        let overview = app.scrollViews["browser.previewGrid"]
        XCTAssertTrue(overview.appears())
        XCTAssertGreaterThanOrEqual(overview.frame.width, pageWidth - 2)
        XCTAssertFalse(app.buttons["Close tab overview"].exists, "The card itself opens the tab")
        let privateTab = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(privateTab.images["browser.pagePreview"].appears())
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
        XCTAssertTrue(regular.appears())
        // A drag across a card browses the stack. Drag the group page above its picker instead.
        let pager = app.scrollViews["browser.previewGrid"]
        let y = app.segmentedControls.firstMatch.frame.minY - pager.frame.minY - 12
        let left = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0))
            .withOffset(CGVector(dx: 0, dy: y))
        let right = left.withOffset(CGVector(dx: pager.frame.width * 0.6, dy: 0))
        left.press(forDuration: 0.05, thenDragTo: right)
        // A page with no tabs says what it is for, and has no tab to go back to.
        let purpose = "Private tabs stay out of your history, and their cookies go when you close them."
        XCTAssertTrue(app.staticTexts[purpose].appears())
        XCTAssertTrue(app.buttons["New private tab"].exists)
        right.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertTrue(app.buttons["New tab"].appears())
        XCTAssertTrue(regular.isHittable)
    }

    /// A private tab on its Start Page, for checks of the stack itself. Load a page only when a check reads it or
    /// must tell two cards apart: on hosted iPads its load was the stage that failed before any gesture ran.
    @MainActor
    private func openBlankPrivateTab() -> XCUIElement {
        openPrivateTab()
        endAddressEditing()
        return app.buttons["Private tab, Start Page"].firstMatch
    }

    @MainActor
    private func centerPrivateArticle() throws -> (start: XCUIElement, article: XCUIElement) {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        app.buttons["New private tab"].firstMatch.tap()
        waitForAddressKeyboard()
        endAddressEditing()
        app.buttons["Tabs"].firstMatch.tap()
        let start = app.buttons["Private tab, Start Page"].firstMatch
        let article = app.buttons["Private tab, Reading fixture"].firstMatch
        let center = windowFrame.midX
        start.waitForFrame { abs($0.midX - center) <= 2 }
        start.swipeRight()
        article.waitForFrame { abs($0.midX - center) <= 2 }
        return (start, article)
    }

    @MainActor
    func testStackBrowsesSidewaysAndClosesTheCenteredTabUpward() throws {
        let (start, article) = try centerPrivateArticle()
        article.swipeUp()
        XCTAssertTrue(article.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(start.isHittable)
        XCTAssertEqual(start.frame.midX, windowFrame.midX, accuracy: 2)
    }

    @MainActor
    private func pullPastFirstCard(_ card: XCUIElement) {
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let end = card.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    func testPullingPastTheFirstCardAsksBeforeClosingAndCanBeCancelled() {
        let card = openBlankPrivateTab()
        app.buttons["Tabs"].firstMatch.tap()
        XCTAssertTrue(card.appears())
        pullPastFirstCard(card)
        XCTAssertTrue(app.staticTexts["Close Private Tab?"].appears())
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(card.isHittable)
        XCTAssertEqual(card.frame.midX, windowFrame.midX, accuracy: 2)
    }

    @MainActor
    func testConfirmingAPullInPrivateClosesOnlyThePrivateStack() throws {
        let (start, article) = try centerPrivateArticle()
        let regular = app.segmentedControls.buttons.element(boundBy: 1)
        let before = regular.label
        pullPastFirstCard(article)
        let confirm = app.alerts.buttons["Close All 2 Private Tabs"]
        XCTAssertTrue(confirm.appears())
        confirm.tap()
        XCTAssertTrue(article.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(start.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].exists)
        XCTAssertEqual(regular.label, before)
    }

    @MainActor func testTabSearchKeepsAMatchReadableAndTappableAboveTheKeyboard() {
        XCUIDevice.shared.orientation = .portrait
        let match = openBlankPrivateTab()
        app.buttons["Tabs"].firstMatch.tap()
        chooseTabOption("Search Tabs")
        waitForAddressKeyboard()
        let field = app.textFields["Search tabs"].firstMatch
        field.typeText("start")
        XCTAssertTrue(match.appears())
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
        let card = openBlankPrivateTab()
        app.buttons["Tabs"].firstMatch.tap()
        chooseTabOption("Tab Actions")
        chooseMenuItem("Select Tabs")
        XCTAssertTrue(card.appears())
        card.tap()
        app.buttons["Tab options"].tap()
        chooseMenuItem("Close 1 Tab")
        XCTAssertTrue(card.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].isHittable)
    }

    func testSwipingATileLeftClosesTheTab() {
        configure(["-xenon.tabs.layout": "Tiles"])
        let card = openBlankPrivateTab()
        app.buttons["Tabs"].firstMatch.tap()
        XCTAssertTrue(card.appears())
        card.swipeLeft()
        XCTAssertTrue(card.waitForNonExistence(timeout: uiTimeout))
        // The swipe took the card and did not turn the page: the private tabs are still up, now empty.
        XCTAssertTrue(app.buttons["New private tab"].exists)
    }

    func testALongPressOnNewTabOffersToCloseThePagesTabs() {
        let card = openBlankPrivateTab()
        closeTabsFromShortcut(privateTab: true)
        XCTAssertTrue(card.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["New private tab"].isHittable)
    }

    func testClosingTheLastTabLeavesNoTabsUntilOneIsOpened() {
        openSettingsFromEmptyOverview()
        app.buttons["Done"].tap()
        let empty = app.staticTexts["No Tabs"]
        XCTAssertTrue(empty.appears())
        app.buttons["New tab"].firstMatch.tap()
        XCTAssertTrue(empty.waitForNonExistence(timeout: uiTimeout))
        XCTAssertTrue(app.textFields.firstMatch.appears())
    }

    @MainActor func testPageNoticesStayCenteredAboveTheAddressWithASideRail() {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.pill.bottom": "NO", "-xenon.pill.onRight": "YES",
                   "-xenon.pill.buttons": "newTab,closeTab,handle,tabs,search,darkPage",
                   "-xenon.pill.fraction": "1", "-xenon.defaultBrowser.offerDone": "YES",
                   "-xenon.address.folded": "Bottom", "-xenon.address.open": "Bottom"])
        app.buttons["New Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        endAddressEditing()
        app.buttons["Close Tab"].firstMatch.tap()
        // Undo Close exposes the full shared notification pill as a single accessible button.
        let notice = app.buttons["Undo close tab"]
        let center = windowFrame.midX
        notice.waitForFrame { abs($0.midX - center) <= 1 }
        let frame = notice.frame
        XCTAssertEqual(frame.midX, windowFrame.midX, accuracy: 1, "The rail must not shift a notice that fits")
        XCTAssertLessThan(frame.maxX, app.buttons["Dark Page"].firstMatch.frame.minX)
        XCTAssertLessThan(frame.maxY, app.textFields.firstMatch.frame.minY)
    }

    func testUndoReopensTheClosedPageAlongsideItsNeighbor() throws {
        let url = try readingFixture(title: "Closed article")
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        let article = app.webViews.firstMatch.staticTexts["Long article"]
        XCTAssertTrue(article.appears())
        let tabs = app.buttons["Tabs"].firstMatch
        let count = try XCTUnwrap(tabs.value as? String)
        tabs.tap()
        app.buttons["Close Closed article"].firstMatch.tap()
        let undo = app.buttons["Undo close tab"].firstMatch
        XCTAssertTrue(undo.appears())
        awaitFixtureResponse(for: "/", createsPage: true) { undo.tap() }
        XCTAssertTrue(article.appears())
        XCTAssertEqual(tabs.value as? String, count)
        openPageMenu()
        chooseMenuItem("Tab Actions")
        app.buttons["Close Tab"].tap()
    }
}
