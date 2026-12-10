import SwiftUI
import XenonCore

/// One connection for every suggestion request, so an answer does not wait on a new one. It keeps no cookies.
private let suggestionSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    return URLSession(configuration: configuration)
}()

/// What the address field offers for what has been typed, on a page behind the field: the best site, more sites,
/// then searches, open tabs, and saved and visited pages. It stands where `NewTabView` stands before anything is
/// typed, over the page, which shows through blurred.
struct AddressSuggestionsPage: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let typed: String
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
            VStack(alignment: .leading, spacing: 14) {
                // What stands first is the likeliest place to go: the address as typed, or the best site.
                if let address {
                    group {
                        SuggestionRow(title: Text(start), detail: "Open Address", label: start + ", Open Address",
                                      large: true, icon: { SymbolChip(symbol: "arrow.up.forward", size: 40) }) {
                            choose { tab.load(address) }
                        }
                    }
                }
                if let best = sites.first, address == nil {
                    group { siteRow(best) }
                }
                let others = address == nil ? Array(sites.dropFirst()) : sites
                if !others.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) { ForEach(others) { siteChip($0) } }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                if !searches.isEmpty {
                    group(engine.displayName + " Search") {
                        ForEach(searches, id: \.query) { search in
                            HStack(spacing: 0) {
                                SuggestionRow(title: emphasised(search.query), label: search.query + ", Search", icon: {
                                    SymbolChip(symbol: search.past ? "clock.arrow.circlepath" : "magnifyingglass")
                                }) {
                                    choose { browser.navigate(search.query, in: tab) }
                                }
                                if search.query != start {
                                    BrowserControl(title: "Fill in " + search.query, symbol: "arrow.up.left") {
                                        fill(search.query)
                                    }
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !tabs.isEmpty {
                    group("Tabs") {
                        ForEach(tabs) { other in
                            SuggestionRow(title: Text(other.title), detail: "Switch to Tab",
                                          label: other.title + ", Switch to Tab",
                                          icon: { SymbolChip(symbol: "square.on.square") }) {
                                choose { browser.select(other) }
                            }
                        }
                    }
                }
                if !pages.isEmpty {
                    group("Bookmarks and History") {
                        ForEach(pages, id: \.url) { page in
                            let host = page.url.host ?? page.url.absoluteString
                            SuggestionRow(title: Text(page.title), detail: host, label: page.title + ", " + host,
                                          icon: { SymbolChip(symbol: page.symbol) }) {
                                choose { tab.load(page.url) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        // The keyboard belongs to the address field, which closes this page when it lets go of it.
        .scrollDismissesKeyboard(.never)
        .safeAreaInset(edge: controlsEdge, spacing: 0) { Color.clear.frame(height: controlsHeight) }
        .background(.regularMaterial)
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

    /// A titled block of rows on one rounded ground.
    private func group(_ title: String? = nil, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 14)
            }
            VStack(spacing: 0) { rows() }
                .padding(.horizontal, 14)
                .padding(.vertical, 3)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    /// A site's own icon is asked for only when the user has been there, and never from a private tab: asking a
    /// site they have not visited would tell it that its name was typed.
    private func icon(for site: SiteSuggestion, size: CGFloat) -> some View {
        IconTile(url: site.isOwn && !tab.isPrivate ? IconTile.siteIcon(host: site.url.host) : nil,
                 site: AddressSuggestions.site(of: site.url), initial: site.name.prefix(1).uppercased(), size: size)
    }

    private func siteRow(_ site: SiteSuggestion) -> some View {
        SuggestionRow(title: Text(site.name), detail: site.host, label: site.name + ", " + site.host, large: true,
                      icon: { icon(for: site, size: 40) }) {
            choose { tab.load(site.url) }
        }
    }

    private func siteChip(_ site: SiteSuggestion) -> some View {
        Button { choose { tab.load(site.url) } } label: {
            HStack(spacing: 8) {
                icon(for: site, size: 24)
                Text(site.name).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .frame(height: 40)
            .background(.fill.tertiary, in: Capsule())
        }
        .buttonStyle(.plain)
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

/// A symbol on a round ground, the size of a site's icon beside it.
private struct SymbolChip: View {
    let symbol: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(.fill.secondary, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One suggestion: an icon, a line of text and a quieter line under it. `LibraryRow` shows a plain title with a
/// symbol in a list; this row carries a site's icon, a title with part of it quieter, and a control beside it.
private struct SuggestionRow<Icon: View>: View {
    let title: Text
    var detail: String?
    let label: String
    var large = false
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    title.font(large ? .headline : .body).lineLimit(1)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, large ? 10 : 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
