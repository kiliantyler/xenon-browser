#if !SWIFT_PACKAGE && os(iOS)
import Combine
import Foundation
import WebKit
import XCTest
@testable import Xenon
import XenonCore

@MainActor
final class BrowserPrivacyTests: XCTestCase {
    func testDarkPageImportsFromAnOpaqueSheetRespectWebKitRules() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let bundled = fixture.directory.appending(path: "bundled.txt")
        try edition("1", rule: "/blocked.css$stylesheet").write(to: bundled)
        let filters = FilterLists(defaults: fixture.defaults, directory: fixture.directory.appending(path: "Fetched"),
                                  bundled: [.ads: bundled], store: fixture.ruleStore)
        fixture.defaults.set("On", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser(filterLists: filters)
        await browser.prepareContentRules()
        let cdn = try LocalPageFixture(allowsCrossOrigin: true) { path in
            let css = path == "/parent.css" ? "@import '/allowed.css'; @import '/blocked.css';" : "body { color: navy }"
            return ("text/css", Data(css.utf8))
        }
        let parent = try cdn.url("/parent.css")
        let local = try LocalPageFixture { _ in
            ("text/html", Data("<link rel=stylesheet href='\(parent)'><body>Article</body>".utf8))
        }
        let tab = try XCTUnwrap(browser.selectedTab)
        let child = try cdn.url("/blocked.css").absoluteString
        tab.stylesheetConfiguration.protocolClasses = [BrowserSessionTests.FixtureSheet.self]
        // The transport has a synthetic HTTPS endpoint. WebKit checks the real loopback import.
        tab.stylesheetPolicy = { _, frame, view in
            try await DarkPages.allowsStylesheet(child, in: frame, of: view)
        }
        let view = tab.displayWebView()
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        XCTAssertGreaterThan(cdn.count("/allowed.css"), 0)
        let opaque = try await view.callAsyncJavaScript("""
            try { document.querySelector('link').sheet.cssRules; return false; }
            catch (error) { return error.name === 'SecurityError'; }
            """, contentWorld: .defaultClient)
        XCTAssertEqual(opaque as? Bool, true)
        _ = try await view.evaluateJavaScript("document.cookie = 'fixture=present; path=/'")
        let probe = try await DarkPages.allowsStylesheet(cdn.url("/probe.css").absoluteString, in: nil, of: view)
        XCTAssertTrue(probe)
        XCTAssertEqual(cdn.count("/probe.css"), 1)
        XCTAssertFalse(cdn.sentCookieOrReferrer("/probe.css"), "An extra preload must not send cookies or a referrer")
        let allowed = try await DarkPages.allowsStylesheet(cdn.url("/allowed.css").absoluteString, in: nil, of: view)
        XCTAssertTrue(allowed, "A loaded import can be themed even though its parent hides its rules")
        let read = """
            try { return !!(await webkit.messageHandlers.darkPages.postMessage('https://assets.example/card.css')); }
            catch { return false; }
            """
        let blocked = try await view.callAsyncJavaScript(read, contentWorld: .defaultClient)
        XCTAssertEqual(blocked as? Bool, false)
        XCTAssertEqual(cdn.count("/blocked.css"), 0)
        await completedNavigation(of: tab) { browser.toggleShields(for: tab) }
        let exempt = try await view.callAsyncJavaScript(read, contentWorld: .defaultClient)
        XCTAssertEqual(exempt as? Bool, true)
        XCTAssertGreaterThan(cdn.count("/blocked.css"), 0)
    }

    func testRefreshProtectsExistingAndNewTabsInAnotherWindow() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { path in
            if path.contains(".png") { return ("image/png", LocalPageFixture.pixel) }
            let html = "<img src='/old.png?slot=\(path)'><img src='/new.png?slot=\(path)'>"
            return ("text/html", Data(html.utf8))
        }
        let bundled = fixture.directory.appending(path: "bundled.txt")
        try edition("1", rule: "/old.png$image").write(to: bundled)
        let update = edition("2", rule: "/new.png$image")
        fixture.defaults.removeObject(forKey: "xenon.filters.checked")
        var downloads = 0
        let lists = FilterLists(defaults: fixture.defaults, directory: fixture.directory.appending(path: "Fetched"),
                                bundled: [.ads: bundled], store: fixture.ruleStore, fetch: { url in
            guard url.lastPathComponent == "easylist.txt" else { throw URLError(.notConnectedToInternet) }
            downloads += 1
            return update
        })
        let first = await fixture.browser(filterLists: lists)
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        await first.prepareContentRules()
        await second.prepareContentRules()
        let existing = try XCTUnwrap(second.selectedTab)
        let before = try local.url("/before")
        await completedNavigation(of: existing) { existing.load(before); _ = existing.displayWebView() }
        XCTAssertEqual(local.count("/new.png?slot=/before"), 1)
        XCTAssertEqual(local.count("/old.png?slot=/before"), 0)
        await first.refreshFilters()
        await second.refreshFilters()
        XCTAssertEqual(downloads, 1)
        for (path, tab) in [("/existing", existing), ("/fresh", second.newTab(select: false))] {
            let url = try local.url(path)
            await completedNavigation(of: tab) { tab.load(url); _ = tab.displayWebView() }
            XCTAssertEqual(local.count("/old.png?slot=" + path), 1)
            XCTAssertEqual(local.count("/new.png?slot=" + path), 0)
        }
        await second.noteLeaving().value
    }

    func testChangingOnlyTheSearchEngineSavesWithoutUpdatingPrivacyRules() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        XCTAssertNil(browser.privacyError)

        var privacyResults = 0
        let observer = browser.$privacyError.dropFirst().sink { _ in privacyResults += 1 }
        browser.preferences.searchEngine = .brave
        await browser.prepareContentRules()
        await browser.noteLeaving().value

        XCTAssertEqual(privacyResults, 0)
        XCTAssertEqual(try fixture.read(BrowserPreferences.self, key: "browser.preferences.v1").searchEngine, .brave)
        withExtendedLifetime(observer) {}
    }

    func testLocalRulesReachFirstAndLazyPagesAndFollowSiteAndPrivateSettings() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { path in
            if path.contains(".png") { return ("image/png", LocalPageFixture.pixel) }
            let slot = path.dropFirst()
            let html = "<title>Local rule fixture</title><img src='/blocked.png?slot=\(slot)'><img src='/allowed.png?slot=\(slot)'>"
            return ("text/html", Data(html.utf8))
        }
        let frontURL = try local.url("/front")
        let lazyURL = try local.url("/lazy")
        try fixture.write([
            BrowserFixture.Tab(title: "Front", url: frontURL, group: nil, selected: true),
            BrowserFixture.Tab(title: "Lazy", url: lazyURL, group: nil, selected: nil)
        ], key: "browser.session.v1")
        let bundled = fixture.directory.appending(path: "bundled.txt")
        try edition("1", rule: "/blocked.png$image").write(to: bundled)
        let filters = FilterLists(defaults: fixture.defaults, directory: fixture.directory.appending(path: "Fetched"),
                                  bundled: [.ads: bundled], store: fixture.ruleStore)
        let browser = await fixture.browser(filterLists: filters)
        defer { browser.noteLeaving() }
        await browser.prepareContentRules()
        XCTAssertEqual(filters.compiledVersions(), ["easylist": "1"])

        let front = try XCTUnwrap(browser.selectedTab)
        await completedNavigation(of: front) { _ = front.displayWebView() }
        XCTAssertEqual(local.count("/allowed.png?slot=front"), 1)
        XCTAssertEqual(local.count("/blocked.png?slot=front"), 0)

        await completedNavigation(of: front) { browser.toggleShields(for: front) }
        XCTAssertEqual(local.count("/allowed.png?slot=front"), 2)
        XCTAssertEqual(local.count("/blocked.png?slot=front"), 1)

        let lazy = try XCTUnwrap(browser.tabs.first { $0.url == lazyURL })
        XCTAssertNil(lazy.loadedWebView)
        browser.openInSplitView(lazy)
        await completedNavigation(of: lazy) { _ = lazy.displayWebView() }
        XCTAssertEqual(local.count("/allowed.png?slot=lazy"), 1)
        XCTAssertEqual(local.count("/blocked.png?slot=lazy"), 1)

        await completedNavigation(of: front) { browser.toggleShields(for: front) }
        let privateTab = browser.newTab(isPrivate: true, url: try local.url("/private"))
        await completedNavigation(of: privateTab) { _ = privateTab.displayWebView() }
        XCTAssertEqual(local.count("/allowed.png?slot=private"), 1)
        XCTAssertEqual(local.count("/blocked.png?slot=private"), 0)

        fixture.defaults.set(false, forKey: BrowserStore.privateBlockingKey)
        await completedNavigation(of: privateTab) { browser.refreshPrivacy() }
        XCTAssertEqual(local.count("/allowed.png?slot=private"), 2)
        XCTAssertEqual(local.count("/blocked.png?slot=private"), 1)
    }

    func testRefreshKeepsTheLastCompleteEditionAndHonorsTheForegroundInterval() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let bundled = fixture.directory.appending(path: "bundled.txt")
        let fetched = fixture.directory.appending(path: "Fetched")
        let previous = edition("2", rule: "/after.png$image\n##.sponsored")
        try edition("1", rule: "/before.png$image").write(to: bundled)
        var instant = Date(timeIntervalSince1970: 1_700_000_000)
        var remote = previous
        var requests = 0
        var compiles: [String] = []
        fixture.defaults.removeObject(forKey: "xenon.filters.checked")
        let filters = FilterLists(
            defaults: fixture.defaults, directory: fetched, bundled: [.ads: bundled], store: fixture.ruleStore,
            now: { instant },
            fetch: { url in
                requests += 1
                XCTAssertEqual(url.scheme, "https")
                guard url.lastPathComponent == "easylist.txt" else { throw URLError(.notConnectedToInternet) }
                if remote.isEmpty { throw URLError(.serverCertificateUntrusted) }
                return remote
            },
            compiler: { store, id, json in
                compiles.append(id)
                // The second part must fail after the first was successfully compiled.
                if id.hasSuffix(".3.1") { throw CocoaError(.fileWriteUnknown) }
                return try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json)
            }
        )

        let cold = await filters.load()
        XCTAssertEqual(cold[.ads]?.count, 1)
        let coldCompiles = compiles
        let warm = await filters.load()
        XCTAssertEqual(warm[.ads]?.count, 1)
        XCTAssertEqual(compiles, coldCompiles)

        let accepted = await filters.refresh()
        XCTAssertEqual(accepted[.ads]?.count, 2)
        XCTAssertEqual(filters.compiledVersions(), ["easylist": "2"])
        XCTAssertEqual(requests, 2)
        let tooSoon = await filters.refresh()
        XCTAssertTrue(tooSoon.isEmpty)
        XCTAssertEqual(requests, 2)

        instant.addTimeInterval(86_401)
        remote = Data()
        let declined = await filters.refresh()
        XCTAssertTrue(declined.isEmpty)
        XCTAssertEqual(requests, 4)
        XCTAssertEqual(filters.compiledVersions(), ["easylist": "2"])
        instant.addTimeInterval(86_401)
        remote = edition("3", rule: "/wrong.png$image\n##.advert")
        let rejected = await filters.refresh()
        XCTAssertTrue(rejected.isEmpty)
        XCTAssertTrue(compiles.contains { $0.hasSuffix(".3.1") })
        XCTAssertEqual(filters.compiledVersions(), ["easylist": "2"])
        XCTAssertEqual(try Data(contentsOf: fetched.appending(path: "easylist.txt")), previous)
        let identifiers = await fixture.ruleStore.availableIdentifiers() ?? []
        XCTAssertFalse(identifiers.contains { $0.contains(".easylist.3.") })

        let reopened = FilterLists(defaults: fixture.defaults, directory: fetched, bundled: [:], store: fixture.ruleStore)
        let afterRelaunch = await reopened.load()
        XCTAssertEqual(afterRelaunch[.ads]?.count, 2)
        XCTAssertEqual(reopened.compiledVersions(), ["easylist": "2"])
        instant.addTimeInterval(86_401)
        remote = edition("4", rule: "/later.png$image")
        let recovered = await filters.refresh()
        XCTAssertNotNil(recovered[.ads])
        XCTAssertEqual(filters.compiledVersions(), ["easylist": "4"])
    }

    private func edition(_ version: String, rule: String) -> Data {
        Data("[Adblock Plus 2.0]\n! Version: \(version)\n\(rule)\n".utf8)
    }
}
#endif
