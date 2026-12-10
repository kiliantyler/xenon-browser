import SwiftUI
import XenonCore

/// The start page: the sections chosen for it, each one shelf, with the full lists a tap on a heading away.
struct NewTabView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.showSheet) private var show
    @ObservedObject var tab: BrowserTab
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat
    @AppStorage(StartSection.key) private var sections = StartSection.standard
    @State private var isAddingShortcut = false
    @State private var shortcutName = ""
    @State private var shortcutAddress = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if tab.isPrivate {
                    Label("Private Browsing", systemImage: "hand.raised.fill")
                        .font(.headline)
                        .labelStyle(.titleAndIcon)
                        .padding(.top, 14)
                }
                ForEach(StartSection.named(sections)) { section($0) }
                BrowserControl(title: "Customize start page", symbol: "slider.horizontal.3") { show(.startPage) }
                    .foregroundStyle(.secondary)
                    .floatingBrowserControl()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // The address field's keyboard can be up over this page; pulling the page down puts it away, and so
        // does a tap on the page that lands on nothing.
        .scrollDismissesKeyboard(.immediately)
        .onTapGesture {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .safeAreaInset(edge: controlsEdge, spacing: 0) { Color.clear.frame(height: controlsHeight) }
        .background { StartGround() }
        .sheet(isPresented: $isAddingShortcut) { addFavorite }
    }

    @ViewBuilder
    private func section(_ section: StartSection) -> some View {
        switch section {
        case .favorites:
            StartHeading(section.title, all: browser.shortcuts.isEmpty ? nil : { show(.favorites) })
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
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        case .recent:
            // A private tab shows nothing of where the regular ones have been.
            if !tab.isPrivate {
                shelf(section, browser.history, all: .history) { visit in card(visit.title, visit.url) { open(visit.url) } }
            }
        case .recentlyClosed:
            shelf(section, browser.recentlyClosed) { closed in
                card(closed.title, closed.url) { browser.reopen(closed, in: tab) }
            }
        case .readingList:
            shelf(section, browser.readingList, all: .reading) { page in card(page.title, page.url) { open(page.url) } }
        case .bookmarks:
            shelf(section, browser.bookmarks, all: .bookmarks) { page in card(page.title, page.url) { open(page.url) } }
        }
    }

    /// A section of pages: its heading over the first of them as cards. With no pages there is no section.
    @ViewBuilder
    private func shelf<Page: Identifiable>(_ section: StartSection, _ pages: [Page], all: BrowserSheet? = nil,
                                           card: @escaping (Page) -> StartCard) -> some View {
        if !pages.isEmpty {
            StartHeading(section.title, all: all.map { list in { show(list) } })
            StartShelf { ForEach(pages.prefix(8)) { card($0) } }
        }
    }

    private func card(_ title: String, _ url: URL, open: @escaping () -> Void) -> StartCard {
        StartCard(title: title, url: url, fetches: !tab.isPrivate, open: open)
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

extension StartSection {
    var title: String {
        switch self {
        case .favorites: "Favorites"
        case .recent: "Recent"
        case .recentlyClosed: "Recently Closed"
        case .readingList: "Reading List"
        case .bookmarks: "Bookmarks"
        }
    }

    var symbol: String {
        switch self {
        case .favorites: "star"
        case .recent: "clock"
        case .recentlyClosed: "arrow.uturn.backward.square"
        case .readingList: "eyeglasses"
        case .bookmarks: "book"
        }
    }
}

/// The start page's ground, and that of the address suggestions shown on it: the window's colour under a glow
/// in the accent colour, unless the glow is turned off.
struct StartGround: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage(StartSection.glowKey) private var glow = true

    var body: some View {
        XenonTheme.window
            .overlay {
                if glow {
                    // A light ground takes less of the colour than a dark one to carry the same glow.
                    let strength = scheme == .dark ? 0.34 : 0.24
                    let light = EllipticalGradient(colors: [XenonTheme.accent.opacity(strength), .clear],
                                                   center: UnitPoint(x: 0.08, y: 0), endRadiusFraction: 0.8)
                    ZStack {
                        light
                        light.hueRotation(.degrees(-55)).scaleEffect(x: -1).opacity(0.7)
                    }
                    .accessibilityHidden(true)
                }
            }
            .ignoresSafeArea()
    }
}

/// The title over a section of the start page, and of the address suggestions shown on it. One with a full list
/// behind it opens that list.
struct StartHeading: View {
    let title: String
    var all: (() -> Void)?

    init(_ title: String, all: (() -> Void)? = nil) {
        self.title = title
        self.all = all
    }

    var body: some View {
        let text = Text(title).font(.footnote.weight(.semibold)).kerning(0.6).textCase(.uppercase)
        Group {
            if let all {
                Button(action: all) {
                    HStack(spacing: 5) {
                        text
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).opacity(0.6)
                    }
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityHint("Opens the full list")
                .help("All " + title)
            } else {
                text.frame(height: 30).accessibilityAddTraits(.isHeader)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.top, 8)
    }
}

/// One section's items side by side, to be pulled sideways past the screen's edge.
struct StartShelf<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: spacing) { content() }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        // Pulling a shelf sideways leaves the keyboard where it is.
        .scrollDismissesKeyboard(.never)
    }
}

/// A page on a shelf: its site's icon, its title over two lines and a quieter line. `LibraryRow` is the same page
/// as a row in a list, with a symbol; a shelf holds cards of one size that show the site's own icon.
struct StartCard: View {
    let title: String
    let url: URL
    /// The quieter line; the site's name when none is given.
    var detail: String?
    /// Whether the site may be asked for its icon while none is kept.
    let fetches: Bool
    let open: () -> Void

    var body: some View {
        let site = AddressSuggestions.site(of: url)
        Button(action: open) {
            HStack(spacing: 10) {
                IconTile(url: fetches ? IconTile.siteIcon(host: url.host) : nil, site: site,
                         initial: (site ?? title).prefix(1).uppercased(), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(2)
                    Text(detail ?? site ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: 216, height: 76)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + ", " + (detail ?? site ?? ""))
        .help(title)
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
