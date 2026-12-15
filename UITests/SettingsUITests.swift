import XCTest

final class SettingsUITests: BrowserUITests {
    func testClearingSettingsSearchAcceptsANewQuery() {
        openSettings()
        app.buttons["Search Settings"].tap()
        waitForAddressKeyboard()
        app.typeText("private")
        let clear = app.buttons["Clear search"]
        XCTAssertTrue(clear.waitForExistence(timeout: uiTimeout))
        clear.tap()
        app.typeText("zoom")
        XCTAssertTrue(app.buttons["Page Zoom, in Website Settings"].waitForExistence(timeout: uiTimeout))
    }

    func testWalkthroughCanBeSkippedAndReplayedFromAbout() throws {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.walkthrough.seen": "NO"])
        let welcome = app.staticTexts["Welcome to Xenon"]
        XCTAssertTrue(welcome.waitForExistence(timeout: uiTimeout), "The first window should welcome a new user")
        app.buttons["Skip walkthrough"].tap()
        XCTAssertTrue(app.buttons["Xenon menu"].waitForExistence(timeout: controlTimeout))
        try relaunchUsingSavedValue(for: "-xenon.walkthrough.seen")
        openSettings()
        openSettingsPage("About")
        openSettingsPage("Replay Walkthrough")
        XCTAssertTrue(welcome.waitForExistence(timeout: controlTimeout))
        let next = app.buttons["Next"]
        next.tap()
        XCTAssertTrue(app.buttons["Search Engine"].waitForExistence(timeout: controlTimeout))
        next.tap()
        let blocker = app.switches["Block Ads and Trackers"].firstMatch
        XCTAssertTrue(blocker.waitForExistence(timeout: controlTimeout))
        let initial = try XCTUnwrap(blocker.value as? String)
        blocker.tap()
        XCTAssertNotEqual(blocker.value as? String, initial)
        app.buttons["Back"].firstMatch.tap()
        next.tap()
        XCTAssertNotEqual(blocker.value as? String, initial)
        blocker.tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["Find your tabs"].waitForExistence(timeout: controlTimeout))
        app.buttons["Finish walkthrough"].tap()
        XCTAssertTrue(app.buttons["Replay Walkthrough"].waitForExistence(timeout: controlTimeout))
    }

    func testWelcomeCookieChoiceCarriesIntoPrivacySettings() throws {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.walkthrough.seen": "NO"])
        let next = app.buttons["Next"]
        next.tap()
        XCTAssertTrue(app.buttons["Search Engine"].waitForExistence(timeout: uiTimeout))
        next.tap()
        XCTAssertTrue(app.switches["Block Ads and Trackers"].firstMatch.waitForExistence(timeout: uiTimeout))
        let answers = app.switches["Answer Cookie Popups"].firstMatch
        let original = try XCTUnwrap(answers.value as? String, "Privacy must offer Answer Cookie Popups")
        answers.tap()
        let changed = try XCTUnwrap(answers.value as? String)
        XCTAssertNotEqual(changed, original)
        app.buttons["Skip walkthrough"].tap()
        XCTAssertTrue(app.buttons["Xenon menu"].waitForExistence(timeout: uiTimeout))

        try relaunchUsingSavedValue(for: "-xenon.walkthrough.seen")
        openSettings()
        openSettingsPage("Privacy & Security")
        XCTAssertTrue(answers.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(answers.value as? String, changed)
        answers.switches.firstMatch.tap()
        XCTAssertEqual(answers.value as? String, original)
    }

    func testSettingsSurface() {
        let menu = app.buttons["Xenon menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: uiTimeout))
        menu.tap()

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: controlTimeout))
        settings.tap()

        // Settings is a sheet over the page, closed with its checkmark.
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: controlTimeout))
        XCTAssertTrue(app.buttons["App Icon"].isHittable, "Personalization must be visible when Settings opens")
        let search = app.buttons["Search"]
        revealSettingsControl(search)
        XCTAssertLessThan(app.buttons["App Icon"].frame.minY, search.frame.minY)
        search.tap()
        XCTAssertTrue(app.buttons["DuckDuckGo"].waitForExistence(timeout: controlTimeout))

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
            .firstMatch.waitForExistence(timeout: controlTimeout))
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].waitForExistence(timeout: controlTimeout))
    }

    func testWebsiteSettingsPanel() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("More Page Tools", "Website Settings")

        // The site's own switches, and the way into the filter lists.
        XCTAssertTrue(app.switches["Content Blockers"].waitForExistence(timeout: controlTimeout))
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
        XCTAssertTrue(reportButton.waitForExistence(timeout: controlTimeout))
        reportButton.tap()
        XCTAssertTrue(app.navigationBars["Report a Problem"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.staticTexts["Private tab: site address and page screenshot are omitted."].waitForExistence(timeout: controlTimeout))
        XCTAssertTrue(app.buttons["What went wrong?, Choose"].exists || app.staticTexts["What went wrong?"].exists)
        XCTAssertFalse(app.buttons["Attach Current Page Screenshot"].exists)
    }

    func testSettingsSearchLandsOnEachControlAndToolbarsOpenOnTheActiveLayout() {
        openSettings()
        for (query, control, page) in [("zoom", "Page Zoom", "Website Settings"),
                                       ("private", "Lock Private Tabs", "Private Browsing"),
                                       ("toolbar", "Toolbar Buttons", "Toolbars"),
                                       ("translate", "Translate Pages Into", "Features")] {
            XCTAssertFalse(app.searchFields["Search Settings"].exists)
            let search = app.buttons["Search Settings"]
            XCTAssertTrue(search.isHittable, "Settings should open with search beside Done")
            search.tap()
            let field = app.textFields["Search Settings"]
            XCTAssertTrue(field.waitForExistence(timeout: controlTimeout))
            waitForAddressKeyboard()
            XCTAssertEqual(field.frame.midY, app.buttons["Close search"].frame.midY, accuracy: 4,
                           "Search replaces the title within the header")
            // The list under the field changes with each letter, so the letters go to whatever has focus.
            app.typeText(query)
            let result = app.buttons[control + ", in " + page]
            XCTAssertTrue(result.waitForExistence(timeout: uiTimeout), "Searching \(query) must find \(control)")
            result.tap()
            XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: uiTimeout))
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
            let close = app.buttons["Close search"]
            XCTAssertTrue(close.waitForExistence(timeout: uiTimeout))
            close.tap()
            XCTAssertTrue(app.buttons["Search Settings"].waitForExistence(timeout: uiTimeout))
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: uiTimeout))
    }

    func testToolbarsNameFoldedLayoutsOnADeviceThatFolds() {
        configure(["-xenon.device.folds": "YES"])
        openSettings()
        openSettingsPage("Toolbars")
        XCTAssertTrue(app.segmentedControls.buttons["Unfolded"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.segmentedControls.buttons["Unfolded"].isSelected)
        XCTAssertTrue(app.segmentedControls.buttons["Folded"].exists)
    }

    func testWebsiteSettingsNameInheritedValuesAndResetOnlyThisSite() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("More Page Tools", "Website Settings")
        XCTAssertTrue(app.staticTexts["Default (100%)"].waitForExistence(timeout: uiTimeout),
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
        XCTAssertTrue(app.navigationBars["Start Page"].waitForExistence(timeout: uiTimeout))
        let background = app.buttons["Background"]
        XCTAssertTrue(background.waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(background.isEnabled, "Editing the section order must not disable Background")
        background.tap()
        XCTAssertTrue(app.navigationBars["Background"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.buttons["Match Theme"].exists)
    }

    @MainActor func testPrivateThemeOpensSupportForNonSubscribers() {
        openSettings()
        openSettingsPage("Private Browsing")
        let link = app.buttons["Private Theme"]
        XCTAssertTrue(link.waitForExistence(timeout: uiTimeout), "Private Browsing should show the private theme control")
        XCTAssertEqual(link.value as? String, "Locked")
        link.tap()
        XCTAssertTrue(app.staticTexts["Thank you!"].waitForExistence(timeout: uiTimeout))
        app.buttons["Back to Settings"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(link.value as? String, "Locked")
    }

    @MainActor func testLockedBrowserThemeOpensSupportWithoutSelectingIt() {
        openSettings()
        let theme = app.buttons["Browser Theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: uiTimeout), "Browser Theme must open a page")
        theme.tap()
        XCTAssertTrue(app.navigationBars["Browser Theme"].waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(app.buttons["T3 Code"].exists, "Undiscovered themes stay hidden")
        tryLockedChoice("Aurora", selected: "Default")
    }

    @MainActor func testLockedAppIconOpensSupportWithoutChangingTheIcon() {
        openSettings()
        app.buttons["App Icon"].tap()
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: uiTimeout))
        XCTAssertFalse(app.staticTexts["Discoveries"].exists, "An undiscovered icon must not reveal its section")
        tryLockedChoice("Aurora", selected: "Xenon")
    }

    @MainActor private func tryLockedChoice(_ title: String, selected: String) {
        let choice = app.buttons[title]
        XCTAssertTrue(choice.waitForExistence(timeout: uiTimeout), "Locked choices must remain visible")
        XCTAssertEqual(choice.value as? String, "Locked")
        // The underlying start page can also have a favorite named Xenon.
        let current = app.buttons.matching(identifier: selected).matching(NSPredicate(format: "isSelected == true"))
        XCTAssertEqual(current.count, 1)
        choice.tap()
        XCTAssertTrue(app.staticTexts["Thank you!"].waitForExistence(timeout: uiTimeout))
        app.buttons["Back to Settings"].tap()
        XCTAssertTrue(choice.waitForExistence(timeout: uiTimeout))
        XCTAssertEqual(current.count, 1)
        XCTAssertFalse(choice.isSelected)
    }

    func testSupportXenonOpensFromSettingsWithoutAnAccount() {
        openSettings()
        openSettingsPage("Support Xenon")
        XCTAssertTrue(app.staticTexts["Thank you!"].waitForExistence(timeout: uiTimeout),
                      "The support page should welcome visitors before they buy anything")
        XCTAssertTrue(app.buttons["Restore Purchases"].exists)
    }

    func testSettingsAboutOpensGeneralFeedbackSheet() {
        app.buttons["Xenon menu"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: controlTimeout))
        openSettingsPage("About")
        XCTAssertTrue(app.buttons["Send Feedback"].waitForExistence(timeout: controlTimeout))
        app.buttons["Send Feedback"].tap()
        XCTAssertTrue(app.navigationBars["Send Feedback"].waitForExistence(timeout: uiTimeout))
        XCTAssertTrue(app.staticTexts["Area"].waitForExistence(timeout: controlTimeout))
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
        XCTAssertTrue(app.staticTexts["© The EasyList authors"].waitForExistence(timeout: controlTimeout))
        XCTAssertTrue(app.links["https://easylist.to/"].exists)
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].waitForExistence(timeout: controlTimeout))
    }
}
