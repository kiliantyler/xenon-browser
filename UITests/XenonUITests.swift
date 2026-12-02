import XCTest

final class XenonUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launch()
    }

    func testAddressFloatsOverWebContent() {
        app.buttons["Xenon menu"].tap()
        app.buttons["New Private Tab"].tap()
        let address = app.textFields.firstMatch
        address.tap()
        address.typeText("about:blank\n")

        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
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

    func testVerticalTabsAndNewTabShell() {
        let expandTabs = app.buttons["Expand vertical tabs"]
        let collapseTabs = app.buttons["Collapse vertical tabs"]
        if expandTabs.waitForExistence(timeout: 2) {
            expandTabs.tap()
        } else {
            XCTAssertTrue(collapseTabs.waitForExistence(timeout: 3))
        }

        XCTAssertTrue(app.staticTexts["New Tab"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Add shortcut"].exists)
        XCTAssertTrue(app.buttons["Privacy shields"].exists)
        XCTAssertTrue(app.buttons["Xenon menu"].exists)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad vertical tabs"
        screenshot.lifetime = .keepAlways
        add(screenshot)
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
}
