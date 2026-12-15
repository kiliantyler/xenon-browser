import XCTest

final class AddressUITests: BrowserUITests {
    func testTypingReplacesOnlyTheCompletedAddressSuffix() {
        openPrivateTab()
        let address = app.textFields.firstMatch
        address.typeText("wikip")
        waitForAddress(address, toEqual: "wikipedia.org")
        address.typeText("x")
        waitForAddress(address, toEqual: "wikipx")
    }

    func testAddressSuggestionIdentifiesAndSwitchesToTheOpenSite() throws {
        _ = try openReadingFixture()
        openPrivateTab()
        app.textFields.firstMatch.typeText("reading")
        let match = app.buttons.matching(NSPredicate(
            format: "label CONTAINS 'Reading fixture' AND label CONTAINS 'Switch to Tab'"
        )).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(match.label.contains("127.0.0.1"), "A tab suggestion must identify its site alongside the title")
        match.tap()
        XCTAssertTrue(app.webViews.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
    }

    func testPrivateAddressSuggestionsOmitRegularVisits() throws {
        let title = "Regular suggestion fixture"
        let url = try readingFixture(title: title)
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions")
        app.buttons["Close Tab"].tap()
        openTab(named: "New Tab")
        app.textFields.firstMatch.typeText(title)
        let visit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                                     title, "127.0.0.1")).firstMatch
        XCTAssertTrue(visit.waitForExistence(timeout: uiTimeout), "The regular visit is offered in a regular tab")

        let cancel = app.buttons["Cancel"]
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: uiTimeout))
        openPrivateTab()
        app.textFields.firstMatch.typeText(title)
        XCTAssertTrue(app.buttons[title + ", Search"].waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(visit.exists, "The regular visit must never be offered in a private tab")
    }

    func testPrivateAddressKeepsItsAccessibleStateWhileTyping() {
        openPrivateTab()
        let address = app.textFields.firstMatch
        address.typeText("wikip")
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH 'wikip'"), object: address)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: uiTimeout), .completed)
        XCTAssertEqual(address.label, "Address, Private Browsing")
    }

    func testShareOffersTheAddressOfAFailedPage() throws {
        let url = try openFailedPage()
        app.buttons["Share"].firstMatch.tap()
        let share = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: uiTimeout), "A failed page still has a shareable URL")
        XCTAssertTrue(share.descendants(matching: .any)[try XCTUnwrap(url.host)].firstMatch.waitForExistence(timeout: uiTimeout))
    }

    private func openFailedPage() throws -> URL {
        let url = try readingFixture().appendingPathComponent("unreachable")
        openPrivateTab()
        openAddress(url.absoluteString)
        XCTAssertTrue(app.staticTexts["PageErrorTitle"].waitForExistence(timeout: uiTimeout))

        return url
    }

    @MainActor func testErrorMessageStaysClearOfTheSideToolbar() {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.pill.buttons": "backForward,share,handle,tabs,search,darkPage",
                   "-xenon.pill.onRight": "YES", "-xenon.pill.bottom": "NO", "-xenon.pill.fraction": "1",
                   "-xenon.address.folded": "Bottom", "-xenon.address.open": "Bottom",
                   "-xenon.defaultBrowser.offerDone": "YES"])
        openPrivateTab()
        // A cleartext destination fails locally with a long, multi-line explanation.
        let address = "http://ipv4.download.example.invalid/file"
        app.textFields.firstMatch.typeText(address)
        app.buttons[address + ", Open Address"].tap()
        let reason = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'App Transport Security'")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: uiTimeout))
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
        XCTAssertTrue(app.staticTexts[url.host ?? "127.0.0.1"].waitForExistence(timeout: uiTimeout))

        let stage = app.buttons["PageErrorStage"]
        if stage.exists {
            stage.tap()
            XCTAssertTrue(app.staticTexts["IonDriftScore"].waitForExistence(timeout: uiTimeout))
        }

        let edit = app.buttons["Edit Address"]
        XCTAssertTrue(edit.exists, "A failed navigation offers to edit its address")
        edit.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, url.absoluteString)
    }

    func testKeyboardCommandsActOnTheTabInFrontWithoutInterruptingTyping() throws {
        let url = try readingFixture(title: "Keyboard article")
        openTab(named: "New Tab")
        openAddress(url.absoluteString)
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Long article"].waitForExistence(timeout: uiTimeout))
        app.typeKey("l", modifierFlags: .command)
        openAddress(url.absoluteString + "saved")
        let saved = page.staticTexts["Saved destination"]
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        // Back and Forward.
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(saved.waitForNonExistence(timeout: uiTimeout))
        app.typeKey("]", modifierFlags: .command)
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        // Reload asks the page again.
        let reloaded = try XCTUnwrap(origin).nextResponse(for: "/saved")
        app.typeKey("r", modifierFlags: .command)
        wait(for: [reloaded], timeout: uiTimeout)
        // Find on Page opens the page's find bar.
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: uiTimeout))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        // Command-L puts the address in front, and letters typed there stay letters.
        let address = app.textFields.firstMatch
        app.typeKey("l", modifierFlags: .command)
        let focused = NSPredicate { _, _ in address.value(forKey: "hasKeyboardFocus") as? Bool == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: nil)], timeout: uiTimeout),
                       .completed)
        app.typeText("frt")
        let typed = NSPredicate { _, _ in (address.value as? String)?.hasSuffix("frt") == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: typed, object: nil)], timeout: uiTimeout),
                       .completed)
        XCTAssertTrue(saved.exists, "Typing in the address leaves the page where it is")
        app.buttons["Cancel"].firstMatch.tap()
        // Next and Previous Tab go round the group; Reopen Closed Tab brings back the one just closed.
        let tabs = app.buttons["Tabs"].firstMatch
        let count = try XCTUnwrap(tabs.value as? String)
        XCTAssertGreaterThan(Int(count) ?? 0, 1)
        app.typeKey("]", modifierFlags: [.command, .shift])
        XCTAssertTrue(saved.waitForNonExistence(timeout: uiTimeout))
        app.typeKey("[", modifierFlags: [.command, .shift])
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("Tab Actions", "Close Tab")
        XCTAssertTrue(saved.waitForNonExistence(timeout: uiTimeout))
        let reopened = try XCTUnwrap(origin).nextResponse(for: "/saved")
        app.typeKey("t", modifierFlags: [.command, .shift])
        wait(for: [reopened], timeout: uiTimeout)
        XCTAssertTrue(saved.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(tabs.value as? String, count)
    }
}
