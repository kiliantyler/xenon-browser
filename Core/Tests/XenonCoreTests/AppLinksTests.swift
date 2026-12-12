import Foundation
import Testing
@testable import XenonCore

@Suite("Open Links in Apps")
struct AppLinksTests {
    private let reddit = LinkApp(name: "Reddit", sites: ["reddit.com"], schemes: ["reddit"])
    private let apollo = LinkApp(name: "Apollo", sites: ["reddit.com"], schemes: ["apollo"], rewrite: "apollo://{rest}")
    private let maps = LinkApp(name: "Google Maps", sites: ["google.com/maps"])
    private let store = LinkApp(name: "App Store", sites: ["apps.apple.com"], schemes: ["itms-apps"])
    private var catalog: [LinkApp] { [reddit, apollo, maps, store] }
    private let post = URL(string: "https://www.reddit.com/r/swift/comments/1")!

    @Test func otherLinksAskOnlyAboutAnAppThatIsOffered() {
        var rules = LinkRules()
        #expect(rules.verdict(for: post, catalog: catalog, installed: []) == .stay)

        let asked = LinkPrompt(url: post, key: "reddit.com", isScheme: false, apps: [reddit])
        #expect(rules.verdict(for: post, catalog: catalog, installed: ["Reddit"]) == .ask(asked))

        // An app switched on by hand is offered, ahead of the site's own; one switched off is not.
        rules.offered = ["Apollo": true, "Reddit": false]
        let byHand = LinkPrompt(url: post, key: "reddit.com", isScheme: false, apps: [apollo])
        #expect(rules.verdict(for: post, catalog: catalog, installed: ["Reddit"]) == .ask(byHand))

        // A site's app takes only the paths it claims.
        let search = URL(string: "https://www.google.com/search?q=maps")!
        #expect(rules.verdict(for: search, catalog: catalog, installed: ["Google Maps"]) == .stay)

        rules.otherSites = .allow
        #expect(rules.verdict(for: post, catalog: catalog, installed: []) == .open(apollo))
        #expect(rules.verdict(for: search, catalog: catalog, installed: []) == .open(nil))
        rules.otherSites = .deny
        #expect(rules.verdict(for: post, catalog: catalog, installed: ["Reddit"]) == .stay)
    }

    @Test func aRememberedSiteAnswersForItsLinks() throws {
        var rules = LinkRules()
        guard case .ask(let prompt) = rules.verdict(for: post, catalog: catalog, installed: ["Reddit"]) else {
            Issue.record("An installed app's site asks")
            return
        }
        rules.remember(opens: true, in: reddit, for: prompt)
        #expect(rules.verdict(for: post, catalog: catalog, installed: []) == .open(reddit))
        rules.remember(opens: false, in: reddit, for: prompt)
        #expect(rules.verdict(for: post, catalog: catalog, installed: ["Reddit"]) == .stay)

        // The narrower of two remembered sites answers, whatever the other links do.
        rules.otherSites = .deny
        rules.sites = ["google.com": LinkRule(opens: false), "google.com/maps": LinkRule(opens: true, app: "Google Maps")]
        let place = URL(string: "https://www.google.com/maps/place/Portland")!
        #expect(rules.verdict(for: place, catalog: catalog, installed: []) == .open(maps))

        let saved = try JSONDecoder().decode(LinkRules.self, from: JSONEncoder().encode(rules))
        #expect(saved == rules)
    }

    @Test func aDeeplinkFollowsItsScheme() {
        var rules = LinkRules()
        let app = URL(string: "itms-apps://apps.apple.com/app/id1")!
        guard case .ask(let prompt) = rules.verdict(for: app, catalog: catalog, installed: []) else {
            Issue.record("A scheme with no answer asks")
            return
        }
        #expect(prompt == LinkPrompt(url: app, key: "itms-apps", isScheme: true, apps: [store]))

        rules.remember(opens: true, in: nil, for: prompt)
        rules.otherSchemes = .deny
        #expect(rules.verdict(for: app, catalog: catalog, installed: []) == .open(nil))
        #expect(rules.verdict(for: URL(string: "unknown://x")!, catalog: catalog, installed: []) == .stay)
    }

    @Test func aSavedSiteCanAskWithOtherSitesDenied() throws {
        var rules = LinkRules()
        rules.otherSites = .deny
        rules.sites["reddit.com"] = LinkRule(opens: false, app: "Reddit")
        rules.setSiteChoice(.ask, for: "reddit.com")

        let saved = try JSONDecoder().decode(LinkRules.self, from: JSONEncoder().encode(rules))
        let prompt = LinkPrompt(url: post, key: "reddit.com", isScheme: false, apps: [reddit])
        #expect(saved.verdict(for: post, catalog: catalog, installed: ["Reddit"]) == .ask(prompt))
    }

    @Test func aSavedSchemeCanAskWithOtherSchemesAllowed() throws {
        var rules = LinkRules()
        rules.otherSchemes = .allow
        let address = try #require(URL(string: "itms-apps://apps.apple.com/app/id1"))
        rules.setSchemeChoice(.deny, for: "itms-apps")
        rules.setSchemeChoice(.ask, for: "itms-apps")

        let saved = try JSONDecoder().decode(LinkRules.self, from: JSONEncoder().encode(rules))
        let prompt = LinkPrompt(url: address, key: "itms-apps", isScheme: true, apps: [store])
        #expect(saved.verdict(for: address, catalog: catalog, installed: []) == .ask(prompt))
    }

    @Test func olderSavedLinkChoicesKeepTheirAnswers() throws {
        let data = Data("""
        {"sites":{"reddit.com":{"opens":true,"app":"Reddit"}},"schemes":{"itms-apps":false},
         "otherSites":"deny","otherSchemes":"allow","offered":{}}
        """.utf8)
        let rules = try JSONDecoder().decode(LinkRules.self, from: data)
        let address = try #require(URL(string: "itms-apps://apps.apple.com/app/id1"))
        #expect(rules.verdict(for: post, catalog: catalog, installed: []) == .open(reddit))
        #expect(rules.verdict(for: address, catalog: catalog, installed: []) == .stay)
    }

    @Test func anAppThatClaimsNoSiteOpensByItsOwnAddress() {
        #expect(apollo.address(for: post).absoluteString == "apollo://www.reddit.com/r/swift/comments/1")
        #expect(reddit.address(for: post) == post)
    }
}

#if !SWIFT_PACKAGE && os(iOS)
import XCTest
@testable import Xenon

@MainActor
final class LinkConsentTests: XCTestCase {
    func testSupersededPromptsCannotOpenOrReplaceANewerChoice() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        var attempts = 0
        let first = await fixture.browser(handLink: { _, _ in attempts += 1; return true })
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        let source = try XCTUnwrap(first.selectedTab)
        let app = LinkApp(name: "Fixture", sites: ["sample.test"], schemes: ["sample"])
        for address in ["sample://item", "https://sample.test/maps/item"] {
            let url = try XCTUnwrap(URL(string: address))
            guard case .ask(let prompt) = first.linkRules.verdict(for: url, catalog: [app], installed: ["Fixture"])
            else { return XCTFail("Expected an initial prompt") }
            source.linkPrompt = prompt
            if prompt.isScheme { second.linkRules.otherSchemes = .deny }
            else {
                second.linkRules.sites["sample.test/maps"] = LinkRule(opens: true)
                second.linkRules.setSiteChoice(.ask, for: "sample.test/maps")
            }
            XCTAssertNil(source.linkPrompt)
            let opened = await first.open(prompt, in: app, always: true)
            XCTAssertFalse(opened)
        }
        XCTAssertEqual(attempts, 0)
        XCTAssertNil(first.linkRules.schemes["sample"])
        XCTAssertNil(first.linkRules.sites["sample.test"])
        await first.noteLeaving().value
    }

    func testAlwaysOpenDoesNotOverrideANewerDefaultOrCoveringSiteRule() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        weak var other: BrowserStore?
        let first = await fixture.browser(handLink: { url, _ in
            if url.scheme == "sample" { other?.linkRules.otherSchemes = .deny }
            else if url.host == "nested.example.test" {
                other?.linkRules.sites["example.test"] = LinkRule(opens: false)
            } else { other?.linkRules.otherSites = .deny }
            return true
        })
        let second = fixture.launch(sceneID: "second", sharing: first)
        other = second
        await second.finishRestoration()
        let app = LinkApp(name: "Fixture", sites: ["sample.test", "nested.example.test"], schemes: ["sample"])
        for address in ["sample://item", "https://nested.example.test/page", "https://sample.test/page"] {
            let url = try XCTUnwrap(URL(string: address))
            guard case .ask(let prompt) = first.linkRules.verdict(for: url, catalog: [app], installed: ["Fixture"])
            else { return XCTFail("Expected a choice for \(address)") }
            let opened = await first.open(prompt, in: app, always: true)
            XCTAssertTrue(opened)
            XCTAssertEqual(second.linkRules.verdict(for: url, catalog: [app], installed: ["Fixture"]), .stay)
        }
        await first.noteLeaving().value
    }

    func testLateAppDiscoveryCannotOverrideAnotherWindowsDenialOrSurviveRetirement() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = await fixture.browser()
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        let tab = try XCTUnwrap(first.selectedTab)
        first.linkRules.otherSites = .allow
        let url = URL(string: "https://handoff.example/article")!
        XCTAssertEqual(tab.linkVerdict(url), .open(nil))
        tab.onAppFound?(url)
        XCTAssertEqual(second.linkRules.sites["handoff.example"]?.choice, .allow)
        XCTAssertEqual(tab.linkVerdict(url), .open(nil))
        second.linkRules.setSiteChoice(.deny, for: "handoff.example")
        tab.onAppFound?(url)
        let other = URL(string: "https://late.example/")!
        XCTAssertEqual(tab.linkVerdict(other), .open(nil))
        first.profile.discard(sceneID: "single")
        tab.onAppFound?(other)
        await second.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.linkRules.sites["handoff.example"]?.choice, .deny)
        XCTAssertNil(reopened.linkRules.sites["late.example"])
    }

    func testOnlySuccessfulRememberedChoicesSurviveRelaunch() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let app = LinkApp(name: "Fixture", sites: ["sample.test"], schemes: ["sample"])
        let other = LinkApp(name: "Other", sites: ["second.test"], schemes: ["second"])
        var attempts: [URL] = []
        var available = false
        let browser = await fixture.browser(handLink: { url, _ in attempts.append(url); return available })
        let source = browser.newTab(select: false)
        browser.openInSplitView(source)
        let primary = browser.selectedTabID
        for (address, different) in [("https://sample.test/story", "https://second.test"),
                                     ("sample://item", "second://item")] {
            let url = try XCTUnwrap(URL(string: address))
            let second = try XCTUnwrap(URL(string: different))
            func verdict(_ url: URL) async -> LinkVerdict {
                let current = browser.linkRules.verdict(for: url, catalog: [app, other], installed: ["Fixture", "Other"])
                await browser.noteLeaving().value
                let restored = await fixture.browser().linkRules.verdict(for: url, catalog: [app, other], installed: ["Fixture", "Other"])
                XCTAssertEqual(restored, current)
                return restored
            }
            guard case .ask(let prompt) = await verdict(url) else { return XCTFail("Expected a choice") }
            source.linkPrompt = prompt
            source.linkPrompt = nil
            XCTAssertTrue(attempts.isEmpty)
            let dismissed = await verdict(url)
            XCTAssertEqual(dismissed, .ask(prompt))
            let failed = await browser.open(prompt, in: app, always: true)
            XCTAssertFalse(failed)
            let afterFailure = await verdict(url)
            XCTAssertEqual(afterFailure, .ask(prompt))
            available = true
            let once = await browser.open(prompt, in: app, always: false)
            XCTAssertTrue(once)
            let afterOnce = await verdict(url)
            XCTAssertEqual(afterOnce, .ask(prompt))
            let remembered = await browser.open(prompt, in: app, always: true)
            XCTAssertTrue(remembered)
            let always = await verdict(url)
            XCTAssertEqual(always, .open(prompt.isScheme ? nil : app))
            guard case .ask = await verdict(second) else { return XCTFail("Choices must stay separate") }
            browser.linkRules.remember(opens: false, in: app, for: prompt)
            let staying = await verdict(url)
            XCTAssertEqual(staying, .stay)
            browser.linkRules = LinkRules()
            let reset = await verdict(url)
            XCTAssertEqual(reset, .ask(prompt))
            XCTAssertEqual(attempts, [url, url, url])
            XCTAssertEqual(browser.selectedTabID, primary)
            XCTAssertEqual(browser.splitTabID, source.id)
            attempts.removeAll()
            available = false
        }
    }
}
#endif
