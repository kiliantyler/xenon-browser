import XCTest

final class ViewportUITests: BrowserUITests {
    func testAddressFloatsOverTheFullPageAndZoomKeepsItsHeight() throws {
        let page = try openReadingFixture()
        let address = app.textFields.firstMatch
        // The page starts below the status band and runs to the window's far edge, behind the address. Only
        // its own fixed bars stop short of the address.
        XCTAssertEqual(page.frame.minY, windowFrame.minY, accuracy: 1)
        XCTAssertEqual(page.frame.height, windowFrame.height, accuracy: 1)
        XCTAssertEqual(page.frame.maxY, windowFrame.maxY, accuracy: 1)
        XCTAssertTrue(page.frame.contains(CGPoint(x: address.frame.midX, y: address.frame.midY)))
        openPageMenu()
        app.buttons["Page Zoom"].tap()
        app.buttons["125%"].tap()
        assertVHMatchesWindow(in: page, zoom: 125)
    }

    func testZoomPickerReflectsTheSitesZoom() throws {
        let page = try openReadingFixture()
        func chooseSiteZoom(_ value: String) {
            openPageMenu()
            chooseMenuItem("More Page Tools", "Website Settings")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page Zoom'")).firstMatch.tap()
            app.buttons[value].tap()
            app.buttons["Close"].firstMatch.tap()
        }
        chooseSiteZoom("125%")
        assertVHMatchesWindow(in: page, zoom: 125)
        openPageMenu()
        app.buttons["Page Zoom"].tap()
        let selected = app.buttons["125%"].isSelected
        app.buttons["125%"].tap()
        // Default names the zoom every site gets.
        chooseSiteZoom("Default (100%)")
        XCTAssertTrue(selected, "The menu must mark the 125% active on the page")
    }

    func testAPageWithNoBarOfItsOwnKeepsItsPlaceWhenTheToolbarsTuck() throws {
        // Even with Move Buttons Clear of Camera on, a page with no pinned bar of its own fills the
        // window and keeps its frame and `100vh` unchanged when the toolbars tuck.
        configure(["-xenon.toolbars.clearCamera.open": "YES"])
        let page = try openReadingFixture()
        XCTAssertEqual(page.frame.minY, windowFrame.minY, accuracy: 1)
        XCTAssertEqual(page.frame.height, windowFrame.height, accuracy: 1)
        assertVHMatchesWindow(in: page, zoom: 100)
        page.swipeUp()
        XCTAssertTrue(app.buttons["Show toolbars"].appears())
        XCTAssertEqual(page.frame.minY, windowFrame.minY, accuracy: 1)
        XCTAssertEqual(page.frame.height, windowFrame.height, accuracy: 1)
        assertVHMatchesWindow(in: page, zoom: 100)
    }

    @MainActor func testSwitchingAppsKeepsTheTopOfThePageBelowTheStatusBar() throws {
        XCUIDevice.shared.orientation = .portrait
        let url = try readingFixture()
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        let page = app.webViews.firstMatch
        let article = page.staticTexts["Long article"]
        XCTAssertTrue(article.appears())
        let pageFrame = page.frame
        let top = article.frame.minY
        // The Duo can keep a window visible over Home. Switch to another app and
        // confirm that this scene really left the foreground before returning.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: uiTimeout) || app.state == .runningBackgroundSuspended)
        app.activate()
        // Accessibility exposes the article during the app switcher's scale transition.
        page.waitForFrame { $0 == pageFrame }
        XCTAssertTrue(article.appears())
        XCTAssertEqual(article.frame.minY, top, accuracy: 1, "App switching must preserve the page's top inset")
    }

    func testSafeAreaPaddingDoesNotMoveTheArticleWhenToolbarsHideAndReturn() throws {
        let page = try openReadingFixture(path: "safe-area")
        let article = page.staticTexts["Long article"]
        let scroll = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Scroll position '")).firstMatch
        // Remove the actual scroll distance from the on-screen movement, including any deceleration.
        let scale = windowScale
        func articleTop() throws -> CGFloat {
            let offset = try XCTUnwrap(Double(scroll.label.dropFirst("Scroll position ".count)))
            return article.frame.minY / scale + offset
        }
        // At the very top JS reports zero even while the native scroll view is inset.
        XCTAssertTrue(page.staticTexts["Scroll position \(Self.fixtureScroll)"].appears())
        let shown = try articleTop()
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let end = start.withOffset(CGVector(dx: 0, dy: -120))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.buttons["Show toolbars"].appears())
        let tucked = try articleTop()
        end.press(forDuration: 0.05, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.buttons["Tabs"].firstMatch.appears())
        let returned = try articleTop()
        XCTAssertEqual(tucked, shown, accuracy: 2)
        XCTAssertEqual(returned, tucked, accuracy: 2)
    }

    func testScrollingDownTucksTheToolbarsAndScrollingUpReturnsThem() throws {
        // Unfolded defaults Move Buttons Clear of Camera off; enable it to exercise the sliding top band.
        configure(["-xenon.toolbars.clearCamera.open": "YES"])
        let page = try openReadingFixture(path: "pinned")
        let tabs = app.buttons["Tabs"].firstMatch
        // WebKit can keep the web view full-height while moving its fixed
        // header below the status area. Measure the site bar itself.
        let header = page.staticTexts["Site bar"]
        let tabBar = page.buttons["Deals"]
        XCTAssertTrue(header.appears())
        let band = header.frame.minY
        XCTAssertGreaterThan(band, windowFrame.minY)
        if #available(iOS 26, *) {
            // 100vh stays at the window height. The visible viewport runs from the site's bar, below the band,
            // to its tab bar, above whatever the toolbars take of the bottom edge.
            assertVHMatchesWindow(in: page, zoom: 100)
            let screen = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Screen '")).firstMatch
            let scale = windowScale
            let height = app.frame.height
            let spansTheBars = NSPredicate { _, _ in
                let covered = Int((height - (tabBar.frame.maxY - header.frame.minY) / scale).rounded())
                return screen.exists && screen.label == "Screen \(covered) at 100%"
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: spansTheBars, object: nil)],
                                          timeout: uiTimeout), .completed,
                           "\(screen.label) between a site bar at \(header.frame) and a tab bar at \(tabBar.frame)")
        } else {
            XCTAssertTrue(page.staticTexts["Screen 0 at 100%"].appears())
        }
        func pageSettles(at top: CGFloat) -> Bool {
            let there = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in abs(header.frame.minY - top) < 1 },
                                                  object: nil)
            return XCTWaiter.wait(for: [there], timeout: uiTimeout) == .completed
        }
        page.swipeUp()
        XCTAssertTrue(app.buttons["Show toolbars"].appears())
        XCTAssertTrue(tabs.waitForNonExistence(timeout: uiTimeout))
        XCTAssertFalse(app.textFields.firstMatch.exists)
        // The tucked page's layout viewport is the window's height, from its site bar at 0 to its tab bar's foot.
        XCTAssertTrue(page.staticTexts["Screen 0 at 100%"].appears())
        // After some scrolls WebKit reports the page's accessibility frames scaled by 1.001 about the document's
        // origin while it draws the page unscaled. Take that scale from the tab bar's fixed height and remove it at
        // each bar's place in the document, which the page reports, to compare where WebKit draws them.
        let scroll = page.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Scroll position '")).firstMatch
        let barHeight = CGFloat(Self.fixtureBarHeight)
        let barTop = app.frame.height - barHeight
        func drawnTop(of element: XCUIElement, at top: CGFloat) -> CGFloat? {
            guard element.exists, tabBar.exists, let offset = Double(scroll.label.dropFirst("Scroll position ".count))
            else { return nil }
            let scale = windowScale
            let excess = tabBar.frame.height / (barHeight * scale) - 1
            return element.frame.minY - scale * excess * (top + CGFloat(offset))
        }
        let window = windowFrame
        let edges = NSPredicate { _, _ in
            guard let headerTop = drawnTop(of: header, at: 0), let tabBarTop = drawnTop(of: tabBar, at: barTop) else {
                return false
            }
            return abs(headerTop - window.minY) < 1 && abs(tabBarTop + barHeight * self.windowScale - window.maxY) < 1
        }
        let settled = XCTNSPredicateExpectation(predicate: edges, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: uiTimeout), .completed,
                       "Header \(header.frame), bottom bar \(tabBar.frame), \(scroll.label), page \(page.frame), window \(window)")
        page.swipeDown()
        XCTAssertTrue(tabs.appears())
        XCTAssertTrue(app.textFields.firstMatch.isHittable)
        XCTAssertTrue(pageSettles(at: band))
    }

    func testDraggingTheButtonPillMovesItToTheOtherEdge() {
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.appears())
        // The pill keeps its place between launches, so the test moves it from whichever edge it is on.
        let startedOnRight = handle.frame.midX > app.frame.midX
        let target = app.coordinate(withNormalizedOffset: CGVector(dx: startedOnRight ? 0.1 : 0.9, dy: 0.5))
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: target)
        XCTAssertTrue(settles { handle.exists && (handle.frame.midX > self.app.frame.midX) != startedOnRight },
                      "The pill stayed on its edge")
        // The handle crosses with the finger, and the pill then slides to its place on that edge. Until it rests
        // there the Tabs button is not hittable, which failed each attempt on hosted iPads.
        let tabs = app.buttons["Tabs"].firstMatch
        XCTAssertTrue(settles { tabs.isHittable }, "Tabs never came to rest on the other edge")
    }

    func testTappingTheButtonPillsHandleHidesTheToolbars() throws {
        _ = try openReadingFixture()
        let handle = app.descendants(matching: .any)["Move buttons"].firstMatch
        XCTAssertTrue(handle.appears())
        handle.tap()
        XCTAssertTrue(app.buttons["Show toolbars"].appears())
        XCTAssertFalse(app.buttons["Tabs"].firstMatch.isHittable)
    }

    func testControlsMoveAsideFromEdgeTargetsAndReturnToTheirPlace() throws {
        let url = try readingFixture()
        openPrivateTab()
        openAddress(url.absoluteString + "edges")
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Nothing tapped"].appears())
        let controls = [app.textFields.firstMatch, app.buttons["Tabs"].firstMatch, app.buttons["Share"].firstMatch,
                        app.buttons["Back"].firstMatch, app.otherElements["Move buttons"].firstMatch]
        func covers(_ target: XCUIElement) -> Bool {
            controls.contains { $0.exists && $0.frame.intersects(target.frame) }
        }
        let targets = Self.edges.map { page.buttons[$0] }
        XCTAssertTrue(targets.contains(where: covers), "The fixture must start with a target under the controls")
        let pill = app.buttons["Tabs"].firstMatch
        let tabs = pill.frame, address = app.textFields.firstMatch.frame
        openPageMenu()
        chooseMenuItem("Move Aside")
        // The page does not scroll, and every target takes a tap once the controls stand aside.
        let aside = NSPredicate { _, _ in !pill.frame.matches(tabs) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: aside, object: nil)], timeout: uiTimeout),
                       .completed)
        let moved = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        moved.name = "Controls moved aside"
        moved.lifetime = .keepAlways
        add(moved)
        for (name, target) in zip(Self.edges, targets) {
            XCTAssertFalse(covers(target), "\(name) stays under the controls moved aside")
            target.tap()
            XCTAssertTrue(page.staticTexts["Tapped " + name].appears())
        }
        openPageMenu()
        chooseMenuItem("Put Back")
        let returned = NSPredicate { _, _ in pill.frame.matches(tabs) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: nil)], timeout: uiTimeout),
                       .completed, "The buttons go back to the place they had")
        let field = app.textFields.firstMatch.frame
        XCTAssertTrue(field.matches(address), "The address came back at \(field), not \(address)")
    }
}
