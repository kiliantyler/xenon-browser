import PhotosUI
import SwiftUI
import XenonCore

/// The start page: the sections chosen for it, favorites as tiles and pages as cards, with the full lists a tap
/// on a heading away. Nothing on it is pulled sideways.
struct NewTabView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.showSheet) private var show
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var tab: BrowserTab
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat
    @Environment(\.tabOverviewPresented) private var overview
    @AppStorage(StartSection.key) private var sections = StartSection.standard
    /// The favorite being changed, or a new one being made.
    @State private var edited: QuickLink?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if tab.isPrivate {
                    Label("Private Browsing", systemImage: "hand.raised.fill")
                        .font(.headline)
                        .labelStyle(.titleAndIcon)
                        .padding(.top, 14)
                }
                // After an update, what changed leads the page until it is opened or closed. A private tab opens
                // nothing in a regular one, so it makes no offer.
                if browser.owesNotes, !tab.isPrivate {
                    StartCard(title: "What’s New in Xenon \(BrowserStore.version)",
                              url: ReleaseNotes.page(BrowserStore.version), icon: Image("AppIconPreview"),
                              fetches: false, dismiss: ("Close What’s New", { browser.owesNotes = false })) {
                        browser.showReleaseNotes(in: tab)
                    }
                    .padding(.top, 14)
                } else if !tab.isPrivate, browser.defaultBrowser.showsOffer {
                    StartCard(title: "Make Xenon Your Default Browser", url: nil,
                              detail: "Links from other apps open here", icon: Image("AppIconPreview"),
                              fetches: false, dismiss: ("Close Default Browser", browser.defaultBrowser.dismissOffer),
                              open: browser.openDefaultApps)
                        .padding(.top, 14)
                }
                let activity = browser.suggestedActivity(in: tab)
                ForEach(StartSection.named(sections)) { section($0, visits: activity.visits, closed: activity.closed) }
                BrowserControl(title: "Customize start page", symbol: "slider.horizontal.3") { show(.startPage, tab) }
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
        .task(id: overview?.wrappedValue == false && !browser.owesNotes ? tab.id : nil) {
            guard let overview, !overview.wrappedValue, browser.defaultBrowser.eligible else { return }
            await browser.prepareDefaultBrowserOffer(in: tab) { !overview.wrappedValue }
        }
        .sheet(item: $edited) { FavoriteEditor(favorite: $0, tab: tab) }
    }

    @ViewBuilder
    private func section(_ section: StartSection, visits: [HistoryEntry], closed: [BrowserStore.ClosedTab]) -> some View {
        switch section {
        case .favorites:
            StartHeading(section.title, all: browser.shortcuts.isEmpty ? nil : { show(.favorites, tab) })
            // Large text gives each tile room for its name.
            let tile: CGFloat = typeSize.isAccessibilitySize ? 132 : 76
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tile, maximum: tile * 1.4))], alignment: .leading, spacing: 14) {
                ForEach(browser.shortcuts) { favorite in
                    Button { browser.navigate(favorite.address, in: tab) } label: {
                        StartTile(title: favorite.title) {
                            FavoriteIcon(favorite: favorite, fetches: !tab.isPrivate)
                        }
                    }
                    .help(favorite.title)
                    .favoriteActions(favorite, tab: tab)
                    .draggable(favorite.id.uuidString) {
                        FavoriteIcon(favorite: favorite, fetches: false)
                    }
                    .dropDestination(for: String.self) { items, _ in
                        guard let source = items.first.flatMap(UUID.init(uuidString:)),
                              let index = browser.shortcuts.firstIndex(where: { $0.id == favorite.id }) else { return false }
                        browser.moveFavorite(source, to: index)
                        return true
                    }
                }
                BrowserControl(title: "Add favorite", symbol: "plus") { edited = QuickLink(title: "", address: "") }
                    .frame(width: 60, height: 60)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        case .recent:
            cards(section, visits, all: .history) { visit in card(visit.title, visit.url) { open(visit.url) } }
        case .recentlyClosed:
            cards(section, closed, all: .recentlyClosed) { closed in
                if let url = closed.url {
                    card(closed.title, url) { browser.reopen(closed, in: tab) }
                }
            }
        case .readingList:
            cards(section, browser.readingList, all: .reading) { page in
                ReadingLink(page: page, tab: tab, open: open) { action in
                    StartCard(title: page.title, url: page.url, fetches: !tab.isPrivate, open: action)
                        .overlay(alignment: .topTrailing) {
                            if page.offlineCopy != nil {
                                Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Available offline").padding(6)
                            }
                        }
                }
            }
        case .bookmarks:
            cards(section, browser.bookmarks, all: .bookmarks) { page in card(page.title, page.url, bookmark: page) { open(page.url) } }
        }
    }

    /// A section of pages: its heading over the first of them as two rows of cards. With no pages there is no
    /// section.
    @ViewBuilder
    private func cards<Page: Identifiable, Card: View>(_ section: StartSection, _ pages: [Page],
                                                       all: BrowserSheet? = nil,
                                                       @ViewBuilder card: @escaping (Page) -> Card) -> some View {
        if !pages.isEmpty {
            // A folded Duo and a phone hold two cards side by side; anything wider holds three.
            let columns = BrowserLayout.cardColumns(width == .compact ? 2 : 3,
                                                    accessibilityText: typeSize.isAccessibilitySize)
            StartHeading(section.title, all: all.map { list in { show(list, tab) } })
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(pages.prefix(columns * 2)) { card($0) }
            }
        }
    }

    /// A page's card. A long press makes a favorite of the page, opens it beside this tab or copies its link.
    private func card(_ title: String, _ url: URL, bookmark: Bookmark? = nil, open: @escaping () -> Void) -> some View {
        StartCard(title: title, url: url, fetches: !tab.isPrivate, open: open)
            .pageActions(title, url, tab: tab, bookmark: bookmark)
    }

    private func open(_ url: URL) {
        browser.navigate(url.absoluteString, in: tab)
    }
}

/// A favorite's icon, name and address, the same for a new one and for one that is kept. A new one can be
/// filled in from what is open, visited most or bookmarked instead of being typed, and changed before it is
/// added.
struct FavoriteEditor: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State var favorite: QuickLink
    @State var bookmark: Bookmark? = nil
    let tab: BrowserTab?
    private var isPrivate: Bool { tab?.isPrivate == true }
    @State private var offers: [FavoriteOffers] = []
    @State private var photo: PhotosPickerItem?
    /// Whether a chosen photo is still on its way, as one kept in iCloud can be for a while.
    @State private var photos = FavoritePhoto()

    private var isNew: Bool { bookmark == nil && !browser.shortcuts.contains { $0.id == favorite.id } }

    var body: some View {
        NavigationStack {
            Form {
                if bookmark != nil {
                    Section { fields }
                    Picker("Folder", selection: Binding(get: { bookmark?.path ?? [] }, set: { bookmark?.path = $0 })) {
                        Text("Bookmarks").tag(Bookmark.Path())
                        ForEach(browser.folders, id: \.self) { path in
                            Text(path.map(\.label).joined(separator: " › ")).tag(path)
                        }
                    }
                } else {
                    icon
                }
                ForEach(isNew ? offers : []) { offer in
                    Section(offer.title) {
                        ForEach(offer.pages) { page in
                            let isChosen = favorite.address == page.url.absoluteString
                            LibraryRow(title: page.title, url: page.url,
                                       symbol: isChosen ? "checkmark.circle.fill" : "arrow.up.left.circle") { _ in
                                favorite.title = page.title
                                favorite.address = page.url.absoluteString
                                // Letters chosen before there was a name start from this one.
                                if case .mark("", let colour) = favorite.icon {
                                    favorite.icon = .mark(String(page.title.prefix(1)).uppercased(), colour: colour)
                                }
                            }
                            .accessibilityAddTraits(isChosen ? .isSelected : [])
                            .accessibilityHint("Fills in the name and address")
                        }
                    }
                }
                if !isNew, bookmark == nil {
                    Button("Remove from Favorites", systemImage: "star.slash", role: .destructive) {
                        browser.removeShortcut(favorite)
                        dismiss()
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            .navigationTitle(bookmark != nil ? "Edit Bookmark" : isNew ? "Add favorite" : "Edit Favorite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: keep).disabled(kept == nil || photos.loading || (bookmark != nil && destination == nil))
                }
            }
        }
        .presentationDetents(isNew && offers.isEmpty ? [.medium, .large] : [.large])
        .onAppear {
            if isNew, let tab { offers = browser.favoriteOffers(in: tab) }
        }
        .onReceive(browser.profile.folderRenamed) { renamed in
            if let path = bookmark?.path { bookmark?.path = renamed(path) }
        }
        .onDisappear { photos.reset() }
    }

    private var photoSelection: Binding<PhotosPickerItem?> {
        Binding { photo } set: { chosen in
            photo = chosen
            guard let chosen else { photos.reset(); return }
            photos.load { try? await chosen.loadTransferable(type: Data.self) } apply: { favorite.icon = $0 }
        }
    }

    /// The favorite as it would be kept: trimmed, and without a picture that was never chosen. `nil` while it
    /// lacks a name or an address.
    private var kept: QuickLink? {
        var kept = favorite
        kept.title = kept.title.trimmingCharacters(in: .whitespacesAndNewlines)
        kept.address = kept.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .mark(let mark, _) = kept.icon, mark.isEmpty { kept.icon = nil }
        if case .picture(let data) = kept.icon, data.isEmpty { kept.icon = nil }
        return kept.title.isEmpty || kept.address.isEmpty ? nil : kept
    }

    private func keep() {
        guard let kept else { return }
        if var page = bookmark, let destination {
            page.title = kept.title
            page.url = destination
            browser.keepBookmark(page)
        } else if bookmark == nil {
            browser.keepShortcut(kept)
        }
        dismiss()
    }

    private var destination: URL? {
        guard let resolved = BrowserAddressResolver().resolveDetailed(favorite.address), resolved.kind == .direct,
              ["http", "https"].contains(resolved.url.scheme?.lowercased() ?? ""),
              !browser.bookmarks.contains(where: { $0.id != bookmark?.id && $0.url == resolved.url }) else { return nil }
        return resolved.url
    }

    private var fields: some View {
        VStack(spacing: 10) {
            TextField("Name", text: $favorite.title)
            Divider()
            TextField("URL", text: $favorite.address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
        }
    }

    /// The icon as it will show beside the name and address, over the choice of what it is: the site's own, a
    /// mark on a colour or a photo.
    @ViewBuilder
    private var icon: some View {
        Section {
            HStack(spacing: 14) {
                FavoriteIcon(favorite: favorite, fetches: !isPrivate, size: 64)
                fields
            }
            Picker("Icon", selection: Binding {
                switch favorite.icon {
                case nil: 0
                case .mark: 1
                case .picture: 2
                }
            } set: { kind in
                photoSelection.wrappedValue = nil
                favorite.icon = [nil, .mark(String(favorite.title.prefix(1)).uppercased(), colour: 0),
                                 .picture(Data())][kind]
            }) {
                Text("Site Icon").tag(0)
                Text("Letters").tag(1)
                Text("Photo").tag(2)
            }
            .pickerStyle(.segmented)
            switch favorite.icon {
            case .mark(let mark, let colour):
                TextField("Emoji or letters", text: Binding { mark } set: {
                    favorite.icon = .mark(String($0.prefix(2)), colour: colour)
                })
                .autocorrectionDisabled()
                HStack(spacing: 0) {
                    ForEach(Array(FavoriteIcon.colours.enumerated()), id: \.offset) { place, choice in
                        Button { favorite.icon = .mark(mark, colour: place) } label: {
                            Circle().fill(choice.colour.gradient).frame(width: 26, height: 26)
                                .padding(3)
                                .overlay { if place == colour { Circle().strokeBorder(.primary, lineWidth: 2) } }
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(choice.name)
                        .accessibilityAddTraits(place == colour ? .isSelected : [])
                    }
                }
            case .picture:
                PhotosPicker(selection: photoSelection, matching: .images) {
                    Label("Choose Photo", systemImage: "photo").labelStyle(.titleAndIcon)
                }
            case nil:
                EmptyView()
            }
        }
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

/// The start page's ground, and that of the address suggestions and error pages shown on it: the window's colour
/// under a glow in the given tint (the accent colour by default), unless the glow is turned off.
struct StartGround: View {
    var tint: Color?
    @AppStorage(XenonTheme.Collection.groundKey) private var ground = XenonTheme.Collection.standard
    @AppStorage(XenonTheme.Collection.themeKey) private var theme = XenonTheme.Collection.standard
    @Environment(\.colorScheme) private var scheme
    @AppStorage(StartSection.glowKey) private var glow = true

    var body: some View {
        XenonTheme.window
            .overlay {
                if tint == nil, ground.available != .standard {
                    LinearGradient(colors: ground.available.sky, startPoint: .topLeading, endPoint: .bottomTrailing)
                        .opacity(scheme == .dark ? 0.45 : 0.25)
                        .accessibilityHidden(true)
                } else if glow {
                    let tint = tint ?? theme.available.accent
                    // A light ground takes less of the colour than a dark one to carry the same glow.
                    let strength = scheme == .dark ? 0.34 : 0.24
                    let light = EllipticalGradient(colors: [tint.opacity(strength), .clear],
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

/// A page on the start page: its site's icon, its title over two lines and a quieter line. `LibraryRow` is the
/// same page as a row in a list, with a symbol; the start page lays cards of one size side by side, each with
/// the site's own icon.
struct StartCard: View {
    let title: String
    let url: URL?
    /// The quieter line; the site's name when none is given.
    var detail: String?
    /// A picture to show in place of the site's icon.
    var icon: Image?
    /// Whether the site may be asked for its icon while none is kept.
    let fetches: Bool
    var dismiss: (title: String, action: () -> Void)?
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let site = url.flatMap(AddressSuggestions.site(of:))
        Button(action: open) {
            HStack(spacing: 10) {
                if let icon {
                    icon.resizable().scaledToFill().frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 36 * 0.23))
                        .accessibilityHidden(true)
                } else if let url {
                    IconTile(url: fetches ? IconTile.siteIcon(host: url.host) : nil, site: site,
                             initial: (site ?? title).prefix(1).uppercased(), size: 36)
                }
                VStack(alignment: .leading, spacing: 2) {
                    // Large text wraps a long title within the card, which grows to hold it.
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? 5 : 2)
                    Text(detail ?? site ?? "").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                Spacer(minLength: 0)
            }
            .padding(.trailing, dismiss == nil ? 0 : 40)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
            .frame(minHeight: 70)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + ", " + (detail ?? site ?? ""))
        .help(title)
        .overlay(alignment: .trailing) {
            if let dismiss {
                BrowserControl(title: dismiss.title, symbol: "xmark", action: dismiss.action)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            }
        }
    }
}

/// A site as the start page shows one: its icon over its name.
struct StartTile<Icon: View>: View {
    let title: String
    @ViewBuilder let icon: () -> Icon
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 6) {
            icon()
            Text(title).font(.caption).lineLimit(typeSize.isAccessibilitySize ? 3 : 1).multilineTextAlignment(.center)
        }
    }
}

/// A favorite's icon: the one chosen for it, or its site's own, or its initial while the site offers none.
struct FavoriteIcon: View {
    let favorite: QuickLink
    let fetches: Bool
    var size: CGFloat = 60

    /// The colours a mark can stand on. A favorite names one by its place, so new ones go at the end.
    static let colours: [(name: String, colour: Color)] = [
        ("Blue", .blue), ("Indigo", .indigo), ("Purple", .purple), ("Pink", .pink), ("Red", .red),
        ("Orange", .orange), ("Green", .green), ("Teal", .teal), ("Gray", .gray),
    ]

    var body: some View {
        Group {
            if case .mark(let mark, let colour) = favorite.icon {
                Text(mark)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Self.colours[Self.colours.indices.contains(colour) ? colour : 0].colour.gradient)
            } else if case .picture(let data) = favorite.icon, let picture = UIImage(data: data) {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: size, height: size)
            } else {
                // The icon is the one kept from a visit, or the site's own apple-touch-icon, asked for once
                // and never from a private tab.
                let address = AddressResolver.resolve(favorite.address)
                IconTile(url: fetches ? IconTile.siteIcon(host: address?.host) : nil,
                         site: address.flatMap(AddressSuggestions.site),
                         initial: favorite.title.prefix(1).uppercased(), size: size)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23))
        .accessibilityHidden(true)
    }
}

/// Only the latest photo selection can change the icon or enable saving again.
@MainActor @Observable
final class FavoritePhoto {
    private var current: UUID?
    var loading: Bool { current != nil }

    func reset() { current = nil }

    @discardableResult
    func load(_ data: @escaping @MainActor () async -> Data?,
              apply: @escaping @MainActor (QuickLink.Icon) -> Void) -> Task<Void, Never> {
        let request = UUID()
        current = request
        return Task {
            defer { if current == request { reset() } }
            guard let data = await data(), current == request, !Task.isCancelled,
                  let picture = UIImage(data: data) else { return }
            // ponytail: the picture is kept with the favorite in the app's settings, cut down to a tile's
            // size. Keep it in a file of its own if favorites come to hold many.
            let scale = 120 / min(picture.size.width, picture.size.height)
            let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
            if let small = (picture.preparingThumbnail(of: size) ?? picture).jpegData(compressionQuality: 0.8) {
                apply(.picture(small))
            }
        }
    }
}
