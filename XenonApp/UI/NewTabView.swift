import SwiftUI
import XenonCore

/// The start page: favorites, recent and recently closed pages, with the library one tap away.
struct NewTabView: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat
    /// The library list on show; `nil` is the home section.
    @State private var library: BrowserSheet?
    @State private var isAddingShortcut = false
    @State private var shortcutName = ""
    @State private var shortcutAddress = ""
    @State private var confirmsClear = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if let library {
                LibraryList(kind: library, open: open).scrollContentBackground(.hidden)
            } else {
                home
            }
        }
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: controlsEdge, spacing: 0) { Color.clear.frame(height: controlsHeight) }
        .background(XenonTheme.window)
        .confirmationDialog("Clear browsing history?", isPresented: $confirmsClear) {
            Button("Clear History", role: .destructive, action: browser.clearHistory)
        }
        .sheet(isPresented: $isAddingShortcut) { addFavorite }
    }

    private var header: some View {
        VStack(spacing: 12) {
            if tab.isPrivate {
                Label("Private Browsing", systemImage: "hand.raised.fill").font(.headline)
            }
            HStack(spacing: 14) {
                Picker("Start page", selection: $library) {
                    Image(systemName: "house").accessibilityLabel("Home").tag(BrowserSheet?.none)
                    Image(systemName: "book").accessibilityLabel("Bookmarks").tag(BrowserSheet?.some(.bookmarks))
                    Image(systemName: "clock").accessibilityLabel("History").tag(BrowserSheet?.some(.history))
                    Image(systemName: "eyeglasses").accessibilityLabel("Reading List")
                        .tag(BrowserSheet?.some(.reading))
                }
                .pickerStyle(.segmented)
                .controlSize(.large)
                .frame(maxWidth: 270)
                Menu("Start page options", systemImage: "ellipsis") {
                    Button("Add Favorite", systemImage: "plus", action: startAddingFavorite)
                    if !browser.history.isEmpty {
                        Button("Clear History", systemImage: "trash", role: .destructive) { confirmsClear = true }
                    }
                }
                .labelStyle(.iconOnly)
                // The style gives the menu the whole pill to be tapped on; a frame around it would not.
                .buttonStyle(BrowserIconButtonStyle(size: CGSize(width: 52, height: 36)))
                .foregroundStyle(.tint)
                .floatingBrowserControl()
                .help("Start page options")
            }
        }
        .padding(.vertical, 12)
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                StartHeading("Favorites")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 104))], alignment: .leading, spacing: 14) {
                    ForEach(browser.shortcuts) { favorite in
                        Button { browser.navigate(favorite.address, in: tab) } label: {
                            StartTile(title: favorite.title) {
                                FavoriteIcon(favorite: favorite, fetches: !tab.isPrivate)
                            }
                        }
                        .help(favorite.title)
                        .contextMenu {
                            Button("Remove from Favorites", systemImage: "star.slash", role: .destructive) {
                                browser.removeShortcut(favorite)
                            }
                        }
                    }
                    BrowserControl(title: "Add favorite", symbol: "plus", action: startAddingFavorite)
                        .frame(width: 60, height: 60)
                        .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                if !tab.isPrivate, !browser.history.isEmpty {
                    StartHeading("Recent")
                    ForEach(browser.history.prefix(5)) { visit in
                        let time = visit.lastVisitedAt.formatted(date: .omitted, time: .shortened)
                        LibraryRow(title: visit.title, url: visit.url,
                                   detail: [visit.url.host, time].compactMap { $0 }.joined(separator: " · "),
                                   open: open)
                    }
                }
                if !browser.recentlyClosed.isEmpty {
                    StartHeading("Recently Closed")
                    ForEach(browser.recentlyClosed.prefix(5)) { closed in
                        LibraryRow(title: closed.title, url: closed.url,
                                   detail: ["Closed Tab", closed.url.host].compactMap { $0 }.joined(separator: " · "),
                                   symbol: "arrow.uturn.backward.square") { _ in browser.reopen(closed, in: tab) }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        // The address field's keyboard can be up over this page; pulling the page down puts it away, and so
        // does a tap on the page that lands on nothing.
        .scrollDismissesKeyboard(.immediately)
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    private var addFavorite: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $shortcutName)
                TextField("URL", text: $shortcutAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
            .navigationTitle("Add favorite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BrowserControl(title: "Cancel", symbol: "xmark") { isAddingShortcut = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        browser.addShortcut(name: shortcutName, address: shortcutAddress)
                        isAddingShortcut = false
                    }
                    .disabled(shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              shortcutAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func open(_ url: URL) {
        browser.navigate(url.absoluteString, in: tab)
    }

    private func startAddingFavorite() {
        shortcutName = ""
        shortcutAddress = ""
        isAddingShortcut = true
    }
}

/// The title over a section of the start page, and of the address suggestions shown on it.
struct StartHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.title3.bold()).padding(.top, 12)
    }
}

/// A site as the start page shows one: its icon over its name.
struct StartTile<Icon: View>: View {
    let title: String
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        VStack(spacing: 6) {
            icon()
            Text(title).font(.caption).lineLimit(1)
        }
    }
}

/// A favorite's site icon, or its initial while the site offers none.
private struct FavoriteIcon: View {
    let favorite: QuickLink
    let fetches: Bool

    var body: some View {
        // The icon is the one kept from a visit, or the site's own apple-touch-icon, asked for once and never
        // from a private tab.
        let address = URL(string: favorite.address)
        let icon = fetches ? IconTile.siteIcon(host: address?.host) : nil
        IconTile(url: icon, site: address.flatMap(AddressSuggestions.site),
                 initial: favorite.title.prefix(1).uppercased(), size: 60)
    }
}
