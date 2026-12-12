import Network
import XCTest

final class XenonUITests: XCTestCase {
    private static let readerFixtureScroll = 320
    private var app: XCUIApplication!
    private var listener: NWListener?

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        // A previous run may have left a regular tab pointing at its retired loopback server.
        // NSArgumentDomain reads <5b5d> as Data containing the encoded empty array.
        app.launchArguments += ["-browser.session.v1", "<5b5d>", "-browser.history.v1", "<5b5d>",
                                "-browser.bookmarks.v1", "<5b5d>"]
        // The scrolling test reads the default hiding mode, whatever an earlier session chose.
        app.launchArguments += ["-xenon.toolbars.hide", "When scrolling down", "-xenon.toolbars.hide.open", "When scrolling down",
                                "-xenon.search.suggestions", "NO"]
        // The UI suite uses only bundled rules and its loopback fixtures.
        app.launchArguments += ["-xenon.filters.checked", String(Date.distantFuture.timeIntervalSince1970)]
        // No test meets an offer of what changed that an earlier build left owed. This pair stays last.
        app.launchArguments += ["-xenon.notes.owed", "NO"]
        app.launch()
    }

    override func tearDown() {
        listener?.cancel()
    }

    func testAddressFloatsOverWebContent() throws {
        let page = try openReadingFixture()
        let address = app.textFields.firstMatch
        // The page starts below the status band and runs to the window's far edge.
        XCTAssertEqual(page.frame.maxY, app.frame.maxY, accuracy: 1)
        XCTAssertTrue(page.frame.contains(CGPoint(x: address.frame.midX, y: address.frame.midY)))
        // A page that made room for the address would end at the field's far edge.
        let taken = address.frame.midY < page.frame.midY
            ? address.frame.maxY - page.frame.minY : page.frame.maxY - address.frame.minY
        let measured = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Viewport '")).firstMatch
        let runsUnderTheAddress = NSPredicate { _, _ in
            guard measured.exists, let viewport = Double(measured.label.dropFirst("Viewport ".count)) else { return false }
            return viewport > page.frame.height - taken
        }
        let settled = XCTNSPredicateExpectation(predicate: runsUnderTheAddress, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
    }

    func testAScreenTallPageIsAsTallAsWhatShows() throws {
        // An unpinned page fills the window and starts inset, so `100vh` matches the full window height.
        let page = try openReadingFixture()
        XCTAssertEqual(page.frame.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(page.frame.height, app.frame.height, accuracy: 1)
        assertVHMatchesWindow(in: page, zoom: 100)
    }

    func testZoomPickerReflectsTheSitesZoom() throws {
        let page = try openReadingFixture()
        func chooseSiteZoom(_ value: String) {
            app.buttons["Xenon menu"].tap()
            app.buttons["Website Settings"].tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page Zoom'")).firstMatch.tap()
            app.buttons[value].tap()
            app.buttons["Close"].firstMatch.tap()
        }
        chooseSiteZoom("125%")
        assertVHMatchesWindow(in: page, zoom: 125)
        app.buttons["Xenon menu"].tap()
        app.buttons["Page Zoom"].tap()
        let selected = app.buttons["125%"].isSelected
        app.buttons["125%"].tap()
        chooseSiteZoom("Default")
        XCTAssertTrue(selected, "The menu must mark the 125% active on the page")
    }

    func testAZoomedPageIsLaidOutSmallerAndStillAsTallAsWhatShows() throws {
        let page = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        app.buttons["Page Zoom"].tap()
        app.buttons["125%"].tap()
        assertVHMatchesWindow(in: page, zoom: 125)
    }

    func testAPageWithNoBarOfItsOwnKeepsItsPlaceWhenTheToolbarsTuck() throws {
        // Even with Move Buttons Clear of Camera on, a page with no pinned bar of its own fills the
        // window and keeps its frame and `100vh` unchanged when the toolbars tuck.
        app.terminate()
        app.launchArguments += ["-xenon.toolbars.clearCamera.open", "YES"]
        app.launch()
        let page = try openReadingFixture()
        XCTAssertEqual(page.frame.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(page.frame.height, app.frame.height, accuracy: 1)
        assertVHMatchesWindow(in: page, zoom: 100)
        page.swipeUp()
        XCTAssertTrue(app.buttons["Show toolbars"].waitForExistence(timeout: 5))
        XCTAssertEqual(page.frame.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(page.frame.height, app.frame.height, accuracy: 1)
        assertVHMatchesWindow(in: page, zoom: 100)
    }

    func testScrollingDownTucksTheToolbarsAndScrollingUpReturnsThem() throws {
        // Unfolded defaults Move Buttons Clear of Camera off; enable it to exercise the sliding top band.
        app.terminate()
        app.launchArguments += ["-xenon.toolbars.clearCamera.open", "YES"]
        app.launch()
        let page = try openReadingFixture(path: "pinned")
        let tabs = app.buttons["Tabs"].firstMatch
        // A page with a bar of its own starts below the status band, takes it while the toolbars are away,
        // and gives it back.
        let band = page.frame.minY
        XCTAssertGreaterThan(band, app.frame.minY)
        XCTAssertTrue(page.staticTexts["Screen 0 at 100%"].waitForExistence(timeout: 5))
        func pageSettles(at top: CGFloat) -> Bool {
            let there = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in abs(page.frame.minY - top) < 1 },
                                                  object: nil)
            return XCTWaiter.wait(for: [there], timeout: 5) == .completed
        }
        page.swipeUp()
        XCTAssertTrue(app.buttons["Show toolbars"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.textFields.firstMatch.exists)
        XCTAssertTrue(pageSettles(at: app.frame.minY))
        page.swipeDown()
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields.firstMatch.isHittable)
        XCTAssertTrue(pageSettles(at: band))
    }

    func testDraggingTheButtonPillMovesItToTheOtherEdge() {
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        // The pill keeps its place between launches, so the test moves it from whichever edge it is on.
        let startedOnRight = handle.frame.midX > app.frame.midX
        let target = app.coordinate(withNormalizedOffset: CGVector(dx: startedOnRight ? 0.1 : 0.9, dy: 0.5))
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: target)
        let crossed = NSPredicate { _, _ in handle.exists && (handle.frame.midX > self.app.frame.midX) != startedOnRight }
        let moved = XCTNSPredicateExpectation(predicate: crossed, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.isHittable)
    }

    func testTappingTheButtonPillsHandleHidesTheToolbars() throws {
        _ = try openReadingFixture()
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        handle.tap()
        XCTAssertTrue(app.buttons["Show toolbars"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Tabs"].firstMatch.isHittable)
    }

    func testSwipingAcrossTheAddressFieldSelectsThePreviousTab() throws {
        let article = try openReadingFixture().staticTexts["Long article"]
        openPrivateTab()
        XCTAssertTrue(app.staticTexts["Private Browsing"].waitForExistence(timeout: 5))
        // A new tab starts with its address being typed; the swipe belongs to the address at rest.
        app.buttons["Cancel"].tap()
        app.textFields.firstMatch.swipeRight()
        XCTAssertTrue(article.waitForExistence(timeout: 5))
    }

    func testTabOverviewSelectsAndClosesAPrivateTab() throws {
        let page = try openReadingFixture()
        let pageWidth = page.frame.width
        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        let overview = app.buttons["Close tab overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(app.scrollViews["browser.previewGrid"].frame.width, pageWidth - 2)
        let privateTab = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(privateTab.images["browser.pagePreview"].waitForExistence(timeout: 5))
        privateTab.tap()
        XCTAssertTrue(overview.waitForNonExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["Long article"].exists)
        tabs.tap()
        app.buttons["Close private tab, Reading fixture"].firstMatch.tap()
        XCTAssertTrue(privateTab.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New private tab"].exists)
    }

    func testSwipingTheTabOverviewMovesBetweenThePrivateAndTheRegularTabs() {
        app.buttons["Tabs"].firstMatch.tap()
        let done = app.buttons["Close tab overview"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        app.scrollViews["browser.previewGrid"].swipeRight()
        // A page with no tabs says what it is for, and has no tab to go back to.
        let purpose = "Private tabs stay out of your history, and their cookies go when you close them."
        XCTAssertTrue(app.staticTexts[purpose].waitForExistence(timeout: 5))
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        app.scrollViews["browser.previewGrid"].swipeLeft()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
    }

    func testSwipingATabsCardAwayClosesTheTab() throws {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        let card = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.swipeLeft()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        // The swipe took the card and did not turn the page: the private tabs are still up, now empty.
        XCTAssertTrue(app.buttons["New private tab"].exists)
    }

    func testALongPressOnDoneOffersToCloseThePagesTabs() throws {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        let done = app.buttons["Close tab overview"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.press(forDuration: 1)
        let closeAll = app.buttons["Close Private Tab"].firstMatch
        XCTAssertTrue(closeAll.waitForExistence(timeout: 5))
        closeAll.tap()
        // It asks first, under the same words.
        XCTAssertTrue(app.staticTexts["Close Private Tab?"].waitForExistence(timeout: 5))
        closeAll.tap()
        XCTAssertTrue(app.buttons["Private tab, Reading fixture"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    func testClosingTheLastTabLeavesNoTabsUntilOneIsOpened() {
        app.buttons["Tabs"].firstMatch.tap()
        let done = app.buttons["Close tab overview"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.press(forDuration: 1)
        // However many tabs an earlier session left on the page.
        let wording = NSPredicate(format: "label == 'Close Tab' OR label MATCHES 'Close All [0-9]+ Tabs'")
        let closeAll = app.buttons.matching(wording).firstMatch
        XCTAssertTrue(closeAll.waitForExistence(timeout: 5))
        closeAll.tap()
        closeAll.tap()
        // No start page takes their place, and there is no tab to go back to.
        let empty = app.staticTexts["No Tabs"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        app.buttons["New tab"].firstMatch.tap()
        XCTAssertTrue(empty.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
    }

    func testTheStartPageShowsTheSectionsChosenForIt() {
        // The choice is given to this launch alone, so it is not left behind for the next test.
        app.terminate()
        app.launchArguments += ["-xenon.start.sections", "recentlyClosed"]
        app.launch()
        openPrivateTab()
        let customize = app.buttons["Customize start page"]
        XCTAssertTrue(customize.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Add favorite"].exists)
        // Its own button opens the choice, where Favorites waits to be shown again.
        customize.tap()
        XCTAssertTrue(app.navigationBars["Start Page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Show Favorites"].exists)
    }

    func testAnUpdateOffersWhatChangedOnTheStartPageUntilTheOfferIsClosed() {
        app.terminate()
        app.launchArguments[app.launchArguments.count - 1] = "YES"
        app.launch()
        let offer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'What’s New in Xenon'")).firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        app.buttons["Close What’s New"].tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
    }

    func testReturnOpensTheCompletedLocalService() throws {
        let url = try readingFixture(title: "Local service")
        let host = "127.0.0.1:\(try XCTUnwrap(url.port))"
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: 5))
        openTab(named: "New Tab")
        let address = app.textFields.firstMatch
        address.typeText(String(host.dropLast()))
        XCTAssertTrue(app.buttons[host + ", " + host].waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, host)
        address.typeText("\n")
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: 5))
    }

    func testTypingAnAddressSuggestsASiteToOpen() {
        // A private tab asks no search engine, so the site comes from the list Xenon ships.
        openPrivateTab()
        app.textFields.firstMatch.typeText("wikip")
        XCTAssertTrue(app.buttons["Wikipedia, wikipedia.org"].waitForExistence(timeout: 5))
    }

    func testPrivateAddressSuggestionsOmitRegularVisits() throws {
        let title = "Regular suggestion fixture"
        let url = try readingFixture(title: title)
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Long article"].waitForExistence(timeout: 5))
        app.buttons["Xenon menu"].tap()
        app.buttons["Tab Actions"].tap()
        app.buttons["Close Tab"].tap()
        openTab(named: "New Tab")
        app.textFields.firstMatch.typeText(title)
        let visit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                                     title, "127.0.0.1")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: 5), "The regular visit is offered in a regular tab")

        let cancel = app.buttons["Cancel"]
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        openPrivateTab()
        app.textFields.firstMatch.typeText(title)
        XCTAssertTrue(app.buttons[title + ", Search"].waitForExistence(timeout: 5))
        XCTAssertFalse(visit.exists, "The regular visit must never be offered in a private tab")
    }

    func testPrivateAddressKeepsItsAccessibleStateWhileTyping() {
        openPrivateTab()
        let address = app.textFields.firstMatch
        address.typeText("wikip")
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH 'wikip'"), object: address)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 5), .completed)
        XCTAssertEqual(address.label, "Address, Private Browsing")
    }

    func testEditingAFailedDestinationKeepsTheAttemptedAddress() throws {
        let url = try readingFixture().appendingPathComponent("unreachable")
        openPrivateTab()
        openAddress(url.absoluteString)
        XCTAssertTrue(app.staticTexts["Couldn’t Open Page"].waitForExistence(timeout: 5))

        let edit = app.buttons["Edit Address"]
        XCTAssertTrue(edit.exists, "A failed navigation offers to edit its address")
        edit.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, url.absoluteString)
    }

    func testReaderExplainsWhenThePageHasNoArticle() throws {
        let page = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        app.buttons["Show Reader"].tap()

        XCTAssertTrue(app.staticTexts["Reader isn’t available for this page."].waitForExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["Long article"].exists)
    }

    func testLeavingReaderRestoresTheOriginalPageScrollPosition() throws {
        let page = try openReadingFixture(path: "reader-scroll")
        let prefix = "Scroll position "
        let position = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        let savedPosition = page.staticTexts[prefix + String(Self.readerFixtureScroll)]
        XCTAssertTrue(savedPosition.waitForExistence(timeout: 5), "The live fixture must reach its starting scroll position")

        app.buttons["Xenon menu"].tap()
        app.buttons["Show Reader"].tap()
        XCTAssertTrue(position.waitForNonExistence(timeout: 5))
        app.buttons["Xenon menu"].tap()
        app.buttons["Hide Reader"].tap()

        XCTAssertTrue(savedPosition.waitForExistence(timeout: 5),
                      "Reader must restore the original page’s scroll position")
    }

    func testTranslationFailureLeavesThePageAndFormAvailable() throws {
        let url = try readingFixture(onlyAForm: true)
        openPrivateTab()
        openAddress(url.absoluteString)
        let page = app.webViews.firstMatch
        let note = page.textFields["Fixture note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Keep this note")
        app.buttons["Xenon menu"].tap()
        let translate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Translate to ")).firstMatch
        translate.tap()

        XCTAssertTrue(app.staticTexts["Couldn’t translate page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Retry Translation"].exists)
        XCTAssertTrue(note.isHittable)
        XCTAssertEqual(note.value as? String, "Keep this note")
    }

    func testTheStartPageStaysInUseWhileTheAddressHasTheKeyboard() {
        // A new tab opens with the keyboard up, and nothing lies over its start page.
        openPrivateTab()
        app.buttons["Add favorite"].firstMatch.tap()
        XCTAssertTrue(app.textFields["URL"].waitForExistence(timeout: 5))
    }

    func testSettingsSurface() {
        let menu = app.buttons["Xenon menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()

        // Settings is a sheet over the page, closed with its checkmark.
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
        app.buttons["Search"].tap()
        XCTAssertTrue(app.buttons["DuckDuckGo"].waitForExistence(timeout: 3))

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad settings"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // About opens the legal notices and the licence the app ships with.
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Privacy & Security"].swipeUp()
        app.buttons["About"].tap()
        app.buttons["License"].tap()
        XCTAssertTrue(app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'GNU General Public License v3, with no warranty'"))
            .firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].waitForExistence(timeout: 3))
    }

    func testSecondPaneBookmarkKeepsTheFirstFormAndScroll() throws {
        app.terminate()
        app.launchArguments += ["-xenon.pill.buttons", "tabs,bookmarks,newPrivateTab"]
        app.launch()
        let url = try readingFixture(title: "Saved section")
        app.buttons["New Private Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        openAddress(url.absoluteString + "saved")
        XCTAssertTrue(app.webViews.staticTexts["Saved destination"].waitForExistence(timeout: 5))
        app.buttons["Xenon menu"].tap()
        app.buttons["Add Bookmark"].tap()
        app.webViews.links["Continue"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: 5))
        app.buttons["New Private Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        openAddress(url.absoluteString + "primary")
        XCTAssertTrue(app.webViews.staticTexts["Primary page"].waitForExistence(timeout: 5))
        app.buttons["Tabs"].firstMatch.tap()
        app.buttons["Private tab, Companion"].firstMatch.press(forDuration: 1)
        app.buttons["Open in Split View"].tap()
        let second = app.buttons.matching(identifier: "Bookmarks").element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        app.webViews.buttons["Edit note"].tap()
        let marker = app.webViews.staticTexts["Edited at 320"]
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        second.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved section'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let target = app.webViews.staticTexts["Saved destination"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(target.frame.midX, app.frame.midX)
        XCTAssertTrue(marker.exists)
        XCTAssertLessThan(marker.frame.midX, app.frame.midX)
        XCTAssertEqual(app.webViews.textFields["Note"].value as? String, "Edited")
    }

    func testSecondPaneWebsiteSettingsReportItsPrivatePage() throws {
        let url = try readingFixture(title: "Companion fixture")
        openPrivateTab()
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: 5))
        openTab(named: "New Tab")
        openAddress(url.absoluteString + "primary")
        XCTAssertTrue(app.webViews.staticTexts["Primary page"].waitForExistence(timeout: 5))
        app.buttons["Tabs"].firstMatch.tap()
        app.scrollViews["browser.previewGrid"].swipeRight()
        app.buttons["Private tab, Companion fixture"].firstMatch.press(forDuration: 1)
        app.buttons["Open in Split View"].tap()
        let right = app.buttons.matching(identifier: "Xenon menu").element(boundBy: 1)
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        right.tap()
        app.buttons["Website Settings"].tap()
        XCTAssertTrue(app.navigationBars["Website Settings"].waitForExistence(timeout: 5))
        let report = app.buttons["Report a Problem with This Page"]
        for _ in 0..<2 where !report.isHittable { app.collectionViews.firstMatch.swipeUp() }
        report.tap()
        XCTAssertTrue(app.navigationBars["Report a Problem"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Private tab: site address and page screenshot are omitted."].exists)
    }

    func testWebsiteSettingsPanel() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        let settings = app.buttons["Website Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()

        // The site's own switches, and the way into the filter lists.
        XCTAssertTrue(app.switches["Content Blockers"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Request Desktop Website"].exists)
        XCTAssertTrue(app.buttons["Show protection details"].exists)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad website settings"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // Opening Page Problem feedback from a Private tab omits site sharing and page screenshot.
        let reportButton = app.buttons["Report a Problem with This Page"]
        let sheetList = app.collectionViews.firstMatch
        for _ in 0..<2 where !reportButton.exists {
            sheetList.swipeUp()
        }
        XCTAssertTrue(reportButton.waitForExistence(timeout: 3))
        reportButton.tap()
        XCTAssertTrue(app.navigationBars["Report a Problem"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Private tab: site address and page screenshot are omitted."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["What went wrong?, Choose"].exists || app.staticTexts["What went wrong?"].exists)
        XCTAssertFalse(app.buttons["Attach Current Page Screenshot"].exists)
    }

    func testSettingsAboutOpensGeneralFeedbackSheet() {
        app.buttons["Xenon menu"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
        app.buttons["Privacy & Security"].swipeUp()
        app.buttons["About"].tap()
        XCTAssertTrue(app.buttons["Send Feedback"].waitForExistence(timeout: 3))
        app.buttons["Send Feedback"].tap()
        XCTAssertTrue(app.navigationBars["Send Feedback"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Area"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Include Browser Diagnostics"].exists)
    }

    private func assertVHMatchesWindow(in page: XCUIElement, zoom: Int, file: StaticString = #filePath,
                                       line: UInt = #line) {
        let measured = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'VH '")).firstMatch
        let expected = app.frame.height
        let suffix = " at \(zoom)%"
        let matches = NSPredicate { _, _ in
            guard measured.exists, measured.label.hasSuffix(suffix) else { return false }
            let raw = measured.label.dropFirst("VH ".count).dropLast(suffix.count)
            guard let vh = Double(raw) else { return false }
            return abs(vh - expected) <= 2
        }
        let settled = XCTNSPredicateExpectation(predicate: matches, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed, file: file, line: line)
    }

    /// Loads the scrollable fixture in a new private tab and returns its web view.
    private func openReadingFixture(path: String = "") throws -> XCUIElement {
        let url = try readingFixture()
        openPrivateTab()
        // A new tab starts with its address focused.
        openAddress(url.absoluteString + path)
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Long article"].waitForExistence(timeout: 5))
        return page
    }

    private func openPrivateTab() {
        openTab(named: "New Private Tab")
    }

    private func openTab(named title: String) {
        app.buttons["Xenon menu"].tap()
        app.buttons["Tab Actions"].tap()
        app.buttons[title].tap()
        waitForAddressKeyboard()
    }

    private func openAddress(_ address: String) {
        let field = app.textFields.firstMatch
        field.typeText(address)
        // The resolver must have consumed the entire edit before Return submits it.
        XCTAssertTrue(app.buttons[address + ", Open Address"].waitForExistence(timeout: 5))
        field.typeText("\n")
    }

    private func waitForAddressKeyboard() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    private func readingFixture(title: String = "Reading fixture", onlyAForm: Bool = false) throws -> URL {
        // A real, scrollable document exercises WebKit's pan gesture and viewport.
        // Bind to loopback so the test owns its page on every simulator.
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = expectation(description: "Reading fixture is listening")
        let queue = DispatchQueue(label: "XenonUITests.readingPage")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        let html = onlyAForm ? """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <main style="padding:64px 20px">
          <input aria-label="Fixture note" type="text" value="Keep this note">
        </main>
        """ : """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(title)</title><main style="height:400vh;padding-top:20vh">
        <p>Long article</p><p id="height"></p><p id="screen"></p><p id="vhHeight"></p><i id="vh" style="position:absolute;height:100vh"></i></main>
        <script>function measure(){document.getElementById('height').textContent='Viewport '+Math.round(visualViewport.height)
        document.getElementById('screen').textContent='Screen '+Math.round(document.getElementById('vh').offsetHeight-innerHeight)+' at '+Math.round(visualViewport.scale*100)+'%'
        document.getElementById('vhHeight').textContent='VH '+Math.round(document.getElementById('vh').offsetHeight*visualViewport.scale)+' at '+Math.round(visualViewport.scale*100)+'%'}
        if(location.pathname=='/saved'){
          const main=document.querySelector('main');
          main.insertAdjacentHTML('afterbegin','<p>Saved destination</p><a href="/companion">Continue</a>');
        }
        if(location.pathname=='/companion')document.title='Companion';
        if(location.pathname=='/primary'){
          const main=document.querySelector('main');
          main.insertAdjacentHTML('beforeend','<aside style="position:fixed;top:100px;left:20px"><input aria-label="Note" value="Initial"><button>Edit note</button><p id="report"></p></aside>');
          const note=main.querySelector('aside input'), report=document.querySelector('#report');
          const show=()=>report.textContent=note.value+' at '+Math.round(scrollY);
          main.querySelector('button').onclick=()=>{note.value='Edited';scrollTo(0,320);show()};
          addEventListener('scroll', show);
        }
        if(location.pathname=='/pinned')document.body.insertAdjacentHTML('afterbegin','<header style="position:fixed;top:0;left:0;right:0;height:44px;background:#ddd">Site bar</header>')
        if(location.pathname=='/reader-scroll'){
          const main=document.querySelector('main');
          main.insertAdjacentHTML('afterbegin','<article><p>A long paragraph that gives Reader the prose it needs to identify and display the article.</p></article>');
          const position=document.createElement('p');
          position.style='position:fixed;top:70px;right:16px';
          document.body.append(position);
          const markPosition=()=>position.textContent='Scroll position '+Math.round(scrollY);
          addEventListener('scroll',markPosition);
          addEventListener('load',()=>requestAnimationFrame(()=>{
            scrollTo({top:\(Self.readerFixtureScroll),behavior:'instant'});
            markPosition();
          }),{once:true});
        }
        measure();visualViewport.addEventListener('resize',measure);new ResizeObserver(measure).observe(document.getElementById('vh'))</script>
        """
        func response(for html: String) -> Data {
            Data("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)".utf8)
        }
        let article = response(for: html)
        let primary = html.replacingOccurrences(of: "<title>\(title)</title>", with: "<title>Primary fixture</title>")
            .replacingOccurrences(of: "Long article", with: "Primary page</p><p><input value='Keep this note'>")
        let primaryResponse = response(for: primary)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { request, _, _, _ in
                if let request, String(decoding: request, as: UTF8.self).hasPrefix("GET /unreachable ") {
                    connection.cancel()
                    return
                }
                let isPrimary = request?.starts(with: "GET /primary ".utf8) == true
                connection.send(content: isPrimary ? primaryResponse : article, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        self.listener = listener
        listener.start(queue: queue)
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/"))
    }
}
