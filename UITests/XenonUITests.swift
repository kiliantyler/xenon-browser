import XCTest

final class XenonUITests: XCTestCase {
    private static let fixtureScroll = 320
    private var app: XCUIApplication!
    private var origin: LocalPageFixture?

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        // A previous run may have left a regular tab pointing at its retired loopback server.
        // NSArgumentDomain reads <5b5d> as Data containing the encoded empty array.
        app.launchArguments += ["-browser.session.v1", "<5b5d>", "-browser.history.v1", "<5b5d>",
                                "-browser.bookmarks.v1", "<5b5d>", "-browser.readingList.v1", "<5b5d>"]
        // Gestures depend on the layout and hiding mode, whatever an earlier session chose.
        app.launchArguments += ["-xenon.toolbars.hide", "When scrolling down", "-xenon.toolbars.hide.open", "When scrolling down",
                                "-xenon.tabs.layout", "Stack", "-xenon.search.suggestions", "NO",
                                "-xenon.address.fillIn", "YES"]
        // The UI suite uses only bundled rules and its loopback fixtures.
        app.launchArguments += ["-xenon.filters.checked", String(Date.distantFuture.timeIntervalSince1970)]
        app.launchArguments += ["-xenon.walkthrough.seen", "YES"]
        // No test meets an offer of what changed that an earlier build left owed. This pair stays last.
        app.launchArguments += ["-xenon.notes.owed", "NO"]
        app.launch()
    }

    override func tearDown() {
        origin = nil
    }

    func testAddressFloatsOverWebContent() throws {
        let page = try openReadingFixture()
        let address = app.textFields.firstMatch
        // The page starts below the status band and runs to the window's far edge, behind the address. Only
        // its own fixed bars stop short of the address.
        XCTAssertEqual(page.frame.maxY, app.frame.maxY, accuracy: 1)
        XCTAssertTrue(page.frame.contains(CGPoint(x: address.frame.midX, y: address.frame.midY)))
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
            chooseMenuItem("More Page Tools", "Website Settings")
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
        // Default names the zoom every site gets.
        chooseSiteZoom("Default (100%)")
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

    @MainActor func testSwitchingAppsKeepsTheTopOfThePageBelowTheStatusBar() throws {
        XCUIDevice.shared.orientation = .portrait
        let url = try readingFixture()
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        let article = app.webViews.firstMatch.staticTexts["Long article"]
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        let top = article.frame.minY
        // The Duo can keep a window visible over Home. Switch to another app and
        // confirm that this scene really left the foreground before returning.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        XCTAssertEqual(article.frame.minY, top, accuracy: 1, "App switching must preserve the page's top inset")
    }

    func testSafeAreaPaddingDoesNotMoveTheArticleWhenToolbarsHideAndReturn() throws {
        let page = try openReadingFixture(path: "safe-area")
        let article = page.staticTexts["Long article"]
        let scroll = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Scroll position '")).firstMatch
        // Remove the actual scroll distance from the on-screen movement, including any deceleration.
        func articleTop() throws -> CGFloat {
            let offset = try XCTUnwrap(Double(scroll.label.dropFirst("Scroll position ".count)))
            return article.frame.minY + offset
        }
        // At the very top JS reports zero even while the native scroll view is inset.
        XCTAssertTrue(page.staticTexts["Scroll position \(Self.fixtureScroll)"].waitForExistence(timeout: 5))
        let shown = try articleTop()
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let end = start.withOffset(CGVector(dx: 0, dy: -120))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.buttons["Show toolbars"].waitForExistence(timeout: 5))
        let tucked = try articleTop()
        end.press(forDuration: 0.05, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.waitForExistence(timeout: 5))
        let returned = try articleTop()
        XCTAssertEqual(tucked, shown, accuracy: 2)
        XCTAssertEqual(returned, tucked, accuracy: 2)
    }

    func testScrollingDownTucksTheToolbarsAndScrollingUpReturnsThem() throws {
        // Unfolded defaults Move Buttons Clear of Camera off; enable it to exercise the sliding top band.
        app.terminate()
        app.launchArguments += ["-xenon.toolbars.clearCamera.open", "YES"]
        app.launch()
        let page = try openReadingFixture(path: "pinned")
        let tabs = app.buttons["Tabs"].firstMatch
        // WebKit can keep the web view full-height while moving its fixed
        // header below the status area. Measure the site bar itself.
        let header = page.staticTexts["Site bar"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let band = header.frame.minY
        XCTAssertGreaterThan(band, app.frame.minY)
        if #available(iOS 26, *) {
            // 100vh stays at the window height. The visible viewport runs from the site's bar, below the band,
            // to its tab bar, above whatever the toolbars take of the bottom edge.
            assertVHMatchesWindow(in: page, zoom: 100)
            let tabBar = page.buttons["Deals"]
            let screen = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Screen '")).firstMatch
            let spansTheBars = NSPredicate { _, _ in
                let covered = Int((self.app.frame.height - (tabBar.frame.maxY - header.frame.minY)).rounded())
                return screen.exists && screen.label == "Screen \(covered) at 100%"
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: spansTheBars, object: nil)],
                                          timeout: 5), .completed,
                           "\(screen.label) between a site bar at \(header.frame) and a tab bar at \(tabBar.frame)")
        } else {
            XCTAssertTrue(page.staticTexts["Screen 0 at 100%"].waitForExistence(timeout: 5))
        }
        func pageSettles(at top: CGFloat) -> Bool {
            let there = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in abs(header.frame.minY - top) < 1 },
                                                  object: nil)
            return XCTWaiter.wait(for: [there], timeout: 5) == .completed
        }
        page.swipeUp()
        XCTAssertTrue(app.buttons["Show toolbars"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.textFields.firstMatch.exists)
        XCTAssertTrue(pageSettles(at: app.frame.minY))
        XCTAssertTrue(page.staticTexts["Screen 0 at 100%"].waitForExistence(timeout: 5))
        page.swipeDown()
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields.firstMatch.isHittable)
        XCTAssertTrue(pageSettles(at: band))
    }

    func testASitesBottomTabBarStandsAboveTheAddressAndTakesTaps() throws {
        // The pill stands as low on its edge as it goes, where it is nearest the site's tab bar.
        let page = try openTabBarFixture(["-xenon.pill.bottom", "NO", "-xenon.pill.onRight", "NO", "-xenon.pill.fraction", "1"])
        let address = app.textFields.firstMatch
        let deals = page.buttons["Deals"]
        XCTAssertTrue(deals.frame.minX < address.frame.midX && address.frame.midX < deals.frame.maxX,
                      "The fixture's middle tab must share the address's column")
        let clear = NSPredicate { _, _ in deals.frame.maxY <= address.frame.minY }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: clear, object: nil)], timeout: 5),
                       .completed, "The site's tab bar lies under the address")
        assertTheSitesTabsTakeTaps(in: page)
        // Where WebKit takes obscured insets the page keeps the window's height while its bar stands clear.
        // Earlier systems end the page above the controls instead.
        if #available(iOS 26, *) { assertVHMatchesWindow(in: page, zoom: 100) }
    }

    func testASitesBottomTabBarStandsAboveAButtonBarAlongTheBottomEdge() throws {
        // The address stands a row above the button bar, and the site's tab bar above both.
        let page = try openTabBarFixture(["-xenon.pill.bottom", "YES", "-xenon.address.beside", "NO"])
        let address = app.textFields.firstMatch, buttons = app.buttons["Tabs"].firstMatch
        let deals = page.buttons["Deals"]
        XCTAssertLessThan(address.frame.maxY, buttons.frame.minY, "The fixture must stack the address on the button bar")
        let clear = NSPredicate { _, _ in deals.frame.maxY <= min(address.frame.minY, buttons.frame.minY) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: clear, object: nil)], timeout: 5),
                       .completed, "The site's tab bar lies under the address or the button bar")
        assertTheSitesTabsTakeTaps(in: page)
    }

    func testASitesBottomTabBarTakesTheBottomEdgeWhileTheControlsAreMovedAside() throws {
        let page = try openTabBarFixture(["-xenon.pill.bottom", "NO", "-xenon.pill.onRight", "YES", "-xenon.pill.fraction", "1"])
        let address = app.textFields.firstMatch, deals = page.buttons["Deals"]
        let lifted = NSPredicate { _, _ in deals.frame.maxY <= address.frame.minY }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: lifted, object: nil)], timeout: 5),
                       .completed, "The fixture must start with the site's tab bar held above the address")
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Move Aside")
        // With the address at the top, nothing of Xenon's is left for the site's bar to stand clear of.
        let lowered = NSPredicate { _, _ in
            address.frame.midY < self.app.frame.midY && abs(deals.frame.maxY - self.app.frame.maxY) < 1
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: lowered, object: nil)], timeout: 5),
                       .completed, "The site's tab bar stays lifted at \(deals.frame) with the address at \(address.frame)")
        assertTheSitesTabsTakeTaps(in: page)
    }

    func testHiddenToolbarsLeaveAnEdgeNubClearOfASitesBarsWithTheButtonsLowOnTheLeftEdge() throws {
        try assertHiddenToolbarsLeaveAnEdgeNub(["-xenon.pill.onRight", "NO", "-xenon.pill.fraction", "1"])
    }

    func testHiddenToolbarsLeaveAnEdgeNubClearOfASitesBarsWithTheButtonsHighOnTheRightEdge() throws {
        try assertHiddenToolbarsLeaveAnEdgeNub(["-xenon.pill.onRight", "YES", "-xenon.pill.fraction", "0"])
    }

    func testHiddenToolbarsLeaveAnEdgeNubClearOfASitesBarsWithTheControlsMovedAside() throws {
        try assertHiddenToolbarsLeaveAnEdgeNub(["-xenon.pill.onRight", "YES", "-xenon.pill.fraction", "1"], aside: true)
    }

    func testPullingTheEdgeNubInwardBringsTheToolbarsBack() throws {
        _ = try openTabBarFixture(["-xenon.pill.bottom", "NO", "-xenon.pill.onRight", "YES", "-xenon.pill.fraction", "1"])
        let nub = try hideToolbarsWithTheHandle()
        let start = nub.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Lifting this far from the nub is no tap on it.
        let inward: CGFloat = nub.frame.midX > app.frame.midX ? -160 : 160
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: inward, dy: 0)))
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields.firstMatch.isHittable)
    }

    func testTheEdgeNubMovesAndTheButtonsComeOutWhereItIsPutDown() throws {
        // The buttons keep their place between launches, and a launch argument would pin it, so the nub is
        // moved from wherever it stands.
        _ = try openTabBarFixture(["-xenon.pill.bottom", "NO"])
        let nub = try hideToolbarsWithTheHandle()
        let middle = CGVector(dx: 0.5, dy: 0.5)
        assertTheNubStaysWhereItIsPutDownAlongItsEdge(nub)
        // Put down across the page, it takes the other edge at the height it had.
        let second = nub.frame
        let startedOnRight = second.midX > app.frame.midX
        let lift = nub.coordinate(withNormalizedOffset: middle)
        let far = app.frame.width * (startedOnRight ? 0.2 : 0.8) - second.midX
        lift.press(forDuration: 0.05, thenDragTo: lift.withOffset(CGVector(dx: far, dy: 0)))
        let crossed = NSPredicate { _, _ in
            nub.exists && (nub.frame.midX > self.app.frame.midX) != startedOnRight
                && abs(nub.frame.midY - second.midY) < 30
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: crossed, object: nil)], timeout: 5),
                       .completed, "The nub rests at \(nub.frame), put down across the page from \(second)")
        // The buttons come out where the nub stands.
        let stood = nub.frame
        nub.coordinate(withNormalizedOffset: middle).tap()
        let back = app.buttons["Back"].firstMatch, tabs = app.buttons["Tabs"].firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.frame.midX > app.frame.midX, stood.midX > app.frame.midX,
                       "The buttons came out on the edge the nub left")
        XCTAssertEqual((back.frame.minY + tabs.frame.maxY) / 2, stood.midY, accuracy: 30,
                       "The buttons came out away from where the nub stood")
    }

    func testTheEdgeNubOfControlsMovedAsideStaysWhereItIsPutDown() throws {
        // Put down, the controls go back to their own place, where the address takes other room than it did
        // moved aside.
        _ = try openTabBarFixture(["-xenon.pill.bottom", "NO"])
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let rested = handle.frame
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Move Aside")
        let aside = NSPredicate { _, _ in handle.exists && handle.frame != rested }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: aside, object: nil)], timeout: 5),
                       .completed, "The buttons stay where they rested")
        assertTheNubStaysWhereItIsPutDownAlongItsEdge(try hideToolbarsWithTheHandle())
    }

    private func assertTheNubStaysWhereItIsPutDownAlongItsEdge(_ nub: XCUIElement, file: StaticString = #filePath,
                                                               line: UInt = #line) {
        let first = nub.frame
        let along: CGFloat = first.midY > app.frame.midY ? -200 : 200
        let grip = nub.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: along)))
        let moved = NSPredicate { _, _ in nub.exists && abs(nub.frame.midY - (first.midY + along)) < 30 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5),
                       .completed, "The nub rests at \(nub.frame), put down \(along)pt along its edge from \(first)",
                       file: file, line: line)
    }

    /// Opens a page that does not scroll and pins a header and a tab bar of its own, with Xenon's buttons
    /// where `layout` puts them, whatever an earlier session chose.
    private func openTabBarFixture(_ layout: [String]) throws -> XCUIElement {
        app.terminate()
        app.launchArguments += layout
        app.launch()
        return try openReadingFixture(path: "tabbar")
    }

    private func assertTheSitesTabsTakeTaps(in page: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for name in ["Shop", "Deals", "Account"] {
            page.buttons[name].tap()
            XCTAssertTrue(page.staticTexts["Chose " + name].waitForExistence(timeout: 5),
                          "The site's \(name) tab takes no tap", file: file, line: line)
        }
    }

    /// Hidden with the buttons where `layout` rests them, or moved `aside` from there, the toolbars leave the
    /// site's bars alone: the tab bar takes the bottom edge, and the nub stands between the site's rows on the
    /// edge the buttons stood on, where a tap on it brings the toolbars back to a page that cannot scroll.
    private func assertHiddenToolbarsLeaveAnEdgeNub(_ layout: [String], aside: Bool = false,
                                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let page = try openTabBarFixture(["-xenon.pill.bottom", "NO"] + layout)
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), file: file, line: line)
        if aside {
            let rested = handle.frame
            app.buttons["Xenon menu"].tap()
            chooseMenuItem("Move Aside")
            let moved = NSPredicate { _, _ in handle.exists && handle.frame != rested }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5),
                           .completed, "The buttons stay where they rested", file: file, line: line)
        }
        let onRight = handle.frame.midX > app.frame.midX
        let nub = try hideToolbarsWithTheHandle()
        let deals = page.buttons["Deals"], header = page.staticTexts["Site bar"]
        let returned = NSPredicate { _, _ in abs(deals.frame.maxY - page.frame.maxY) < 1 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: nil)], timeout: 5),
                       .completed, "The site's tab bar stays lifted with no toolbar under it", file: file, line: line)
        XCTAssertTrue(nub.frame.minY >= header.frame.maxY && nub.frame.maxY <= deals.frame.minY,
                      "The nub \(nub.frame) covers the site's header or tab bar", file: file, line: line)
        XCTAssertTrue(onRight ? nub.frame.maxX > app.frame.maxX - 6 : nub.frame.minX < app.frame.minX + 6,
                      "The nub \(nub.frame) left the edge the buttons stood on", file: file, line: line)
        assertTheSitesTabsTakeTaps(in: page, file: file, line: line)
        // The page does not scroll, so the nub is the way back. An element tap this close to an iPad's left
        // edge is sent to the system's edge grabber and lands elsewhere; a point on the nub reaches the app.
        nub.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.waitForExistence(timeout: 5),
                      "A tap on the nub brings no toolbars back", file: file, line: line)
        XCTAssertTrue(app.textFields.firstMatch.isHittable, file: file, line: line)
    }

    /// Sends the toolbars away with the pill's handle, as on a page that does not scroll, and returns what recalls them.
    private func hideToolbarsWithTheHandle() throws -> XCUIElement {
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        handle.tap()
        let nub = app.buttons["Show toolbars"]
        XCTAssertTrue(nub.waitForExistence(timeout: 5))
        return nub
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

    @MainActor
    func testTabsCanCloseAPageWhileItsRendererIsWaiting() throws {
        let requested = expectation(description: "Page JavaScript is waiting on the response")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let local = try LocalPageFixture { path in
            if path == "/wait" {
                requested.fulfill()
                if release.wait(timeout: .now() + 30) != .success { XCTFail("The tab waited for its renderer") }
                return ("text/plain", Data())
            }
            let html = """
            <title>Paused</title><script>
            const xhr = new XMLHttpRequest(); xhr.open('GET', '/wait', false); xhr.send();
            </script>
            """
            return ("text/html", Data(html.utf8))
        }
        origin = local
        openPrivateTab()
        openAddress(try local.url().absoluteString)
        wait(for: [requested], timeout: 15)
        app.buttons["Tabs"].firstMatch.tap()
        let close = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Close private tab,'")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 15), "A withheld snapshot must not block Tabs")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 15))
    }

    func testTabOverviewSelectsAndClosesAPrivateTab() throws {
        let page = try openReadingFixture()
        let pageWidth = page.frame.width
        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        let overview = app.scrollViews["browser.previewGrid"]
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(overview.frame.width, pageWidth - 2)
        XCTAssertFalse(app.buttons["Close tab overview"].exists, "The card itself opens the tab")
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
        let regular = app.buttons["Start Page"].firstMatch
        XCTAssertTrue(regular.waitForExistence(timeout: 5))
        // A drag across a card browses the stack. Drag the group page above its picker instead.
        let pager = app.scrollViews["browser.previewGrid"]
        let y = app.segmentedControls.firstMatch.frame.minY - pager.frame.minY - 12
        let left = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0))
            .withOffset(CGVector(dx: 0, dy: y))
        let right = left.withOffset(CGVector(dx: pager.frame.width * 0.6, dy: 0))
        left.press(forDuration: 0.05, thenDragTo: right)
        // A page with no tabs says what it is for, and has no tab to go back to.
        let purpose = "Private tabs stay out of your history, and their cookies go when you close them."
        XCTAssertTrue(app.staticTexts[purpose].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New private tab"].exists)
        right.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertTrue(app.buttons["New tab"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["Tabs"].firstMatch.tap()
        let start = app.buttons["Private tab, Start Page"].firstMatch
        let article = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        return (start, article)
    }

    @MainActor
    func testStackBrowsesSidewaysAndClosesTheCenteredTabUpward() throws {
        let (start, article) = try openTwoPrivateCards()
        XCTAssertEqual(start.frame.midX, app.frame.midX, accuracy: 2)
        start.swipeRight()
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        XCTAssertEqual(article.frame.midX, app.frame.midX, accuracy: 2)
        article.swipeUp()
        XCTAssertTrue(article.waitForNonExistence(timeout: 5))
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
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        pullPastFirstCard(card)
        XCTAssertTrue(app.staticTexts["Close Private Tab?"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        pullPastFirstCard(article)
        let confirm = app.alerts.buttons["Close All 2 Private Tabs"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(article.waitForNonExistence(timeout: 5))
        XCTAssertTrue(start.waitForNonExistence(timeout: 5))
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
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            waitForAddressKeyboard()
            XCTAssertGreaterThan(match.frame.width, field.frame.width / 2, "The match needs room for its title")
            XCTAssertLessThanOrEqual(match.frame.maxY, app.keyboards.firstMatch.frame.minY)
            XCTAssertTrue(match.isHittable)
        }
        match.tap()
        XCTAssertTrue(app.buttons["Tab options"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testTabActionsCanSelectAndCloseAStackCard() {
        openPrivateTab()
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Tabs"].firstMatch.tap()
        let options = app.buttons["Tab options"]
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        chooseMenuItem("Tab Actions", "Select Tabs")
        let card = app.buttons["Private tab, Start Page"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        options.tap()
        chooseMenuItem("Close 1 Tab")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New private tab"].isHittable)
    }

    func testSwipingATileLeftClosesTheTab() throws {
        try relaunch(overriding: "-xenon.tabs.layout", with: "Tiles")
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        let card = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.swipeLeft()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        // The swipe took the card and did not turn the page: the private tabs are still up, now empty.
        XCTAssertTrue(app.buttons["New private tab"].exists)
    }

    private func showCloseTabsShortcut(on title: String) {
        let add = app.buttons[title].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.press(forDuration: 1)
    }

    func testALongPressOnNewTabOffersToCloseThePagesTabs() throws {
        _ = try openReadingFixture()
        app.buttons["Tabs"].firstMatch.tap()
        showCloseTabsShortcut(on: "New private tab")
        let closeAll = app.buttons["Close Private Tab"].firstMatch
        XCTAssertTrue(closeAll.waitForExistence(timeout: 5))
        closeAll.tap()
        // It asks first, under the same words.
        XCTAssertTrue(app.staticTexts["Close Private Tab?"].waitForExistence(timeout: 5))
        closeAll.tap()
        XCTAssertTrue(app.buttons["Private tab, Reading fixture"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New private tab"].isHittable)
    }

    func testClosingTheLastTabLeavesNoTabsUntilOneIsOpened() {
        openSettingsFromEmptyOverview()
        app.buttons["Done"].tap()
        let empty = app.staticTexts["No Tabs"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        app.buttons["New tab"].firstMatch.tap()
        XCTAssertTrue(empty.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
    }

    func testHistoryFromEmptyOverviewSettingsShowsTheChosenPage() throws {
        let url = try readingFixture().appendingPathComponent("saved")
        try launchWithLibrary("-browser.history.v1", """
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Saved page","url":"\(url.absoluteString)","lastVisitedAt":720014400,"visitCount":1}]
        """)
        openSettingsFromEmptyOverview()
        openSettingsPage("History")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved page,'")).firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Saved destination"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Tab options"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.isHittable)
    }

    func testBookmarkEditorFromSettingsNeedsNoOpenTab() throws {
        try launchWithLibrary("-browser.bookmarks.v1", """
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Saved bookmark","url":"https://a.test","createdAt":720014400}]
        """)
        openSettingsFromEmptyOverview()
        openSettingsPage("Bookmarks")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved bookmark,'")).firstMatch.press(forDuration: 1)
        app.buttons["Edit Bookmark"].tap()
        XCTAssertTrue(app.navigationBars["Edit Bookmark"].waitForExistence(timeout: 5))
    }

    private func openSettingsFromEmptyOverview() {
        app.buttons["Tabs"].firstMatch.tap()
        showCloseTabsShortcut(on: "New tab")
        // However many tabs an earlier session left on the page.
        let wording = NSPredicate(format: "label == 'Close Tab' OR label MATCHES 'Close All [0-9]+ Tabs'")
        let closeAll = app.buttons.matching(wording).firstMatch
        XCTAssertTrue(closeAll.waitForExistence(timeout: 5))
        closeAll.tap()
        closeAll.tap()
        // No start page takes their place, and there is no tab to go back to.
        let empty = app.staticTexts["No Tabs"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        openSettings(from: "Tab options")
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 5))
    }

    @MainActor func testPageNoticesStayCenteredAboveTheAddressWithASideRail() {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-xenon.pill.bottom", "NO", "-xenon.pill.onRight", "YES",
                                "-xenon.pill.buttons", "newTab,closeTab,handle,tabs,search,darkPage",
                                "-xenon.pill.fraction", "1", "-xenon.defaultBrowser.offerDone", "YES",
                                "-xenon.address.folded", "Bottom", "-xenon.address.open", "Bottom"]
        app.launch()
        app.buttons["New Tab"].firstMatch.tap()
        waitForAddressKeyboard()
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["Close Tab"].firstMatch.tap()
        // Undo Close exposes the full shared notification pill as a single accessible button.
        let notice = app.buttons["Undo close tab"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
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
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        let tabs = app.buttons["Tabs"].firstMatch
        let count = try XCTUnwrap(tabs.value as? String)
        tabs.tap()
        app.buttons["Close Closed article"].firstMatch.tap()
        let undo = app.buttons["Undo close tab"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        let reopened = try XCTUnwrap(origin).nextResponse(for: "/")
        undo.tap()
        wait(for: [reopened], timeout: 5)
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.value as? String, count)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions")
        app.buttons["Close Tab"].tap()
    }

    @MainActor private func openScrollableStartPage(favoriteCount: Int = 180) throws {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        // Leave enough rows to scroll a full drag even in the widest iPad grid.
        let favorites = (1...favoriteCount).map { index in
            ["id": UUID().uuidString, "title": "Tile \(index)", "address": "https://example.test/\(index)",
             "icon": ["mark": ["_0": "X", "colour": 0]]] as [String: Any]
        }
        let data = try JSONSerialization.data(withJSONObject: favorites)
        app.launchArguments += ["-browser.shortcuts.v1", "<" + data.map { String(format: "%02x", $0) }.joined() + ">",
                                "-xenon.start.sections", "favorites", "-xenon.tabs.opens", "Tab Overview",
                                "-xenon.pill.bottom", "NO",
                                "-xenon.pill.onRight", "YES", "-xenon.pill.fraction", "0.14",
                                "-xenon.defaultBrowser.offerDone", "YES", "-xenon.support.theme", "Default"]
        app.launch()
        // A reconnected window can restore a website independently of the profile session.
        openTab(named: "New Tab")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add favorite"].waitForExistence(timeout: 5))
    }

    @MainActor private func scrollStartPage() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -125)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    @MainActor func testStartPageKeepsItsAlignmentWhileScrollingPastTheToolbar() throws {
        try openScrollableStartPage()
        let customize = app.buttons["Customize start page"]
        let add = app.buttons["Add favorite"]
        let header = customize.frame
        let before = add.frame
        let mark = app.buttons["Make Xenon sparkle"]
        XCTAssertTrue(mark.isHittable, "The start page mark must respond to a tap")
        mark.tap()
        XCTAssertEqual(customize.frame, header)
        XCTAssertEqual(add.frame, before)

        app.textFields["Address"].firstMatch.tap()
        waitForAddressKeyboard()
        XCTAssertEqual(add.frame, before, "Editing the address must preserve the space for the side toolbar")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertEqual(add.frame, before, "Dismissing the keyboard must leave Favorites in place")

        scrollStartPage()
        XCTAssertLessThan(add.frame.midY, before.midY - 50)
        XCTAssertEqual(customize.frame.midX, header.midX, accuracy: 1, "Scrolling must not move Customize sideways")
        XCTAssertEqual(add.frame.midX, before.midX, accuracy: 1, "Favorites must keep their width while scrolling")
    }

    @MainActor func testReturningFromTheNextTabKeepsTheStartPagePosition() throws {
        try openScrollableStartPage()
        let add = app.buttons["Add favorite"]
        let top = add.frame.midY
        scrollStartPage()
        let scrolled = add.frame.midY
        XCTAssertLessThan(scrolled, top - 50)

        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        app.buttons["New tab"].firstMatch.tap()
        waitForAddressKeyboard()
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertEqual(add.frame.midY, top, accuracy: 1, "A new tab starts at the top")
        tabs.tap()
        app.buttons["Close Start Page"].firstMatch.tap()
        app.buttons["Start Page"].firstMatch.tap()
        XCTAssertTrue(app.scrollViews["browser.previewGrid"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(add.frame.midY, scrolled, accuracy: 1, "The original tab must keep its scroll position")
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
        // A restored window may still be showing an article from its own session.
        openTab(named: "New Tab")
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

    func testTypingReplacesOnlyTheCompletedAddressSuffix() {
        openPrivateTab()
        let address = app.textFields.firstMatch
        address.typeText("wikip")
        func waitForAddress(_ value: String) {
            let match = NSPredicate(format: "value == %@", value)
            wait(for: [XCTNSPredicateExpectation(predicate: match, object: address)], timeout: 5)
        }
        waitForAddress("wikipedia.org")
        address.typeText("x")
        waitForAddress("wikipx")
    }

    func testAddressSuggestionIdentifiesAndSwitchesToTheOpenSite() throws {
        _ = try openReadingFixture()
        openPrivateTab()
        app.textFields.firstMatch.typeText("reading")
        let match = app.buttons.matching(NSPredicate(
            format: "label CONTAINS 'Reading fixture' AND label CONTAINS 'Switch to Tab'"
        )).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertTrue(match.label.contains("127.0.0.1"), "A tab suggestion must identify its site alongside the title")
        match.tap()
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: 5))
    }

    func testPrivateAddressSuggestionsOmitRegularVisits() throws {
        let title = "Regular suggestion fixture"
        let url = try readingFixture(title: title)
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Long article"].waitForExistence(timeout: 5))
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions")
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

    func testShareOffersTheAddressOfAFailedPage() throws {
        let url = try openFailedPage()
        app.buttons["Share"].firstMatch.tap()
        let share = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5), "A failed page still has a shareable URL")
        XCTAssertTrue(share.descendants(matching: .any)[try XCTUnwrap(url.host)].firstMatch.waitForExistence(timeout: 5))
    }

    private func openFailedPage() throws -> URL {
        let url = try readingFixture().appendingPathComponent("unreachable")
        openPrivateTab()
        openAddress(url.absoluteString)
        XCTAssertTrue(app.staticTexts["PageErrorTitle"].waitForExistence(timeout: 5))

        return url
    }

    @MainActor func testErrorMessageStaysClearOfTheSideToolbar() {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-xenon.pill.buttons", "backForward,share,handle,tabs,search,darkPage",
                                "-xenon.pill.onRight", "YES", "-xenon.pill.bottom", "NO", "-xenon.pill.fraction", "1",
                                "-xenon.address.folded", "Bottom", "-xenon.address.open", "Bottom",
                                "-xenon.defaultBrowser.offerDone", "YES"]
        app.launch()
        openPrivateTab()
        // A cleartext destination fails locally with a long, multi-line explanation.
        let address = "http://ipv4.download.example.invalid/file"
        app.textFields.firstMatch.typeText(address)
        app.buttons[address + ", Open Address"].tap()
        let reason = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'App Transport Security'")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        let rail = app.buttons["Share"].firstMatch
        XCTAssertLessThan(reason.frame.maxX, rail.frame.minX, "The error reason must clear the floating toolbar")
        app.buttons["PageErrorDetailsToggle"].tap()
        XCTAssertLessThan(app.staticTexts["NSURLErrorDomain"].frame.maxX, rail.frame.minX)
    }

    func testEditingAFailedDestinationKeepsTheAttemptedAddress() throws {
        let url = try openFailedPage()
        let detailsToggle = app.buttons["PageErrorDetailsToggle"]
        XCTAssertTrue(detailsToggle.exists)
        detailsToggle.tap()
        XCTAssertTrue(app.staticTexts[url.host ?? "127.0.0.1"].waitForExistence(timeout: 5))

        let stage = app.buttons["PageErrorStage"]
        if stage.exists {
            stage.tap()
            XCTAssertTrue(app.staticTexts["IonDriftScore"].waitForExistence(timeout: 5))
        }

        let edit = app.buttons["Edit Address"]
        XCTAssertTrue(edit.exists, "A failed navigation offers to edit its address")
        edit.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, url.absoluteString)
    }

    func testControlsMoveAsideFromEdgeTargetsAndReturnToTheirPlace() throws {
        let url = try readingFixture()
        openPrivateTab()
        openAddress(url.absoluteString + "edges")
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Nothing tapped"].waitForExistence(timeout: 5))
        let controls = [app.textFields.firstMatch, app.buttons["Tabs"].firstMatch, app.buttons["Share"].firstMatch,
                        app.buttons["Back"].firstMatch, app.otherElements["Move buttons"].firstMatch]
        func covers(_ target: XCUIElement) -> Bool {
            controls.contains { $0.exists && $0.frame.intersects(target.frame) }
        }
        let targets = Self.edges.map { page.buttons[$0] }
        XCTAssertTrue(targets.contains(where: covers), "The fixture must start with a target under the controls")
        let pill = app.buttons["Tabs"].firstMatch
        let tabs = pill.frame, address = app.textFields.firstMatch.frame
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Move Aside")
        // The page does not scroll, and every target takes a tap once the controls stand aside.
        let aside = NSPredicate { _, _ in pill.frame != tabs }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: aside, object: nil)], timeout: 5),
                       .completed)
        let moved = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        moved.name = "Controls moved aside"
        moved.lifetime = .keepAlways
        add(moved)
        for (name, target) in zip(Self.edges, targets) {
            XCTAssertFalse(covers(target), "\(name) stays under the controls moved aside")
            target.tap()
            XCTAssertTrue(page.staticTexts["Tapped " + name].waitForExistence(timeout: 5))
        }
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Put Back")
        let returned = NSPredicate { _, _ in pill.frame == tabs }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: nil)], timeout: 5),
                       .completed, "The buttons go back to the place they had")
        XCTAssertEqual(app.textFields.firstMatch.frame, address)
    }

    func testKeyboardCommandsActOnTheTabInFrontWithoutInterruptingTyping() throws {
        let url = try readingFixture(title: "Keyboard article")
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Long article"].waitForExistence(timeout: 5))
        app.typeKey("l", modifierFlags: .command)
        openAddress(url.absoluteString + "saved")
        let saved = page.staticTexts["Saved destination"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        // Back and Forward.
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        // Reload asks the page again.
        let reloaded = try XCTUnwrap(origin).nextResponse(for: "/saved")
        app.typeKey("r", modifierFlags: .command)
        wait(for: [reloaded], timeout: 5)
        // Find on Page opens the page's find bar.
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        // Command-L puts the address in front, and letters typed there stay letters.
        let address = app.textFields.firstMatch
        app.typeKey("l", modifierFlags: .command)
        let focused = NSPredicate { _, _ in address.value(forKey: "hasKeyboardFocus") as? Bool == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: nil)], timeout: 5),
                       .completed)
        app.typeText("frt")
        let typed = NSPredicate { _, _ in (address.value as? String)?.hasSuffix("frt") == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: typed, object: nil)], timeout: 5),
                       .completed)
        XCTAssertTrue(saved.exists, "Typing in the address leaves the page where it is")
        app.buttons["Cancel"].firstMatch.tap()
        // Next and Previous Tab go round the group; Reopen Closed Tab brings back the one just closed.
        let tabs = app.buttons["Tabs"].firstMatch
        let count = try XCTUnwrap(tabs.value as? String)
        XCTAssertGreaterThan(Int(count) ?? 0, 1)
        app.typeKey("]", modifierFlags: [.command, .shift])
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions", "Close Tab")
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
        let reopened = try XCTUnwrap(origin).nextResponse(for: "/saved")
        app.typeKey("t", modifierFlags: [.command, .shift])
        wait(for: [reopened], timeout: 5)
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.value as? String, count)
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
        let savedPosition = page.staticTexts[prefix + String(Self.fixtureScroll)]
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

    func testWalkthroughCanBeSkippedAndReplayedFromAbout() throws {
        XCUIDevice.shared.orientation = .portrait
        try relaunch(overriding: "-xenon.walkthrough.seen", with: "NO")
        let welcome = app.staticTexts["Welcome to Xenon"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 5), "The first window should welcome a new user")
        app.buttons["Skip walkthrough"].tap()
        XCTAssertTrue(app.buttons["Xenon menu"].waitForExistence(timeout: 3))
        app.terminate()
        let flag = try XCTUnwrap(app.launchArguments.firstIndex(of: "-xenon.walkthrough.seen"))
        app.launchArguments.removeSubrange(flag...flag + 1)
        app.launch()
        openSettings()
        openSettingsPage("About")
        openSettingsPage("Replay Walkthrough")
        XCTAssertTrue(welcome.waitForExistence(timeout: 3))
        let next = app.buttons["Next"]
        next.tap()
        XCTAssertTrue(app.buttons["Search Engine"].waitForExistence(timeout: 3))
        next.tap()
        let blocker = app.switches["Block Ads and Trackers"].firstMatch
        XCTAssertTrue(blocker.waitForExistence(timeout: 3))
        let initial = try XCTUnwrap(blocker.value as? String)
        blocker.tap()
        XCTAssertNotEqual(blocker.value as? String, initial)
        app.buttons["Back"].firstMatch.tap()
        next.tap()
        XCTAssertNotEqual(blocker.value as? String, initial)
        blocker.tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["Find your tabs"].waitForExistence(timeout: 3))
        app.buttons["Finish walkthrough"].tap()
        XCTAssertTrue(app.buttons["Replay Walkthrough"].waitForExistence(timeout: 3))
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
        XCTAssertTrue(app.buttons["App Icon"].isHittable, "Personalization must be visible when Settings opens")
        let search = app.buttons["Search"]
        revealSettingsControl(search)
        XCTAssertLessThan(app.buttons["App Icon"].frame.minY, search.frame.minY)
        search.tap()
        XCTAssertTrue(app.buttons["DuckDuckGo"].waitForExistence(timeout: 3))

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad settings"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // About opens the legal notices and the licence the app ships with.
        app.navigationBars.buttons.firstMatch.tap()
        openSettingsPage("About")
        openSettingsPage("License")
        XCTAssertTrue(app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'GNU General Public License v3, with no warranty'"))
            .firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].waitForExistence(timeout: 3))
    }

    func testBookmarkConfirmationUndoesTheSaveInThePresentingTab() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Add Bookmark")
        let undo = app.buttons["Undo bookmark"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Saving a bookmark must offer Undo over the page")
        undo.tap()
        app.buttons["Xenon menu"].tap()
        XCTAssertTrue(app.buttons["Add Bookmark"].waitForExistence(timeout: 5))
    }

    private func launchWithLibrary(_ key: String, _ json: String) throws {
        try relaunch(overriding: key, with: "<" + json.utf8.map { String(format: "%02x", $0) }.joined() + ">")
    }

    private func relaunch(overriding key: String, with value: String) throws {
        app.terminate()
        let index = try XCTUnwrap(app.launchArguments.firstIndex(of: key))
        app.launchArguments[index + 1] = value
        app.launch()
    }

    @MainActor func testSwitchingCollectionsEndsFavoriteReordering() throws {
        try openScrollableStartPage(favoriteCount: 2)
        app.buttons["Favorites"].firstMatch.tap()
        let reorder = app.buttons["Reorder Favorites"]
        XCTAssertTrue(reorder.waitForExistence(timeout: 5))
        reorder.tap()
        XCTAssertTrue(app.buttons["Done Reordering"].exists)
        let picker = app.segmentedControls.firstMatch
        picker.buttons["Bookmarks"].tap()
        XCTAssertTrue(app.buttons["New Folder"].waitForExistence(timeout: 3))
        picker.buttons["Favorites"].tap()
        XCTAssertTrue(reorder.waitForExistence(timeout: 3), "Leaving Favorites must end reordering")
    }

    @MainActor func testLibraryActionsUseTheDuoRail() throws {
        // The UI runner has its own traits. Exercise the actual Duo cover in the app.
        let size = app.frame.size
        try XCTSkipUnless([size.width, size.height].sorted() == [466, 678], "Requires the Duo cover display")
        XCUIDevice.shared.orientation = .portrait
        try launchWithLibrary("-browser.history.v1", """
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Library page","url":"https://a.test","lastVisitedAt":720014400,"visitCount":1}]
        """)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "History")
        let filter = app.buttons["Filter"]
        let clear = app.buttons["Clear history"]
        let close = app.buttons["Close"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertTrue(clear.isHittable && close.isHittable)
        XCTAssertEqual(close.frame.midX, filter.frame.midX, accuracy: 2, "Sheet actions should share the vertical rail")
        XCTAssertEqual(clear.frame.midX, filter.frame.midX, accuracy: 2)
        let picker = app.segmentedControls.firstMatch.frame
        XCTAssertFalse(picker.intersects(filter.frame))
        let bottom = max(close.frame.maxY, filter.frame.maxY, clear.frame.maxY)
        XCTAssertLessThan(app.frame.maxY - bottom, close.frame.height * 1.5,
                          "Keep the library actions at the bottom of the rail")
        close.tap()
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5))
    }

    @MainActor func testLibraryFilterClosesWithoutDiscardingTheQuery() throws {
        try launchWithLibrary("-browser.bookmarks.v1", """
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Atlas","url":"https://a.test","createdAt":720014400},
         {"id":"F04182DE-E7DA-4EB6-AC79-189FD29C6D90","title":"Birch","url":"https://b.test","createdAt":719755200}]
        """)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Bookmarks")
        let filter = app.buttons["Filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.tap()
        let field = app.textFields["Title or address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "Opening Filter must focus the field without a second tap")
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
        XCTAssertTrue(field.waitForNonExistence(timeout: 3), "The X should dismiss an empty filter")

        filter.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.typeText("Atlas")
        dismiss.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        let remove = app.buttons["Remove filter Atlas"]
        XCTAssertTrue(remove.isHittable)
        XCTAssertTrue(app.buttons["Atlas, a.test"].exists)
        XCTAssertFalse(app.buttons["Birch, b.test"].exists)
        filter.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.typeText("Birch")
        dismiss.tap()
        let replacement = app.buttons["Remove filter Birch"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 3), "Reopening should select the existing query for replacement")
        replacement.tap()
        XCTAssertTrue(app.buttons["Atlas, a.test"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Birch, b.test"].waitForExistence(timeout: 3))
    }

    func testClearLatestDayKeepsEarlierHistory() throws {
        try launchWithLibrary("-browser.history.v1", """
        [{"id":"62E01356-D3F5-4CB1-A59B-639339DA3DE5","title":"Latest","url":"https://a.test","lastVisitedAt":720014400,"visitCount":1},
         {"id":"F04182DE-E7DA-4EB6-AC79-189FD29C6D90","title":"Earlier","url":"https://b.test","lastVisitedAt":719755200,"visitCount":1}]
        """)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "History")
        let latest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Latest,'")).firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        app.buttons["Clear history"].tap()
        let clear = app.buttons["Clear Selected Dates"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "Offer a date range before clearing history")
        clear.tap()
        app.buttons["Confirm Clear"].tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Earlier,'")).firstMatch.exists)
    }

    func testReadingOfflineAfterOriginStops() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Add to Reading List")
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Reading List")
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reading fixture'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.press(forDuration: 1)
        let save = app.buttons["Save Offline"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "A saved link needs an explicit offline action")
        save.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Available offline'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        origin = nil
        saved.tap()
        XCTAssertTrue(app.staticTexts["Long article"].waitForExistence(timeout: 5))
        app.buttons["Close offline article"].tap()
        item.press(forDuration: 1)
        app.buttons["Remove Offline Copy"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reading fixture' AND label CONTAINS 'Online only'"))
            .firstMatch.waitForExistence(timeout: 5))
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
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
        let panel = app.alerts["http://127.0.0.1:\(try XCTUnwrap(page.port))"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "The prompt must identify the requesting origin")
        let field = panel.textFields.firstMatch
        field.tap()
        field.typeText(" choice")
        panel.buttons["OK"].tap()
        XCTAssertTrue(app.webViews.buttons["First choice"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        let sent = local.nextResponse(for: file)
        link.tap()
        wait(for: [sent], timeout: 5)
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Library", "Downloads")
        let retry = app.buttons["Retry \(name)"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "An interrupted download must offer retry for its file")
        XCTAssertFalse(app.staticTexts["No downloads"].exists)
        retry.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        let size = Int64(16384).formatted(.byteCount(style: .file))
        XCTAssertTrue(saved.label.contains(size), "Only the complete retry belongs in Files, got \(saved.label)")
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(local.count(file), 2)
        saved.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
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
        // Bring the companion out from behind the front card before opening its context menu.
        app.buttons["Private tab, Primary fixture"].firstMatch.swipeRight()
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
        app.segmentedControls.buttons["Private"].tap()
        app.buttons["Private tab, Companion fixture"].firstMatch.press(forDuration: 1)
        app.buttons["Open in Split View"].tap()
        let right = app.buttons.matching(identifier: "Xenon menu").element(boundBy: 1)
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        right.tap()
        chooseMenuItem("More Page Tools", "Website Settings")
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
        chooseMenuItem("More Page Tools", "Website Settings")

        // The site's own switches, and the way into the filter lists.
        XCTAssertTrue(app.switches["Content Blockers"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Request Desktop Website"].exists)
        let details = app.buttons["Show protection details"]
        for _ in 0..<2 where !details.exists { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(details.exists)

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

    func testClearingSettingsSearchAcceptsANewQuery() {
        openSettings()
        app.buttons["Search Settings"].tap()
        waitForAddressKeyboard()
        app.typeText("private")
        let clear = app.buttons["Clear search"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        app.typeText("zoom")
        XCTAssertTrue(app.buttons["Page Zoom, in Website Settings"].waitForExistence(timeout: 5))
    }

    func testSettingsSearchLandsOnEachControlAndToolbarsOpenOnTheActiveLayout() {
        for (query, control, page) in [("zoom", "Page Zoom", "Website Settings"),
                                       ("private", "Lock Private Tabs", "Private Browsing"),
                                       ("toolbar", "Toolbar Buttons", "Toolbars"),
                                       ("translate", "Translate Pages Into", "Features")] {
            openSettings()
            XCTAssertFalse(app.searchFields["Search Settings"].exists)
            let search = app.buttons["Search Settings"]
            XCTAssertTrue(search.isHittable, "Settings should open with search beside Done")
            search.tap()
            let field = app.textFields["Search Settings"]
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            waitForAddressKeyboard()
            XCTAssertEqual(field.frame.midY, app.buttons["Close search"].frame.midY, accuracy: 4,
                           "Search replaces the title within the header")
            // The list under the field changes with each letter, so the letters go to whatever has focus.
            app.typeText(query)
            let result = app.buttons[control + ", in " + page]
            XCTAssertTrue(result.waitForExistence(timeout: 5), "Searching \(query) must find \(control)")
            result.tap()
            XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 5))
            if page == "Toolbars" {
                // The iPad's wide window opens the layout it uses, and the preview names where the buttons stand.
                XCTAssertTrue(app.segmentedControls.buttons["Wide"].isSelected)
                XCTAssertTrue(app.descendants(matching: .any)["Toolbar preview"].exists)
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "Toolbars on the active layout"
                shot.lifetime = .keepAlways
                add(shot)
            }
            app.navigationBars[page].buttons.firstMatch.tap()
            app.buttons["Done"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))
        }
    }

    func testToolbarsNameFoldedLayoutsOnADeviceThatFolds() {
        app.terminate()
        app.launchArguments += ["-xenon.device.folds", "YES"]
        app.launch()
        openSettings()
        openSettingsPage("Toolbars")
        XCTAssertTrue(app.segmentedControls.buttons["Unfolded"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.buttons["Unfolded"].isSelected)
        XCTAssertTrue(app.segmentedControls.buttons["Folded"].exists)
    }

    func testWebsiteSettingsNameInheritedValuesAndResetOnlyThisSite() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("More Page Tools", "Website Settings")
        XCTAssertTrue(app.staticTexts["Default (100%)"].waitForExistence(timeout: 5),
                      "Default names the zoom the site inherits")
        let reset = app.buttons["Reset This Website"]
        XCTAssertFalse(reset.isEnabled)
        let blockers = app.switches["Content Blockers"]
        blockers.switches.firstMatch.tap()
        XCTAssertEqual(blockers.value as? String, "0")
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertFalse(reset.isEnabled)
        XCTAssertEqual(blockers.value as? String, "1")
        let global = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Protection details apply to all websites'"))
            .firstMatch
        for _ in 0..<2 where !global.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(global.exists, "The protections every site shares say so")
    }

    @MainActor func testBackgroundChoicesOpenWhileReorderingStartSections() {
        openSettings()
        app.buttons["Start Page"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Start Page"].waitForExistence(timeout: 5))
        let background = app.buttons["Background"]
        XCTAssertTrue(background.waitForExistence(timeout: 5))
        XCTAssertTrue(background.isEnabled, "Editing the section order must not disable Background")
        background.tap()
        XCTAssertTrue(app.navigationBars["Background"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Match Theme"].exists)
    }

    @MainActor func testPrivateThemeOpensSupportForNonSubscribers() {
        openSettings()
        openSettingsPage("Private Browsing")
        let link = app.buttons["Private Theme"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), "Private Browsing should show the private theme control")
        XCTAssertEqual(link.value as? String, "Locked")
        link.tap()
        XCTAssertTrue(app.staticTexts["Thank you!"].waitForExistence(timeout: 5))
        app.buttons["Back to Settings"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertEqual(link.value as? String, "Locked")
    }

    @MainActor func testLockedBrowserThemeOpensSupportWithoutSelectingIt() {
        openSettings()
        let theme = app.buttons["Browser Theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 5), "Browser Theme must open a page")
        theme.tap()
        XCTAssertTrue(app.navigationBars["Browser Theme"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["T3 Code"].exists, "Undiscovered themes stay hidden")
        tryLockedChoice("Aurora", selected: "Default")
    }

    @MainActor func testLockedAppIconOpensSupportWithoutChangingTheIcon() {
        openSettings()
        app.buttons["App Icon"].tap()
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Discoveries"].exists, "An undiscovered icon must not reveal its section")
        tryLockedChoice("Aurora", selected: "Xenon")
    }

    @MainActor private func tryLockedChoice(_ title: String, selected: String) {
        let choice = app.buttons[title]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "Locked choices must remain visible")
        XCTAssertEqual(choice.value as? String, "Locked")
        // The underlying start page can also have a favorite named Xenon.
        let current = app.buttons.matching(identifier: selected).matching(NSPredicate(format: "isSelected == true"))
        XCTAssertEqual(current.count, 1)
        choice.tap()
        XCTAssertTrue(app.staticTexts["Thank you!"].waitForExistence(timeout: 5))
        app.buttons["Back to Settings"].tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertEqual(current.count, 1)
        XCTAssertFalse(choice.isSelected)
    }

    func testSupportXenonOpensFromSettingsWithoutAnAccount() {
        openSettings()
        openSettingsPage("Support Xenon")
        XCTAssertTrue(app.staticTexts["Thank you!"].waitForExistence(timeout: 5),
                      "The support page should welcome visitors before they buy anything")
        XCTAssertTrue(app.buttons["Restore Purchases"].exists)
    }

    func testSettingsAboutOpensGeneralFeedbackSheet() {
        app.buttons["Xenon menu"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
        openSettingsPage("About")
        XCTAssertTrue(app.buttons["Send Feedback"].waitForExistence(timeout: 3))
        app.buttons["Send Feedback"].tap()
        XCTAssertTrue(app.navigationBars["Send Feedback"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Area"].waitForExistence(timeout: 3))
        let diagnostics = app.switches["Include Browser Diagnostics"]
        revealSettingsControl(diagnostics)
        XCTAssertTrue(diagnostics.isHittable)
    }

    func testAcknowledgementsCreditAComponentWithItsLicence() {
        openSettings()
        openSettingsPage("About")
        openSettingsPage("Acknowledgements")
        // A row reads as the component and what Xenon uses it for.
        openSettingsPage("EasyList and EasyPrivacy, Ad and tracker blocking")
        XCTAssertTrue(app.staticTexts["© The EasyList authors"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.links["https://easylist.to/"].exists)
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].waitForExistence(timeout: 3))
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

    /// Navigate by destination as the sheet height and the visible personalization options vary.
    private func openSettingsPage(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.buttons[name]
        revealSettingsControl(page)
        XCTAssertTrue(page.isHittable, "Settings must offer \(name)", file: file, line: line)
        page.tap()
    }

    private func revealSettingsControl(_ control: XCUIElement) {
        // Even a slow fling can skip an entire section on a landscape phone.
        let list = app.collectionViews.firstMatch
        for _ in 0..<12 where !control.exists || !control.isHittable {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.46))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    private func openSettings(from menuName: String = "Xenon menu") {
        let menu = app.buttons[menuName]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        chooseMenuItem("Settings")
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
    }

    /// Taps a page menu item, opening the submenus named before it on the way.
    private func chooseMenuItem(_ path: String...) {
        for name in path {
            let item = app.buttons[name]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "The page menu must offer \(name)")
            // Landscape phones show only the first group of page actions at a time.
            let menu = app.collectionViews.firstMatch
            for _ in 0..<6 where !item.isHittable && menu.exists {
                menu.swipeUp(velocity: .slow)
            }
            item.tap()
        }
    }

    private func openTab(named title: String) {
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions")
        app.buttons[title].tap()
        waitForAddressKeyboard()
    }

    private func openAddress(_ address: String) {
        let field = app.textFields.firstMatch
        field.typeText(address)
        // Use the resolved row for fixture setup. The completion test submits Return itself.
        let open = app.buttons[address + ", Open Address"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        guard let origin, let path = URL(string: address)?.path else { return XCTFail("Missing local origin") }
        let sent = origin.nextResponse(for: path.isEmpty ? "/" : path)
        open.tap()
        // Start checking the rendered document only once its fixture actually served it.
        wait(for: [sent], timeout: 5)
    }

    /// A page that does not scroll, with a target in each corner and one in the middle of its footer. The page
    /// starts inset below the status band, so its bottom row stands that far up to stay on screen. The footer's
    /// target is placed down from the top of a window-tall page, which no browser lifts clear of its address as
    /// it does what a page pins to the bottom.
    private static let edges = ["Top left", "Top right", "Bottom left", "Bottom right", "Footer"]
    private static let edgesHTML = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><title>Edges</title>
        <style>html,body{margin:0;height:100%;overflow:hidden}button{position:fixed;width:120px;height:44px}</style>
        <p id="log" style="position:fixed;top:40%;width:100%;text-align:center">Nothing tapped</p>
        <button style="top:60px;left:4px">Top left</button><button style="top:60px;right:4px">Top right</button>
        <button style="bottom:48px;left:4px">Bottom left</button><button style="bottom:48px;right:4px">Bottom right</button>
        <button style="top:calc(100vh - 92px);left:calc(50% - 60px)">Footer</button>
        <script>for(const b of document.querySelectorAll('button'))b.onclick=()=>log.textContent='Tapped '+b.textContent</script>
        """

    private func waitForAddressKeyboard() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    private func readingFixture(title: String = "Reading fixture", onlyAForm: Bool = false) throws -> URL {
        // A real, scrollable document exercises WebKit's pan gesture and viewport.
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
        if(location.pathname=='/pinned'||location.pathname=='/tabbar'){
          document.body.insertAdjacentHTML('afterbegin','<header style="position:fixed;top:0;left:0;right:0;height:44px;background:#ddd">Site bar</header>');
          document.body.insertAdjacentHTML('beforeend','<nav style="position:fixed;bottom:0;left:0;right:0;height:56px;display:flex;background:#ddd"><button style="flex:1">Shop</button><button style="flex:1">Deals</button><button style="flex:1">Account</button></nav><p id="chose" style="position:fixed;top:120px;left:20px"></p>');
          for(const tab of document.querySelectorAll('nav button'))tab.onclick=()=>document.getElementById('chose').textContent='Chose '+tab.textContent;
        }
        if(location.pathname=='/tabbar')document.documentElement.style.overflow=document.body.style.overflow='hidden';
        if(location.pathname=='/reader-scroll'){
          const main=document.querySelector('main');
          main.insertAdjacentHTML('afterbegin','<article><p>A long paragraph that gives Reader the prose it needs to identify and display the article.</p></article>');
        }
        if(location.pathname=='/safe-area'){
          document.querySelector('meta[name=viewport]').content+=',viewport-fit=cover';
          document.body.style.paddingTop='env(safe-area-inset-top)';
          document.querySelector('main').style.paddingTop='calc(\(Self.fixtureScroll)px + 200px)';
        }
        if(location.pathname=='/reader-scroll'||location.pathname=='/safe-area'){
          const position=document.createElement('p');
          position.style='position:fixed;top:70px;right:16px';
          document.body.append(position);
          const markPosition=()=>position.textContent='Scroll position '+Math.round(scrollY);
          addEventListener('scroll',markPosition);
          addEventListener('load',()=>requestAnimationFrame(()=>{
            scrollTo({top:\(Self.fixtureScroll),behavior:'instant'});
            markPosition();
          }),{once:true});
        }
        measure();visualViewport.addEventListener('resize',measure);new ResizeObserver(measure).observe(document.getElementById('vh'))</script>
        """
        let primary = html.replacingOccurrences(of: "<title>\(title)</title>", with: "<title>Primary fixture</title>")
            .replacingOccurrences(of: "Long article", with: "Primary page</p><p><input value='Keep this note'>")
        let origin = try LocalPageFixture(timeout: 5) { path in
            if path == "/unreachable" { return nil }
            if path == "/edges" { return ("text/html", Data(Self.edgesHTML.utf8)) }
            return ("text/html", Data((path == "/primary" ? primary : html).utf8))
        }
        self.origin = origin
        return try origin.url()
    }
}
