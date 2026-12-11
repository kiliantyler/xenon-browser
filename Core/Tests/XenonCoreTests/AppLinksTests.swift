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
