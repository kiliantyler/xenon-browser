import XCTest

final class XenonUITests: BrowserUITests {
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

    func testReturnOpensTheCompletedLocalService() throws {
        let url = try readingFixture(title: "Local service")
        let host = "127.0.0.1:\(try XCTUnwrap(url.port))"
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
        openTab(named: "New Tab")
        let address = app.textFields.firstMatch
        address.typeText(String(host.dropLast()))
        XCTAssertTrue(app.buttons[host + ", " + host].waitForExistence(timeout: uiTimeout))
        // A matching suggestion may appear before the field publishes its completed suffix.
        waitForAddress(address, toEqual: host)
        address.typeText("\n")
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
    }

    func testTypingAnAddressSuggestsASiteToOpen() {
        // A private tab asks no search engine, so the site comes from the list Xenon ships.
        openPrivateTab()
        app.textFields.firstMatch.typeText("wikip")
        XCTAssertTrue(app.buttons["Wikipedia, wikipedia.org"].waitForExistence(timeout: uiTimeout))
    }
}
