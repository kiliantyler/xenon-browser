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
        let field = address.frame
        XCTAssertTrue(page.frame.contains(CGPoint(x: field.midX, y: field.midY)),
                      "The address bar should overlay the page rather than reserve a toolbar row.")

        let move = app.buttons["browser.moveControls"]
        move.tap()
        let startedAtTop = field.midY < page.frame.midY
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
        waitForPlacement(atTop: !startedAtTop)
        move.tap()
        waitForPlacement(atTop: startedAtTop)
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
        page.swipeUp()
        XCTAssertTrue(app.buttons["browser.domainPill"].waitForExistence(timeout: 5))
        page.swipeDown()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
    }

    func testTabOverviewSelectsAndClosesAPrivateTab() {
        app.buttons["Xenon menu"].tap()
        app.buttons["New Private Tab"].tap()
        let tabs = app.buttons["Tabs"].firstMatch
        tabs.tap()
        let overview = app.buttons["Close tab overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        let privateTab = app.buttons["Private tab, New Tab"].firstMatch
        privateTab.tap()
        XCTAssertFalse(overview.exists)
        XCTAssertTrue(app.staticTexts["Private Browsing"].exists)
        tabs.tap()
        app.buttons["Close private tab, New Tab"].firstMatch.tap()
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
