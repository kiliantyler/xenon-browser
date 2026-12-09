import Foundation
import Testing
@testable import XenonCore

@Suite("Address resolution")
struct AddressResolutionTests {
    @Test func emptyInputHasNoDestination() {
        #expect(BrowserAddressResolver().resolve("  \n ") == nil)
    }

    @Test func explicitHTTPSURLIsPreserved() {
        let result = BrowserAddressResolver().resolveDetailed("https://example.com/path?q=one")
        #expect(result?.url.absoluteString == "https://example.com/path?q=one")
        #expect(result?.kind == .direct)
    }

    @Test func schemelessDomainGetsHTTPS() {
        #expect(
            BrowserAddressResolver().resolve("example.com/articles/1")?.absoluteString
                == "https://example.com/articles/1"
        )
    }

    @Test func localhostAndIPAddressesAreNavigable() {
        #expect(
            BrowserAddressResolver().resolve("localhost:8080/health")?.absoluteString
                == "https://localhost:8080/health"
        )
        #expect(
            BrowserAddressResolver().resolve("192.168.1.8:3000")?.absoluteString
                == "https://192.168.1.8:3000"
        )
    }

    @Test func invalidNumericAddressBecomesSearch() {
        let result = BrowserAddressResolver().resolveDetailed("999.999.999.999")
        #expect(result?.kind == .search(query: "999.999.999.999", engine: .standard))
    }

    @Test func wordsAndEmailsBecomeSearches() throws {
        let resolver = BrowserAddressResolver(searchEngine: .duckDuckGo)
        let words = try #require(resolver.resolveDetailed("xenon browser ios"))
        let email = resolver.resolveDetailed("hello@example.com")

        #expect(words.kind == .search(query: "xenon browser ios", engine: .duckDuckGo))
        #expect(
            URLComponents(url: words.url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
                == "xenon browser ios"
        )
        #expect(email?.kind == .search(query: "hello@example.com", engine: .duckDuckGo))
    }

    @Test func unsupportedSchemesBecomeSearches() {
        let result = BrowserAddressResolver().resolveDetailed("javascript:alert(1)")
        #expect(result?.kind == .search(query: "javascript:alert(1)", engine: .standard))
    }

    @Test func aboutBlankIsAllowed() {
        #expect(BrowserAddressResolver().resolve("about:blank")?.absoluteString == "about:blank")
    }

    @Test func knownBangIsResolvedLocallyAndCaseInsensitively() throws {
        let result = try #require(BrowserAddressResolver().resolveDetailed("!YT swift concurrency"))
        #expect(result.kind == .bang(key: "yt", query: "swift concurrency"))
        #expect(result.url.host == "www.youtube.com")
        #expect(
            URLComponents(url: result.url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
                == "swift concurrency"
        )
    }

    @Test func bareBangOpensItsHomepage() {
        #expect(
            BrowserAddressResolver().resolve("!w")?.absoluteString
                == "https://en.wikipedia.org/"
        )
    }

    @Test func unknownBangFallsBackToSearchUnchanged() {
        let result = BrowserAddressResolver(searchEngine: .brave).resolveDetailed("!unknown query")
        #expect(result?.kind == .search(query: "!unknown query", engine: .brave))
    }

    @Test func bangQueryCannotInjectAnotherParameter() throws {
        let result = try #require(BrowserAddressResolver().resolve("!g cats&safe=off"))
        let components = URLComponents(url: result, resolvingAgainstBaseURL: false)
        #expect(components?.queryItems?.count == 1)
        #expect(components?.queryItems?.first?.value == "cats&safe=off")
    }

    @Test func allSearchProvidersRoundTripQueryAsOneItem() throws {
        for engine in SearchEngine.allCases {
            let url = try #require(engine.searchURL(for: "a&b = c"))
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            #expect(items == [URLQueryItem(name: "q", value: "a&b = c")])
            // What is typed reaches the suggestion service the same way, as one item's whole value.
            let suggest = try #require(engine.suggestionsURL(for: "a&b = c"))
            let typed = URLComponents(url: suggest, resolvingAgainstBaseURL: false)?.queryItems?.first
            #expect(typed?.value == "a&b = c")
        }
    }

    @Test func suggestionsAreReadFromTheOpenSearchAnswer() {
        let answer = Data(#"["fo", ["fox", "food near me"], [], {"extra": 1}]"#.utf8)
        #expect(SearchEngine.suggestions(fromOpenSearch: answer) == ["fox", "food near me"])
        #expect(SearchEngine.suggestions(fromOpenSearch: Data("<html>".utf8)).isEmpty)
    }

    @Test func typedWordsFindItemsAndPrefixesLead() {
        let pages = [("Swift forums", "forums.swift.org"), ("Apple", "apple.com/swift"), ("News", "example.com")]
        let found = AddressSuggestions.matches("swift", in: pages, limit: 5) { [$0.0, $0.1] }
        #expect(found.map(\.0) == ["Swift forums", "Apple"])
        // Every word has to appear, in any of the texts.
        #expect(AddressSuggestions.matches("apple swift", in: pages, limit: 5) { [$0.0, $0.1] }.map(\.0) == ["Apple"])
        #expect(AddressSuggestions.matches("swift", in: pages, limit: 1) { [$0.0, $0.1] }.count == 1)
        #expect(AddressSuggestions.matches("  ", in: pages, limit: 5) { [$0.0, $0.1] }.isEmpty)
    }

    @Test func aStartedAddressIsCompletedFromKnownHosts() {
        let hosts = ["www.example.com", "exchange.test"]
        #expect(AddressSuggestions.completion(for: "Exa", hosts: hosts) == "Example.com")
        #expect(AddressSuggestions.completion(for: "exc", hosts: hosts) == "exchange.test")
        // One letter, a search phrase, a path and a finished host are left as typed.
        for typed in ["e", "exa mple", "example.com/", "exchange.test", "zz"] {
            #expect(AddressSuggestions.completion(for: typed, hosts: hosts) == nil)
        }
    }

    @Test func kagiReceivesBangsItself() throws {
        // "!w" is in Xenon's own table; with Kagi it goes to Kagi, where the user's own bangs live.
        let result = try #require(BrowserAddressResolver(searchEngine: .kagi).resolveDetailed("!w swift"))
        #expect(result.kind == .search(query: "!w swift", engine: .kagi))
        #expect(result.url.host == "kagi.com")
    }

    @Test func aSessionLinkSignsInKagiAndStaysOutOfWhatIsShown() throws {
        // The token comes out of the link as Kagi hands it over, with or without a query placeholder.
        #expect(Kagi.token(from: " https://kagi.com/search?token=Ab-1_2.x&q=%s\n") == "Ab-1_2.x")
        #expect(Kagi.token(from: "Ab-1_2.x") == "Ab-1_2.x")
        for other in ["", "https://kagi.com/search?q=cats", "https://example.com/?token=abc", "two words"] {
            #expect(Kagi.token(from: other) == nil)
        }

        let search = try #require(SearchEngine.kagi.searchURL(for: "a&b"))
        let signed = Kagi.signedIn(search, token: "Ab-1")
        let items = URLComponents(url: signed, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items == [URLQueryItem(name: "token", value: "Ab-1"), URLQueryItem(name: "q", value: "a&b")])
        #expect(Kagi.signedIn(signed, token: "other") == signed)
        #expect(Kagi.signedIn(search, token: nil) == search)
        // The token goes to Kagi's search and summarizer only.
        let elsewhere = try #require(URL(string: "https://example.com/search?q=a"))
        let translate = try #require(URL(string: "https://translate.kagi.com/example.com"))
        #expect(Kagi.signedIn(elsewhere, token: "Ab-1") == elsewhere)
        #expect(Kagi.signedIn(translate, token: "Ab-1") == translate)

        #expect(Kagi.withoutToken(signed) == search)
        let foreign = try #require(URL(string: "https://example.com/?token=abc"))
        #expect(Kagi.withoutToken(foreign) == foreign)
    }

    @Test func kagiToolsCarryThePageAddressWhole() throws {
        let page = try #require(URL(string: "https://example.com/a b?x=1&y=2#top".replacingOccurrences(of: " ", with: "%20")))
        let summary = try #require(Kagi.summary(of: page))
        let items = URLComponents(url: summary, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items == [URLQueryItem(name: "url", value: page.absoluteString)])
        let translation = try #require(Kagi.translation(of: page))
        #expect(translation.host == "translate.kagi.com")
        #expect(translation.path.dropFirst() == Substring(page.absoluteString))
        #expect(Kagi.summary(of: try #require(URL(string: "about:blank"))) == nil)
    }

    @Test func preferencesSelectSearchEngine() {
        // A new install searches with DuckDuckGo; Kagi is suggested, never chosen for the user.
        #expect(BrowserPreferences().searchEngine == .duckDuckGo)
        #expect(SearchEngine.recommended == .kagi)

        let preferences = BrowserPreferences(searchEngine: .ecosia)
        #expect(
            AddressResolver.resolve("tree planting", preferences: preferences)?.host
                == "www.ecosia.org"
        )
    }
}
