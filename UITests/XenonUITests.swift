import Network
import XCTest

final class XenonUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launch()
    }

    func testAddressFloatsOverWebContent() throws {
        let (listener, url) = try readingFixture()
        defer { listener.cancel() }
        app.buttons["Xenon menu"].tap()
        app.buttons["New Private Tab"].tap()
        let address = app.textFields.firstMatch
        address.tap()
        address.typeText(url.absoluteString + "\n")

        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.frame.height, app.frame.height, accuracy: 1)
        let expectedViewport = "Viewport \(Int(page.frame.height.rounded()))"
        XCTAssertTrue(page.staticTexts[expectedViewport].waitForExistence(timeout: 5))
        let move = app.buttons["browser.moveControls"]
        let coverSized = min(app.frame.width, app.frame.height) < 500
        func waitForPlacement(atTop: Bool) {
            let placement = NSPredicate { _, _ in
                guard address.exists, address.isHittable, move.isHittable else { return false }
                let frame = address.frame
                return page.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
                    && (frame.midY < page.frame.midY) == atTop
            }
            let settled = XCTNSPredicateExpectation(predicate: placement, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
        }
        if move.label == "Restore browser controls" {
            move.tap()
        }
        waitForPlacement(atTop: !coverSized)
        let movingOutOfRail = app.toolbars.buttons["browser.moveControls"].exists
        move.tap()
        waitForPlacement(atTop: !movingOutOfRail && coverSized)
        XCTAssertEqual(move.label, "Restore browser controls")
        move.tap()
        waitForPlacement(atTop: !coverSized)
    }

    func testScrollingCollapsesAndRestoresTheAddressField() throws {
        let (listener, url) = try readingFixture()
        defer { listener.cancel() }
        app.buttons["Xenon menu"].tap()
        app.buttons["New Private Tab"].tap()
        let address = app.textFields.firstMatch
        address.tap()
        address.typeText(url.absoluteString + "\n")
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Long article"].waitForExistence(timeout: 5))
        let expanded = address.frame
        let menu = app.buttons["Xenon menu"]
        let controls = [menu, app.buttons["browser.moveControls"], app.buttons["Tabs"].firstMatch,
                        app.scrollViews["Tab bar"]]
        let originalFrames = controls.map { $0.frame }
        page.swipeUp()
        let shrank = NSPredicate { _, _ in address.exists && address.frame.width < expanded.width - 8 }
        let compact = XCTNSPredicateExpectation(predicate: shrank, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [compact], timeout: 5), .completed)
        XCTAssertEqual(address.value as? String, "127.0.0.1")
        XCTAssertTrue(address.isHittable)
        XCTAssertTrue(app.buttons["Reload"].isHittable)
        for (control, original) in zip(controls, originalFrames) {
            XCTAssertTrue(control.isHittable)
            XCTAssertEqual(control.frame.midX, original.midX, accuracy: 2)
            XCTAssertEqual(control.frame.midY, original.midY, accuracy: 2)
        }
        menu.tap()
        app.buttons["Privacy shields"].tap()
        app.buttons["Close"].tap()
        page.swipeDown()
        let grew = NSPredicate { _, _ in abs(address.frame.width - expanded.width) < 2 }
        let restored = XCTNSPredicateExpectation(predicate: grew, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
    }

    func testSwipingAcrossTheAddressFieldSelectsThePreviousTab() throws {
        let (listener, url) = try readingFixture()
        defer { listener.cancel() }
        let menu = app.buttons["Xenon menu"]
        menu.tap()
        app.buttons["New Private Tab"].tap()
        let address = app.textFields.firstMatch
        address.tap()
        address.typeText(url.absoluteString + "\n")
        let article = app.webViews.firstMatch.staticTexts["Long article"]
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["New Private Tab"].tap()
        XCTAssertTrue(app.staticTexts["Private Browsing"].waitForExistence(timeout: 5))
        address.swipeRight()
        XCTAssertTrue(article.waitForExistence(timeout: 5))
    }

    func testTabOverviewSelectsAndClosesAPrivateTab() throws {
        let (listener, url) = try readingFixture()
        defer { listener.cancel() }
        app.buttons["Xenon menu"].tap()
        app.buttons["New Private Tab"].tap()
        let address = app.textFields.firstMatch
        address.tap()
        address.typeText(url.absoluteString + "\n")
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Long article"].waitForExistence(timeout: 5))
        let pageWidth = app.webViews.firstMatch.frame.width
        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        let overview = app.buttons["Close tab overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(app.scrollViews["browser.previewGrid"].frame.width, pageWidth - 2)
        let privateTab = app.buttons["Private tab, Reading fixture"].firstMatch
        XCTAssertTrue(privateTab.images["browser.pagePreview"].waitForExistence(timeout: 5))
        privateTab.tap()
        XCTAssertFalse(overview.exists)
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Long article"].exists)
        tabs.tap()
        app.buttons["Close private tab, Reading fixture"].firstMatch.tap()
        XCTAssertTrue(overview.exists)
        XCTAssertFalse(privateTab.exists)
    }

    func testSettingsSurface() {
        let menu = app.buttons["Xenon menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()

        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        app.buttons["Search engine"].tap()
        XCTAssertTrue(app.buttons["DuckDuckGo"].exists || app.staticTexts["DuckDuckGo"].exists)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad settings"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testShieldsPanel() {
        app.buttons["Xenon menu"].tap()
        let shields = app.buttons["Privacy shields"]
        XCTAssertTrue(shields.waitForExistence(timeout: 5))
        shields.tap()

        XCTAssertTrue(app.staticTexts["Blocked on this page"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Domains connected"].exists)
        XCTAssertTrue(app.buttons["Show protection details"].exists)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad shields"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func readingFixture() throws -> (NWListener, URL) {
        // A real, scrollable document exercises WebKit's pan gesture and viewport.
        // Bind to loopback so the test owns its page on every simulator.
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = expectation(description: "Reading fixture is listening")
        let queue = DispatchQueue(label: "XenonUITests.readingPage")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Reading fixture</title><main style="height:400vh;padding-top:20vh">
        <p>Long article</p><p id="height"></p></main>
        <script>function measure(){document.getElementById('height').textContent='Viewport '+Math.round(visualViewport.height)}
        measure();visualViewport.addEventListener('resize',measure)</script>
        """
        let response = Data("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)".utf8)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        return (listener, try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/")))
    }
}
