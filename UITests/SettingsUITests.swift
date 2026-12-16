import XCTest

final class SettingsUITests: BrowserUITests {
    func testHapticStrengthPersistsWhenOpenedFromSearch() throws {
        configure(["-xenon.haptics.strength": "Standard"])
        openSettings()
        app.buttons["Search Settings"].tap()
        waitForAddressKeyboard()
        app.typeText("vibration")
        let result = app.buttons["Haptic Strength, in Haptics"]
        XCTAssertTrue(result.appears())
        result.tap()
        let preview = app.buttons["Try Haptics"]
        XCTAssertTrue(preview.appears())
        XCTAssertTrue(preview.isEnabled)
        app.buttons["Haptic Strength"].tap()
        app.buttons["Off"].tap()

        // The launch argument takes precedence until the relaunch drops it.
        try relaunchUsingSavedValue(for: "-xenon.haptics.strength")
        openSettings()
        openSettingsPage("Haptics")
        XCTAssertTrue(preview.appears())
        XCTAssertFalse(preview.isEnabled)
        let picker = app.buttons["Haptic Strength"]
        picker.tap()
        app.buttons["Strong"].tap()
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: true, timeout: uiTimeout))
        picker.tap()
        app.buttons["Off"].tap()
        XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: false, timeout: uiTimeout))
    }

    func testClearingSettingsSearchAcceptsANewQuery() {
        openSettings()
        app.buttons["Search Settings"].tap()
        waitForAddressKeyboard()
        app.typeText("private")
        let clear = app.buttons["Clear search"]
        XCTAssertTrue(clear.appears())
        clear.tap()
        app.typeText("zoom")
        XCTAssertTrue(app.buttons["Page Zoom, in Website Settings"].appears())
    }

    func testTestFlightWelcomeExplainsFeedbackWithoutASecondTip() throws {
        configure(["-xenon.walkthrough.seen": "NO", "-xenon.testFlight": "YES",
                   "-xenon.feedback.tipSeen": "NO", "-xenon.pill.bottom": "NO"])
        app.buttons["Next"].tap()
        let lesson = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "speech bubble")).firstMatch
        XCTAssertTrue(lesson.appears())
        // Terminate on the lesson itself, before the first-launch tour was marked complete.
        try relaunchUsingSavedValue(for: "-xenon.feedback.tipSeen")
        app.buttons["Next"].tap()
        XCTAssertTrue(app.buttons["Search Engine"].appears())
        XCTAssertFalse(lesson.exists)
        app.buttons["Skip walkthrough"].tap()
        XCTAssertTrue(app.buttons["Send Feedback"].appears())
        XCTAssertFalse(app.buttons["Dismiss feedback tip"].exists)
    }

    func testUpgradeHighlightsRespectAnOptOutAndReplayFromAbout() throws {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.version": "0.0.0", "-xenon.highlights.seen": "()",
                   "-xenon.highlights.pending": "()", "-xenon.privacy.cookiePopups": "NO"])
        let answers = app.switches["Answer Cookie Popups"].firstMatch
        XCTAssertTrue(answers.appears(), "The upgrade must offer the live switch without a tap")
        XCTAssertEqual(answers.value as? String, "0")
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Search your tabs"].appears())
        app.buttons["Back"].firstMatch.tap()
        XCTAssertEqual(answers.value as? String, "0")
        app.buttons["Close What’s New"].tap()
        XCTAssertTrue(answers.waitForNonExistence(timeout: uiTimeout))

        openSettings()
        openSettingsPage("About")
        XCTAssertTrue(app.buttons["Release Notes"].appears())
        openSettingsPage("What’s New")
        XCTAssertTrue(answers.appears())
        XCTAssertEqual(answers.value as? String, "0")
        app.buttons["Close What’s New"].tap()
        XCTAssertTrue(app.buttons["Replay Walkthrough"].appears())
    }

    func testHighlightsPageBySwipeAndSideTap() {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.version": "0.0.0", "-xenon.highlights.seen": "()",
                   "-xenon.highlights.pending": "()"])
        let first = app.staticTexts["Skip the cookie banner"]
        let second = app.staticTexts["Search your tabs"]
        XCTAssertTrue(first.appears())
        let page = app.scrollViews.containing(.staticText, identifier: "Skip the cookie banner").firstMatch
        let right = page.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.18))
        right.tap()
        XCTAssertTrue(second.appears(), "Tapping the trailing edge should advance")
        let nextPage = app.scrollViews.containing(.staticText, identifier: "Search your tabs").firstMatch
        nextPage.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.18)).tap()
        XCTAssertTrue(first.appears(), "Tapping the leading edge should go back")
        first.swipeLeft()
        XCTAssertTrue(second.appears(), "Swiping left should advance")
        second.swipeRight()
        XCTAssertTrue(first.appears(), "Swiping right should go back")
        app.buttons["Close What’s New"].tap()
    }

    func testHighlightEditPersistsInPrivacySettings() throws {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.version": "0.0.0", "-xenon.highlights.seen": "()",
                   "-xenon.highlights.pending": "()"])
        let answers = app.switches["Answer Cookie Popups"].firstMatch
        XCTAssertTrue(answers.appears(), "The upgrade must offer the live switch without a tap")
        let original = try XCTUnwrap(answers.value as? String)
        func changeChoice(from value: String) {
            // Tap the native thumb. The center sits on the seam between the thumb and track.
            let thumb = CGVector(dx: value == "1" ? 0.75 : 0.25, dy: 0.5)
            answers.switches.firstMatch.coordinate(withNormalizedOffset: thumb).tap()
            let toggled = NSPredicate(format: "value == %@", value == "1" ? "0" : "1")
            let settled = XCTNSPredicateExpectation(predicate: toggled, object: answers)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: uiTimeout), .completed)
        }
        changeChoice(from: original)
        let changed = try XCTUnwrap(answers.value as? String)
        XCTAssertNotEqual(changed, original)
        app.buttons["Close What’s New"].tap()
        XCTAssertTrue(answers.waitForNonExistence(timeout: uiTimeout))

        try relaunchUsingSavedValue(for: "-xenon.version")
        openSettings()
        openSettingsPage("Privacy & Security")
        XCTAssertTrue(answers.appears())
        XCTAssertEqual(answers.value as? String, changed)
        changeChoice(from: changed)
        XCTAssertEqual(answers.value as? String, original)
    }

    func testWalkthroughCanBeSkippedAndReplayedFromAbout() throws {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.walkthrough.seen": "NO"])
        let welcome = app.staticTexts["Welcome to Xenon"]
        XCTAssertTrue(welcome.appears(), "The first window should welcome a new user")
        app.buttons["Skip walkthrough"].tap()
        XCTAssertTrue(app.buttons["Xenon menu"].appears(within: controlTimeout))
        XCTAssertFalse(app.buttons["Send Feedback"].exists)
        try relaunchUsingSavedValue(for: "-xenon.walkthrough.seen")
        openSettings()
        openSettingsPage("About")
        openSettingsPage("Replay Walkthrough")
        XCTAssertTrue(welcome.appears(within: controlTimeout))
        let next = app.buttons["Next"]
        next.tap()
        XCTAssertTrue(app.buttons["Search Engine"].appears(within: controlTimeout))
        next.tap()
        let blocker = app.switches["Block Ads and Trackers"].firstMatch
        XCTAssertTrue(blocker.appears(within: controlTimeout))
        let initial = try XCTUnwrap(blocker.value as? String)
        blocker.tap()
        XCTAssertNotEqual(blocker.value as? String, initial)
        app.buttons["Back"].firstMatch.tap()
        next.tap()
        XCTAssertNotEqual(blocker.value as? String, initial)
        blocker.tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["Find your tabs"].appears(within: controlTimeout))
        app.buttons["Finish walkthrough"].tap()
        XCTAssertTrue(app.buttons["Replay Walkthrough"].appears(within: controlTimeout))
    }

    func testWelcomeCookieChoiceCarriesIntoPrivacySettings() throws {
        XCUIDevice.shared.orientation = .portrait
        configure(["-xenon.walkthrough.seen": "NO"])
        let next = app.buttons["Next"]
        next.tap()
        XCTAssertTrue(app.buttons["Search Engine"].appears())
        next.tap()
        XCTAssertTrue(app.switches["Block Ads and Trackers"].firstMatch.appears())
        let answers = app.switches["Answer Cookie Popups"].firstMatch
        let original = try XCTUnwrap(answers.value as? String, "Privacy must offer Answer Cookie Popups")
        answers.tap()
        let changed = try XCTUnwrap(answers.value as? String)
        XCTAssertNotEqual(changed, original)
        app.buttons["Skip walkthrough"].tap()
        XCTAssertTrue(app.buttons["Xenon menu"].appears())

        try relaunchUsingSavedValue(for: "-xenon.walkthrough.seen")
        openSettings()
        openSettingsPage("Privacy & Security")
        XCTAssertTrue(answers.appears())
        XCTAssertEqual(answers.value as? String, changed)
        answers.switches.firstMatch.tap()
        XCTAssertEqual(answers.value as? String, original)
    }

    func testSettingsSurface() {
        let menu = app.buttons["Xenon menu"]
        XCTAssertTrue(menu.appears())
        menu.tap()

        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.appears(within: controlTimeout))
        settings.tap()

        // Settings is a sheet over the page, closed with its checkmark.
        XCTAssertTrue(app.buttons["Done"].appears(within: controlTimeout))
        XCTAssertTrue(app.buttons["App Icon"].isHittable, "Personalization must be visible when Settings opens")
        let search = app.buttons["Search"]
        revealSettingsControl(search)
        XCTAssertLessThan(app.buttons["App Icon"].frame.minY, search.frame.minY)
        search.tap()
        XCTAssertTrue(app.buttons["DuckDuckGo"].appears(within: controlTimeout))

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
            .firstMatch.appears(within: controlTimeout))
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].appears(within: controlTimeout))
    }

    func testWebsiteSettingsPanel() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("More Page Tools", "Website Settings")

        // The site's own switches, and the way into the filter lists.
        XCTAssertTrue(app.switches["Content Blockers"].appears(within: controlTimeout))
        XCTAssertTrue(app.switches["Request Desktop Website"].exists)
        let details = app.buttons["Show protection details"]
        for _ in 0..<2 where !details.exists { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(details.exists)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Xenon iPad website settings"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // Opening Page Problem feedback from a Private tab allows URL sharing but never a page screenshot.
        let reportButton = app.buttons["Report a Problem with This Page"]
        let sheetList = app.collectionViews.firstMatch
        for _ in 0..<2 where !reportButton.exists {
            sheetList.swipeUp()
        }
        XCTAssertTrue(reportButton.appears(within: controlTimeout))
        reportButton.tap()
        XCTAssertTrue(app.navigationBars["Report a Problem"].appears())
        XCTAssertTrue(app.switches["Include Page URL"].firstMatch.appears(within: controlTimeout))
        XCTAssertTrue(app.buttons["What went wrong?, Choose"].exists || app.staticTexts["What went wrong?"].exists)
        XCTAssertFalse(app.buttons["Attach Current Page Screenshot"].exists)
    }

    // BrowserMenusTests covers the query matrix. All matches use one NavigationLink in SettingsView.
    func testSettingsSearchOpensToolbarsOnTheActiveLayout() {
        openSettings()
        XCTAssertFalse(app.searchFields["Search Settings"].exists)
        let search = app.buttons["Search Settings"]
        XCTAssertTrue(search.isHittable, "Settings should open with search beside Done")
        // On iPad the whole sheet rises with the keyboard, so measure the list against the sheet's own header.
        let firstRow = app.buttons["Browser Theme"]
        let done = app.buttons["Done"]
        let inset = firstRow.frame.minY - done.frame.minY
        search.tap()
        let field = app.textFields["Search Settings"]
        XCTAssertTrue(field.appears(within: controlTimeout))
        waitForAddressKeyboard()
        assertArrivesInPlace(firstRow, on: "Settings")
        XCTAssertEqual(firstRow.frame.minY - done.frame.minY, inset, accuracy: 1, "Opening search must add no inset")
        XCTAssertEqual(field.frame.midY, app.buttons["Close search"].frame.midY, accuracy: 4,
                       "Search replaces the title within the header")
        app.typeText("toolbar")
        let result = app.buttons["Toolbar Buttons, in Toolbars"]
        XCTAssertTrue(result.appears())
        result.tap()
        XCTAssertTrue(app.navigationBars["Toolbars"].appears())
        XCTAssertTrue(app.segmentedControls.buttons["Wide"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["Toolbar preview"].exists)
        app.navigationBars["Toolbars"].buttons.firstMatch.tap()
        let close = app.buttons["Close search"]
        XCTAssertTrue(close.appears())
        close.tap()
        XCTAssertTrue(app.buttons["Search Settings"].appears())
        waitForKeyboardDismissal()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: uiTimeout))
    }

    func testToolbarsNameFoldedLayoutsOnADeviceThatFolds() {
        configure(["-xenon.device.folds": "YES"])
        openSettings()
        openSettingsPage("Toolbars")
        XCTAssertTrue(app.segmentedControls.buttons["Unfolded"].appears())
        XCTAssertTrue(app.segmentedControls.buttons["Unfolded"].isSelected)
        XCTAssertTrue(app.segmentedControls.buttons["Folded"].exists)
    }

    func testWebsiteSettingsNameInheritedValuesAndResetOnlyThisSite() throws {
        _ = try openReadingFixture()
        app.buttons["Xenon menu"].tap()
        chooseMenuItem("More Page Tools", "Website Settings")
        XCTAssertTrue(app.staticTexts["Default (100%)"].appears(),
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
        XCTAssertTrue(app.navigationBars["Start Page"].appears())
        let background = app.buttons["Background"]
        XCTAssertTrue(background.appears())
        XCTAssertTrue(background.isEnabled, "Editing the section order must not disable Background")
        background.tap()
        XCTAssertTrue(app.navigationBars["Background"].appears())
        XCTAssertTrue(app.buttons["Match Theme"].exists)
    }

    @MainActor func testPrivateThemeOpensSupportForNonSubscribers() {
        openSettings()
        openSettingsPage("Private Browsing")
        let link = app.buttons["Private Theme"]
        XCTAssertTrue(link.appears(), "Private Browsing should show the private theme control")
        XCTAssertEqual(link.value as? String, "Locked")
        let before = link.frame
        link.tap()
        assertArrivesInPlace(app.staticTexts["Thank you!"], on: "Support Xenon")
        app.buttons["Back to Settings"].tap()
        assertArrivesInPlace(link, on: "Private Browsing", before: before)
        XCTAssertEqual(link.value as? String, "Locked")
    }

    @MainActor func testLockedBrowserThemeOpensSupportWithoutSelectingIt() {
        openSettings()
        let theme = app.buttons["Browser Theme"]
        XCTAssertTrue(theme.appears(), "Browser Theme must open a page")
        theme.tap()
        XCTAssertTrue(app.navigationBars["Browser Theme"].appears())
        XCTAssertFalse(app.buttons["T3 Code"].exists, "Undiscovered themes stay hidden")
        tryLockedChoice("Aurora", selected: "Default", on: "Browser Theme")
    }

    @MainActor func testLockedAppIconOpensSupportWithoutChangingTheIcon() {
        openSettings()
        app.buttons["App Icon"].tap()
        XCTAssertTrue(app.navigationBars["App Icon"].appears())
        XCTAssertFalse(app.staticTexts["Discoveries"].exists, "An undiscovered icon must not reveal its section")
        tryLockedChoice("Aurora", selected: "Xenon", on: "App Icon")
    }

    @MainActor private func tryLockedChoice(_ title: String, selected: String, on page: String) {
        let choice = app.buttons[title]
        XCTAssertTrue(choice.appears(), "Locked choices must remain visible")
        XCTAssertEqual(choice.value as? String, "Locked")
        // The underlying start page can also have a favorite named Xenon.
        let current = app.buttons.matching(identifier: selected).matching(NSPredicate(format: "isSelected == true"))
        XCTAssertEqual(current.count, 1)
        let before = choice.frame
        choice.tap()
        assertArrivesInPlace(app.staticTexts["Thank you!"], on: "Support Xenon")
        app.buttons["Back to Settings"].tap()
        assertArrivesInPlace(choice, on: page, before: before)
        XCTAssertEqual(current.count, 1)
        XCTAssertFalse(choice.isSelected)
    }

    func testSupportXenonOpensFromSettingsWithoutAnAccount() {
        openSettings()
        let row = app.buttons["Support Xenon"]
        revealSettingsControl(row)
        let before = row.frame
        openSettingsPage("Support Xenon")
        assertArrivesInPlace(app.staticTexts["Thank you!"], on: "Support Xenon")
        XCTAssertTrue(app.buttons["Restore Purchases"].exists)
        app.buttons["Back to Settings"].tap()
        assertArrivesInPlace(row, on: "Settings", before: before)
    }

    func testFeaturesOpensAndReturnsWithoutMoving() {
        openSettings()
        let row = app.buttons["Features"]
        revealSettingsControl(row)
        let before = row.frame
        row.tap()
        assertArrivesInPlace(app.switches["Link Previews"].firstMatch, on: "Features")
        app.navigationBars["Features"].buttons.firstMatch.tap()
        assertArrivesInPlace(row, on: "Settings", before: before)
    }

    func testSettingsAboutOffersBothTopicsAndLetsYouOptOutOfTriage() {
        seedLibrary("-xenon.feedback.draft.v1", Data("""
            {"draft":{"requestId":"\(UUID())","mode":"general","kind":"bug","title":"","notes":"General feedback",
            "includeDiagnostics":false,"siteSharing":"omit","images":[],"problems":[],"areas":[]},"refused":false}
            """.utf8))
        app.buttons["Xenon menu"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Done"].appears(within: controlTimeout))
        openSettingsPage("About")
        XCTAssertTrue(app.buttons["Send Feedback"].appears(within: controlTimeout))
        app.buttons["Send Feedback"].tap()
        guard app.buttons["This Page"].appears() else { return XCTFail("About should open the feedback topic sheet") }
        app.buttons["Xenon in General"].tap()
        XCTAssertTrue(app.navigationBars["Send Feedback"].appears())
        XCTAssertTrue(app.staticTexts["Area"].appears(within: controlTimeout))
        let diagnostics = app.switches["Include Browser Diagnostics"]
        revealSettingsControl(diagnostics)
        XCTAssertTrue(diagnostics.isHittable)
        let triage = app.switches["AI triage"]
        revealSettingsControl(triage)
        XCTAssertEqual(triage.value as? String, "1")
        let send = app.buttons["feedback.sendButton"]
        XCTAssertTrue(send.isEnabled)
        let email = app.links["Email Support"]
        XCTAssertFalse(email.exists)
        triage.switches.firstMatch.tap()
        XCTAssertTrue(email.appears())
        XCTAssertFalse(send.isEnabled)
        diagnostics.switches.firstMatch.tap()
        XCTAssertEqual(triage.value as? String, "0")
        XCTAssertFalse(send.isEnabled)
    }

    func testAcknowledgementsCreditAComponentWithItsLicence() {
        openSettings()
        openSettingsPage("About")
        openSettingsPage("Acknowledgements")
        // A row reads as the component and what Xenon uses it for.
        openSettingsPage("EasyList and EasyPrivacy, Ad and tracker blocking")
        XCTAssertTrue(app.staticTexts["© The EasyList authors"].appears(within: controlTimeout))
        XCTAssertTrue(app.links["https://easylist.to/"].exists)
        XCTAssertTrue(app.staticTexts["GNU GENERAL PUBLIC LICENSE Version 3, 29 June 2007"].appears(within: controlTimeout))
    }
}
