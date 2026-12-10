import SwiftUI
import XenonCore

/// One connection for every suggestion request, so an answer does not wait on a new one. It keeps no cookies.
private let suggestionSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    return URLSession(configuration: configuration)
}()

/// What the address field offers for what has been typed: the sites it points at, then searches, open tabs, and
/// saved and visited pages. It is laid out as `NewTabView` is and takes that page's place while something is typed,
/// on the same ground, so a start page is seen to narrow to the matches. Over a website with no start page behind
/// the field, the website shows through blurred.
struct AddressSuggestionsPage: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let typed: String
    /// Whether a start page stands behind the field.
    let onStartPage: Bool
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat
    /// Puts a search in the address field to be typed on to.
    let fill: (String) -> Void
    /// Ends the typing; called before a chosen row opens.
    let done: () -> Void
    @State private var remote: [String] = []
    @AppStorage(ToolbarOptions.suggestionsKey) private var searchSuggestions = true
    @AppStorage(ToolbarOptions.pastSearchesKey) private var pastSearches = true
    @AppStorage(ToolbarOptions.openTabsKey) private var openTabs = true

    private var start: String { typed.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let engine = browser.preferences.searchEngine
        let resolved = BrowserAddressResolver(searchEngine: engine).resolveDetailed(typed)
        // An address typed in full is opened as it stands, so it is not also offered as a search.
        let address = resolved?.kind == .direct ? resolved?.url : nil
        let sites = browser.sites(for: typed, limit: 6).filter { $0.url != address }
        let tabs = matchingTabs
        let pages = matchingPages(besides: Set(sites.map(\.url) + tabs.compactMap(\.url) + [address].compactMap { $0 }))
        let searches = searches(leadingWithTyped: address == nil)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // An address typed in full stands first: it is where Return goes.
                if let address {
                    LibraryRow(title: Text(start), detail: "Open Address", symbol: "arrow.up.forward") {
                        choose { tab.load(address) }
                    }
                    .padding(.top, 12)
                }
                if !sites.isEmpty {
                    StartHeading("Sites")
                    // As many as stand side by side on a folded Duo, so that none is off the edge.
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(sites.prefix(5)) { siteTile($0).frame(maxWidth: 104) }
                    }
                }
                if !searches.isEmpty {
                    StartHeading(engine.displayName + " Search")
                    ForEach(searches, id: \.query) { search in
                        HStack(spacing: 0) {
                            LibraryRow(title: emphasised(search.query),
                                       symbol: search.past ? "clock.arrow.circlepath" : "magnifyingglass") {
                                choose { browser.navigate(search.query, in: tab) }
                            }
                            .accessibilityLabel(search.query + ", Search")
                            if search.query != start {
                                BrowserControl(title: "Fill in " + search.query, symbol: "arrow.up.left") {
                                    fill(search.query)
                                }
                                .foregroundStyle(.secondary)
                                // The control takes a tap over 44 points and stands in a row of 34.
                                .padding(.vertical, -5)
                            }
                        }
                        // A search without the control keeps the step of one with it, and both grow with the text.
                        .frame(minHeight: 34)
                    }
                }
                if !tabs.isEmpty {
                    StartHeading("Tabs")
                    ForEach(tabs) { other in
                        LibraryRow(title: Text(other.title), detail: "Switch to Tab", symbol: "square.on.square") {
                            choose { browser.select(other) }
                        }
                    }
                }
                if !pages.isEmpty {
                    StartHeading("Bookmarks and History")
                    ForEach(pages, id: \.url) { page in
                        LibraryRow(title: page.title, url: page.url, symbol: page.symbol) { url in
                            choose { tab.load(url) }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // The keyboard belongs to the address field, which closes this page when it lets go of it.
        .scrollDismissesKeyboard(.never)
        .safeAreaInset(edge: controlsEdge, spacing: 0) { Color.clear.frame(height: controlsHeight) }
        .background {
            if onStartPage { StartGround() } else { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
        }
        // One request per key, to the chosen search engine, never from a private tab; the next key cancels it.
        // The last answer stays up until the next one lands, so the list changes in place.
        // ponytail: no cache; add one if the engine starts refusing.
        .task(id: typed) {
            guard searchSuggestions, !tab.isPrivate, typed.count >= 2,
                  let url = browser.preferences.searchEngine.suggestionsURL(for: typed) else { return remote = [] }
            let answer = try? await suggestionSession.data(from: url).0
            if !Task.isCancelled { remote = answer.map(SearchEngine.suggestions(fromOpenSearch:)) ?? [] }
        }
    }

    private func choose(_ open: () -> Void) {
        done()
        open()
    }

    /// A site's own icon is asked for only when the user has been there, and never from a private tab: asking a
    /// site they have not visited would tell it that its name was typed.
    private func icon(for site: SiteSuggestion, size: CGFloat) -> some View {
        IconTile(url: site.isOwn && !tab.isPrivate ? IconTile.siteIcon(host: site.url.host) : nil,
                 site: AddressSuggestions.site(of: site.url), initial: site.name.prefix(1).uppercased(), size: size)
    }

    /// A site as Favorites shows one.
    private func siteTile(_ site: SiteSuggestion) -> some View {
        Button { choose { tab.load(site.url) } } label: {
            StartTile(title: site.name) { icon(for: site, size: 60) }.frame(maxWidth: .infinity)
        }
        .accessibilityLabel(site.name + ", " + site.host)
        .help(site.host)
    }

    /// A suggestion with what was typed in full strength and the rest of it quieter.
    private func emphasised(_ query: String) -> Text {
        guard query.count > start.count, query.lowercased().hasPrefix(start.lowercased()) else { return Text(query) }
        return Text("\(Text(query.prefix(start.count)))\(Text(query.dropFirst(start.count)).foregroundStyle(.secondary))")
    }

    /// What was typed, then searches made before, then the search engine's.
    private func searches(leadingWithTyped: Bool) -> [(query: String, past: Bool)] {
        let recalled = pastSearches && !tab.isPrivate
            ? AddressSuggestions.matches(typed, in: browser.pastSearches, limit: 2) { [$0] } : []
        var found = leadingWithTyped ? [(query: start, past: false)] : []
        for query in recalled + remote where !found.contains(where: { $0.query.caseInsensitiveCompare(query) == .orderedSame }) {
            found.append((query, recalled.contains(query)))
        }
        return Array(found.prefix(6))
    }

    private var matchingTabs: [BrowserTab] {
        guard openTabs else { return [] }
        let others = browser.tabs.filter { $0.id != tab.id && $0.isPrivate == tab.isPrivate && $0.url != nil }
        return AddressSuggestions.matches(typed, in: others, limit: 3) {
            [$0.title, $0.displayHost ?? "", $0.url?.absoluteString ?? ""]
        }
    }

    /// Saved pages, then visited ones by how often and how lately, without those already listed above.
    private func matchingPages(besides listed: Set<URL>) -> [(title: String, url: URL, symbol: String)] {
        let now = Date()
        let visited = browser.history.map { ($0, $0.weight(at: now)) }.sorted { $0.1 > $1.1 }.map(\.0)
        let pages = browser.bookmarks.map { (title: $0.title, url: $0.url, symbol: "bookmark") }
            + visited.map { (title: $0.title, url: $0.url, symbol: "clock") }
        var seen = listed
        return AddressSuggestions.matches(typed, in: pages.filter { seen.insert($0.url).inserted }, limit: 6) {
            [$0.title, $0.url.host ?? "", $0.url.absoluteString]
        }
    }
}
