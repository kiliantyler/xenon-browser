import SwiftUI
import Translation
import XenonCore

/// The address pill sits at the top or the bottom, chosen separately for the folded and the open display.
enum AddressPosition {
    static let foldedKey = "xenon.address.folded"
    static let openKey = "xenon.address.open"
    static let choices = ["Top", "Bottom"]
    static let foldedDefault = choices[1]
    static let openDefault = choices[1]
}

/// Where the button pill sits, and what the address field offers while it is typed in.
enum ToolbarOptions {
    static let rightKey = "xenon.pill.onRight"
    static let bottomKey = "xenon.pill.bottom"
    static let besideKey = "xenon.address.beside"
    /// A site's fixed bars stay below the status band, where the outer display's camera is.
    static let clearCameraKey = "xenon.toolbars.clearCamera"
    static let tabsOpenKey = "xenon.tabs.opens"
    static let tabsOpen = ["Tab Overview", "Tab List"]
    static let suggestionsKey = "xenon.search.suggestions"
    static let pastSearchesKey = "xenon.address.pastSearches"
    static let openTabsKey = "xenon.address.openTabs"
    static let fillInKey = "xenon.address.fillIn"
    static let startPageKey = "xenon.address.startPage"
    static let standardKeyboardKey = "xenon.address.standardKeyboard"
}

extension ToolbarButton {
    var title: String {
        switch self {
        case .backForward: "Back and Forward"
        case .handle: "Handle"
        case .share: "Share"
        case .tabs: "Show Tabs"
        case .search: "Search"
        case .bookmarks: "Bookmarks"
        case .newTab: "New Tab"
        case .reload: "Reload"
        case .history: "History"
        case .reader: "Reader"
        case .find: "Find on Page"
        case .addBookmark: "Add Bookmark"
        case .addReadingList: "Add to Reading List"
        case .newPrivateTab: "New Private Tab"
        case .closeTab: "Close Tab"
        case .copyLink: "Copy Link"
        case .translate: "Translate"
        case .darkPage: "Dark Page"
        case .desktopSite: "Desktop Website"
        case .contentBlockers: "Content Blockers"
        case .hideToolbars: "Hide Toolbars"
        case .settings: "Settings"
        case .pageMenu: "Page Menu"
        case .favorites: "Favorites"
        case .downloads: "Downloads"
        case .siteSettings: "Website Settings"
        }
    }

    /// What the button does, where its name leaves that open.
    var detail: String? {
        switch self {
        case .backForward: "Forward shows only when there's a page ahead."
        case .handle: "Drag it to move the buttons."
        case .search: "Starts typing an address."
        case .bookmarks: "Opens your bookmarks."
        case .reload: "Stops a page that's still loading."
        case .reader: "Shows the article alone, where a page has one."
        case .addBookmark: "Saves the page, or removes its bookmark."
        case .addReadingList: "Saves the page for later, or takes it out."
        case .darkPage: "Turns this page dark or back."
        case .desktopSite: "Asks the site for its desktop or mobile layout."
        case .contentBlockers: "Turns blocking off or on for this page."
        default: nil
        }
    }

    var symbol: String {
        switch self {
        case .backForward: "chevron.left.forwardslash.chevron.right"
        case .handle: "minus"
        case .share: "square.and.arrow.up"
        case .tabs: "square.on.square"
        case .search: "magnifyingglass"
        case .bookmarks: "book"
        case .newTab: "plus"
        case .reload: "arrow.clockwise"
        case .history: "clock"
        case .reader: "doc.plaintext"
        case .find: "doc.text.magnifyingglass"
        case .addBookmark: "bookmark"
        case .addReadingList: "eyeglasses"
        case .newPrivateTab: "hand.raised"
        case .closeTab: "xmark"
        case .copyLink: "link"
        case .translate: "translate"
        case .darkPage: "moon"
        case .desktopSite: "desktopcomputer"
        case .contentBlockers: "shield.slash"
        case .hideToolbars: "arrow.down.right.and.arrow.up.left"
        case .settings: "gearshape"
        case .pageMenu: "line.3.horizontal"
        case .favorites: "star"
        case .downloads: "arrow.down.circle"
        case .siteSettings: "slider.horizontal.3"
        }
    }

    /// Buttons that act on a loaded page and wait for one.
    var needsPage: Bool {
        [.share, .reload, .reader, .find, .addBookmark, .addReadingList, .copyLink, .translate, .darkPage,
         .desktopSite, .contentBlockers, .siteSettings].contains(self)
    }
}

/// What the page menu can offer. Settings always shows; the rest can be turned off.
enum PageMenuItem: String, CaseIterable, Identifiable {
    case reader, share, favorite, bookmark, readingList, bookmarks, find, zoom, translate, kagiTranslate,
         kagiSummary, darkPage,
         contentBlockers, connection, shields, report, tabActions, desktopSite, hideToolbar, favorites, history,
         readingListOpen, downloads

    static let key = "xenon.menu.hidden"

    static func hidden(_ raw: String) -> Set<PageMenuItem> {
        Set(raw.split(separator: ",").compactMap { PageMenuItem(rawValue: String($0)) })
    }

    /// The menu's sections, top to bottom.
    static let sections: [[PageMenuItem]] = [
        [.reader],
        [.share, .favorite, .bookmark, .readingList, .bookmarks],
        [.find, .zoom, .translate, .kagiTranslate, .kagiSummary],
        [.darkPage, .contentBlockers, .connection, .shields, .report],
        [.tabActions, .desktopSite, .hideToolbar],
        [.favorites, .history, .readingListOpen, .downloads]
    ]

    var id: Self { self }

    var title: String {
        switch self {
        case .reader: "Reader"
        case .share: "Share"
        case .favorite: "Add to Favorites"
        case .bookmark: "Add Bookmark"
        case .readingList: "Add to Reading List"
        case .bookmarks: "Bookmarks"
        case .find: "Find on Page"
        case .zoom: "Page Zoom"
        case .translate: "Translate"
        case .kagiTranslate: "Translate with Kagi"
        case .kagiSummary: "Summarize with Kagi"
        case .darkPage: "Dark Page"
        case .contentBlockers: "Content Blockers"
        case .connection: "Connection"
        case .shields: "Website Settings"
        case .report: "Report a Problem with This Page"
        case .favorites: "Favorites"
        case .downloads: "Downloads"
        case .tabActions: "Tab Actions"
        case .desktopSite: "Request Desktop Website"
        case .hideToolbar: "Hide Toolbar"
        case .history: "History"
        case .readingListOpen: "Reading List"
        }
    }

    var symbol: String {
        switch self {
        case .reader: "doc.plaintext"
        case .share: "square.and.arrow.up"
        case .favorite: "star"
        case .bookmark: "bookmark"
        case .readingList, .readingListOpen: "eyeglasses"
        case .bookmarks: "book"
        case .find: "doc.text.magnifyingglass"
        case .zoom: "plus.magnifyingglass"
        case .translate: "translate"
        case .kagiTranslate: "character.bubble"
        case .kagiSummary: "text.badge.checkmark"
        case .darkPage: "moon"
        case .contentBlockers: "shield.slash"
        case .connection: "lock"
        case .shields: "slider.horizontal.3"
        case .report: "exclamationmark.bubble"
        case .favorites: "star"
        case .downloads: "arrow.down.circle"
        case .tabActions: "arrow.up.right.square"
        case .desktopSite: "desktopcomputer"
        case .hideToolbar: "arrow.down.right.and.arrow.up.left"
        case .history: "clock"
        }
    }
}

/// A pane's two floating controls: the address pill and the movable button pill.
struct BrowserChrome: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @ObservedObject var tab: BrowserTab
    @Binding var sheet: BrowserSheet?
    let size: CGSize
    let lane: CGRect?
    let addressAtTop: Bool
    /// The home-indicator inset under the pane, which a bottom address dips into.
    var safeBottom: CGFloat = 0
    let supportsSplit: Bool
    /// A pane beside another keeps its buttons on its outer edge.
    var pinnedRight: Bool?
    let showTabs: () -> Void
    let openSettings: () -> Void

    @AppStorage(ToolbarOptions.rightKey) private var storedRight = true
    @AppStorage(ToolbarOptions.bottomKey) private var atBottom = false
    @AppStorage(ToolbarOptions.besideKey) private var beside = true
    @AppStorage(ToolbarOptions.startPageKey) private var startPageWhenTapped = false
    @AppStorage("xenon.pill.fraction") private var fraction = 1.0
    @AppStorage(ToolbarButton.key) private var storedButtons = ToolbarButton.standard
    @AppStorage(PageMenuItem.key) private var hiddenMenuItems = ""
    @AppStorage(BrowserTab.translateIntoKey) private var translateInto = ""
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.3))) private var drag = CGSize.zero
    @State private var isEditing = false
    /// What has been typed into the address since it took the keyboard.
    @State private var typed = ""

    private var onRight: Bool { pinnedRight ?? storedRight }
    private var buttons: [ToolbarButton] { ToolbarButton.stored(storedButtons) }
    /// The 44pt slots the pill's buttons take; Forward has one only while there is a page ahead.
    private var buttonSlots: Int {
        buttons.reduce(0) { $0 + ($1 == .backForward ? (tab.canGoForward ? 2 : 1) : $1.weight) }
    }

    var body: some View {
        let alone = BrowserLayout.addressFrame(pane: size, lane: lane, atTop: addressAtTop, safeBottom: safeBottom)
        // Buttons along the bottom share that edge with the address.
        let bar = atBottom ? BrowserLayout.bottomBar(pane: size, slots: buttonSlots, address: alone, beside: beside,
                                                     safeBottom: safeBottom) : nil
        let rest = bar?.address ?? alone
        let address = isEditing ? BrowserLayout.addressFrame(pane: size, lane: lane, atTop: addressAtTop,
                                                             editing: true, safeBottom: safeBottom) : rest
        let pill = bar?.bar ?? BrowserLayout.pillFrame(onRight: onRight, fraction: fraction, pane: size,
                                                       address: rest, buttons: buttonSlots)
        // Frames are in pane coordinates. An address in the status band sits above the pane.
        let band = max(0, -rest.minY)
        let hidden = tab.controls != .shown && !isEditing
        ZStack {
            if isEditing, startPageWhenTapped, typed.isEmpty, tab.url != nil {
                // The start page stands in for the page until something is typed.
                NewTabView(tab: tab, controlsEdge: addressAtTop ? .top : .bottom,
                           controlsHeight: lane == nil || !addressAtTop ? BrowserLayout.addressHeight + 12 : 0)
                    .frame(width: size.width, height: size.height)
                    .offset(y: band / 2)
                    .transition(.opacity)
            } else if isEditing {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                    .onTapGesture { isEditing = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if hidden {
                // Scrolled away, the address is a small pill with the domain; a tap brings the controls back.
                Button { tab.controls = .shown } label: {
                    Text(tab.displayHost ?? "")
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 22)
                        .frame(height: 30)
                        .floatingBrowserControl()
                }
                .buttonStyle(.plain)
                .frame(maxWidth: rest.width)
                .accessibilityLabel("Show toolbars")
                .help("Show toolbars")
                .position(x: alone.midX, y: (addressAtTop ? alone.minY + 15 : alone.maxY - 5) + band)
                .transition(.opacity)
            } else {
                addressPill
                    .frame(width: address.width, height: address.height)
                    .position(x: address.midX, y: address.midY + band)
                    .transition(.scale(scale: 0.4, anchor: addressAtTop ? .top : .bottom).combined(with: .opacity))
            }
            // With no buttons, the pill goes away.
            if !hidden && !isEditing && buttonSlots > 0 {
                if atBottom {
                    buttonBar
                        .frame(width: pill.width, height: pill.height)
                        .floatingBrowserControl()
                        .position(x: pill.midX, y: pill.midY + band)
                        .transition(.offset(y: 90).combined(with: .opacity))
                } else {
                    buttonPill(resting: pill, address: rest)
                        .offset(drag)
                        .position(x: pill.midX, y: pill.midY + band)
                        .transition(.offset(x: onRight ? 90 : -90).combined(with: .opacity))
                }
            }
        }
        .frame(width: size.width, height: size.height + band)
        .offset(y: -band)
        .animation(motion, value: hidden)
        .animation(motion, value: isEditing)
        .animation(motion, value: buttonSlots)
        .animation(motion, value: atBottom)
        // A page opened from the start page under the keyboard ends the typing.
        .onChange(of: tab.isLoading) { _, loading in if loading { isEditing = false } }
        .foregroundStyle(.primary)
        .labelStyle(.iconOnly)
        .statusBarHidden(hidden)
        .modifier(PageTranslation(tab: tab, into: translateInto))
    }

    private var addressPill: some View {
        AddressField(tab: tab, isEditing: $isEditing, typed: $typed, listsBelow: addressAtTop) { pageMenu }
            .id(tab.id)
            // Pulling the address toward the middle of the screen spreads the tabs out.
            .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
                let pull = addressAtTop ? drag.translation.height : -drag.translation.height
                if pull > 40, pull > 2 * abs(drag.translation.width) { showTabs() }
            })
    }

    private func buttonPill(resting pill: CGRect, address: CGRect) -> some View {
        VStack(spacing: 0) {
            ForEach(buttons) { pillButton($0) }
        }
        .buttonStyle(BrowserIconButtonStyle(symbolSize: 20))
        .frame(width: pill.width, height: pill.height)
        .floatingBrowserControl()
        // The pill follows the finger, so the drag is measured against the screen.
        .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                let move = value.translation
                let outward = onRight ? move.width : -move.width
                // A swipe off the pill's own edge sends the toolbars away.
                if outward > 30, outward > abs(move.height) {
                    tab.controls = .away
                    return
                }
                let rest = BrowserLayout.pillRest(
                    droppedAt: CGPoint(x: pill.midX + move.width, y: pill.midY + move.height),
                    pane: size, address: address, buttons: buttonSlots)
                withAnimation(.smooth(duration: 0.3)) {
                    if pinnedRight == nil { storedRight = rest.onRight }
                    fraction = rest.fraction
                }
            })
    }

    /// The buttons in a row on the bottom edge. It has no handle; a swipe down sends the toolbars away.
    private var buttonBar: some View {
        HStack(spacing: 0) {
            ForEach(buttons.filter { $0 != .handle }) { pillButton($0) }
        }
        .buttonStyle(BrowserIconButtonStyle(symbolSize: 20))
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            if drag.translation.height > 30, drag.translation.height > abs(drag.translation.width) {
                tab.controls = .away
            }
        })
    }

    private var handle: some View {
        Capsule().fill(.tertiary)
            .frame(width: 30, height: 7)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel("Move buttons")
            .accessibilityValue(onRight ? "Right edge" : "Left edge")
            .accessibilityAdjustableAction { direction in
                fraction = min(max(fraction + (direction == .increment ? -0.1 : 0.1), 0), 1)
            }
            .accessibilityAction(named: "Move to the other edge") { if pinnedRight == nil { storedRight.toggle() } }
            .accessibilityAction(named: "Hide toolbars") { tab.controls = .away }
    }

    @ViewBuilder private func pillButton(_ button: ToolbarButton) -> some View {
        switch button {
        case .handle:
            handle
        case .backForward:
            Button("Back", systemImage: "chevron.backward", action: tab.goBack)
                .disabled(!tab.canGoBack).help("Back")
            if tab.canGoForward {
                Button("Forward", systemImage: "chevron.forward", action: tab.goForward).help("Forward")
            }
        case .share:
            ShareLink(item: tab.url ?? URL(filePath: "/")).disabled(tab.url == nil).help(button.title)
        case .tabs:
            Button("Tabs", systemImage: button.symbol, action: showTabs)
                .accessibilityValue(String(browser.siblings(of: tab).count))
                .help(button.title)
        case .pageMenu:
            pageMenu.foregroundStyle(.primary)
        default:
            Button(button == .reload && tab.isLoading ? "Stop loading" : button.title,
                   systemImage: button == .reload && tab.isLoading ? "xmark" : button.symbol) { perform(button) }
                .disabled(button.needsPage && tab.url == nil)
                .help(button.title)
        }
    }

    private func perform(_ button: ToolbarButton) {
        switch button {
        case .search: tab.wantsAddressFocus = true
        case .bookmarks: sheet = .bookmarks
        case .history: sheet = .history
        case .newTab: browser.newTab(isPrivate: tab.isPrivate)
        case .newPrivateTab: browser.newTab(isPrivate: true)
        case .closeTab: browser.close(tab)
        case .reload: tab.reloadOrStop()
        case .reader: tab.toggleReader()
        case .find: tab.findOnPage()
        case .addBookmark: browser.toggleBookmark(for: tab)
        case .addReadingList: browser.toggleReadingList(for: tab)
        case .copyLink: UIPasteboard.general.url = tab.url
        case .translate: tab.requestTranslation()
        case .darkPage: tab.toggleDarkPage()
        case .desktopSite: tab.toggleDesktopSite()
        case .contentBlockers: browser.toggleShields(for: tab)
        case .hideToolbars: tab.controls = .away
        case .settings: openSettings()
        case .favorites: sheet = .favorites
        case .downloads: sheet = .downloads
        case .siteSettings: sheet = .shields
        case .backForward, .handle, .share, .tabs, .pageMenu: break
        }
    }

    private var pageMenu: some View {
        let hidden = PageMenuItem.hidden(hiddenMenuItems)
        return Menu("Xenon menu", systemImage: tab.isPrivate ? "hand.raised" : "line.3.horizontal") {
            ForEach(PageMenuItem.sections, id: \.self) { section in
                Section {
                    ForEach(section.filter { !hidden.contains($0) }) { menuItem($0) }
                }
            }
            Button("Settings", systemImage: "gearshape", action: openSettings).keyboardShortcut(",")
        }
        // The page's own actions stay at the top, wherever the address pill sits.
        .menuOrder(.fixed)
        .foregroundStyle(.tint)
        .help("Xenon menu")
    }

    /// One page menu entry. Entries about the page show only while one is loaded.
    @ViewBuilder private func menuItem(_ item: PageMenuItem) -> some View {
        switch (item, tab.url) {
        case (.bookmarks, _):
            Button(item.title, systemImage: item.symbol) { sheet = .bookmarks }
        case (.history, _):
            Button(item.title, systemImage: item.symbol) { sheet = .history }
        case (.readingListOpen, _):
            Button(item.title, systemImage: item.symbol) { sheet = .reading }
        case (.favorites, _):
            Button(item.title, systemImage: item.symbol) { sheet = .favorites }
        case (.downloads, _):
            Button(item.title, systemImage: item.symbol) { sheet = .downloads }
        case (.shields, .some):
            Button(item.title, systemImage: item.symbol) { sheet = .shields }
        case (.report, let url?):
            // The report is an issue on Xenon's own tracker, opened for the user to finish and send.
            Button(item.title, systemImage: item.symbol) {
                var issue = URLComponents(string: "https://github.com/kiliantyler/xenon-browser/issues/new")!
                issue.queryItems = [URLQueryItem(name: "title", value: "Problem with " + (url.host ?? "a page"))]
                browser.newTab(url: issue.url)
            }
        case (.hideToolbar, _):
            Button(item.title, systemImage: item.symbol) { tab.controls = .away }
        case (.tabActions, _):
            Menu(item.title, systemImage: item.symbol) {
                Button("New Tab", systemImage: "plus") { browser.newTab() }.keyboardShortcut("t")
                Button("New Private Tab", systemImage: "hand.raised") { browser.newTab(isPrivate: true) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Close Tab", systemImage: "xmark") { browser.close(tab) }.keyboardShortcut("w")
                if supportsSplit {
                    Button(browser.splitTab == nil ? "Open Split View" : "Close Split View",
                           systemImage: "rectangle.split.2x1", action: browser.toggleSplitView)
                }
                if tab.url != nil {
                    Button("Copy Link", systemImage: "link") { UIPasteboard.general.url = tab.url }
                }
                if tab.canGoForward {
                    Button("Forward", systemImage: "chevron.forward", action: tab.goForward)
                }
            }
        case (.reader, .some):
            Button(tab.isReader ? "Hide Reader" : "Show Reader", systemImage: item.symbol, action: tab.toggleReader)
        case (.share, let url?):
            ShareLink(item: url)
        case (.favorite, let url?):
            toggle(browser.isFavorite(url), add: item.title, remove: "Remove from Favorites", symbol: item.symbol) {
                browser.toggleFavorite(for: tab)
            }
        case (.bookmark, let url?):
            toggle(browser.isBookmarked(url), add: item.title, remove: "Remove Bookmark", symbol: item.symbol) {
                browser.toggleBookmark(for: tab)
            }
        case (.readingList, let url?):
            toggle(browser.isInReadingList(url), add: item.title, remove: "Remove from Reading List",
                   symbol: item.symbol) { browser.toggleReadingList(for: tab) }
        case (.find, .some):
            Button(item.title, systemImage: item.symbol, action: tab.findOnPage)
        case (.zoom, .some):
            Picker(selection: Binding { tab.zoom ?? tab.defaultZoom } set: { tab.zoom = $0 }) {
                ForEach(BrowserTab.zoomSteps, id: \.self) { Text($0.formatted(.percent)).tag($0) }
            } label: {
                Label(item.title, systemImage: item.symbol)
            }
            .pickerStyle(.menu)
        case (.translate, .some):
            if #available(iOS 18.0, *) {
                let language = BrowserTab.translationTarget(translateInto)
                let code = language.languageCode?.identifier ?? "en"
                Button("Translate to " + (Locale.current.localizedString(forLanguageCode: code) ?? code),
                       systemImage: item.symbol, action: tab.requestTranslation)
            }
        // Kagi's page tools open beside the page, in the same kind of tab, while Kagi is the search engine.
        case (.kagiTranslate, let url?), (.kagiSummary, let url?):
            if browser.preferences.searchEngine == .kagi,
               let tool = item == .kagiSummary ? Kagi.summary(of: url) : Kagi.translation(of: url) {
                Button(item.title, systemImage: item.symbol) { browser.newTab(isPrivate: tab.isPrivate, url: tool) }
            }
        case (.darkPage, .some):
            Button(tab.isDarkPage ? "Turn Off Dark Page" : "Turn On Dark Page", systemImage: item.symbol,
                   action: tab.toggleDarkPage)
        case (.contentBlockers, let url?):
            let blocking = browser.shieldsAreEnabled(for: url)
            Button(blocking ? "Turn Off Content Blockers" : "Turn On Content Blockers",
                   systemImage: blocking ? "shield.slash" : "shield") { browser.toggleShields(for: tab) }
        case (.connection, let url?):
            let encrypted = url.scheme == "https"
            Button {} label: {
                Text(item.title)
                Text(encrypted ? "Encrypted" : "Not Encrypted")
                Image(systemName: encrypted ? "lock" : "lock.open")
            }
            .disabled(true)
        case (.desktopSite, .some):
            Button(tab.isDesktopSite ? "Request Mobile Website" : item.title, systemImage: item.symbol,
                   action: tab.toggleDesktopSite)
        default:
            EmptyView()
        }
    }

    /// A menu item that adds the page to a list, or removes it once it is there.
    private func toggle(_ isOn: Bool, add: String, remove: String, symbol: String,
                        action: @escaping () -> Void) -> some View {
        Button(isOn ? remove : add, systemImage: isOn ? symbol + ".slash" : symbol, action: action)
    }
}

/// One connection for every suggestion request, so an answer does not wait on a new one. It keeps no cookies.
private let suggestionSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    return URLSession(configuration: configuration)
}()

struct AddressField<Leading: View>: View {
    @Environment(\.layoutDirection) private var direction
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    @Binding var isEditing: Bool
    /// What the user typed, without an ending Xenon filled in.
    @Binding var typed: String
    /// The suggestions hang below an address at the top and stand above one at the bottom.
    let listsBelow: Bool
    @ViewBuilder let leading: () -> Leading
    @FocusState private var isFocused: Bool
    @State private var text = ""
    /// The text as Xenon last set it, so its own changes are not read as typing.
    @State private var filled: String?
    @State private var remote: [String] = []
    @AppStorage(ToolbarOptions.suggestionsKey) private var searchSuggestions = true
    @AppStorage(ToolbarOptions.pastSearchesKey) private var pastSearches = true
    @AppStorage(ToolbarOptions.openTabsKey) private var openTabs = true
    @AppStorage(ToolbarOptions.fillInKey) private var fillIn = true
    @AppStorage(ToolbarOptions.standardKeyboardKey) private var standardKeyboard = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                if !isFocused {
                    leading()
                        .labelStyle(.iconOnly)
                        .buttonStyle(BrowserIconButtonStyle())
                        .frame(width: 44)
                }
                editor.padding(.leading, isFocused ? 16 : 0)
                // The trailing slot keeps its width, so the domain stays centred in the pill.
                Group {
                    if isFocused && !text.isEmpty {
                        BrowserControl(title: "Clear address", symbol: "xmark.circle.fill") { text = "" }
                    } else if !isFocused && tab.url != nil {
                        BrowserControl(title: tab.isLoading ? "Stop loading" : "Reload",
                                       symbol: tab.isLoading ? "xmark" : "arrow.clockwise", action: tab.reloadOrStop)
                    }
                }
                .frame(width: 44)
            }
            .padding(.horizontal, 2)
            .frame(maxHeight: .infinity)
            .floatingBrowserControl()
            if isFocused {
                BrowserControl(title: "Cancel", symbol: "xmark") { isFocused = false }
                    .floatingBrowserControl()
            }
        }
        // A sideways swipe moves between tabs, and past the last one opens a new tab.
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            let offset = drag.translation
            let tabs = browser.siblings(of: tab)
            guard !isFocused, browser.selectedTabID == tab.id,
                  abs(offset.width) >= 50, abs(offset.width) > 2 * abs(offset.height),
                  let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
            let movesBack = (offset.width > 0) == (direction == .leftToRight)
            let adjacent = index + (movesBack ? -1 : 1)
            if tabs.indices.contains(adjacent) {
                browser.select(tabs[adjacent])
            } else if adjacent == tabs.count {
                browser.newTab(isPrivate: tab.isPrivate)
            }
        })
        // A line on the field's free edge carries the list, which grows away from the keyboard.
        .overlay(alignment: listsBelow ? .bottom : .top) {
            Color.clear.frame(height: 0).overlay(alignment: listsBelow ? .top : .bottom) {
              if isFocused, !suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(suggestions) { suggestion in
                        LibraryRow(title: suggestion.title, url: suggestion.url, detail: suggestion.detail,
                                   symbol: suggestion.symbol) { _ in choose(suggestion) }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 6)
                .labelStyle(.titleAndIcon)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                .fixedSize(horizontal: false, vertical: true)
                .padding(listsBelow ? .top : .bottom, 8)
              }
            }
        }
        .onChange(of: displayedAddress, initial: true) { _, value in
            if !isFocused { text = value }
        }
        .onChange(of: text) { _, new in
            guard isFocused, new != filled else { return }
            let typedForward = new.count > typed.count && new.hasPrefix(typed)
            typed = new
            filled = nil
            // Typing the start of a known address fills in the rest, selected so the next key replaces it.
            if typedForward, fillIn, #available(iOS 18.0, *),
               let whole = AddressSuggestions.completion(for: new, hosts: knownHosts) {
                filled = whole
                text = whole
            }
        }
        // One request per key, to the chosen search engine, never from a private tab; the next key cancels it.
        // The last answer stays up until the next one lands, so the list changes in place.
        // ponytail: no cache; add one if the engine starts refusing.
        .task(id: typed) {
            guard isFocused, searchSuggestions, !tab.isPrivate, typed.count >= 2,
                  let url = browser.preferences.searchEngine.suggestionsURL(for: typed) else { return remote = [] }
            let answer = try? await suggestionSession.data(from: url).0
            if !Task.isCancelled { remote = answer.map(SearchEngine.suggestions(fromOpenSearch:)) ?? [] }
        }
        // A tab the user just opened starts with the keyboard up.
        .onChange(of: tab.wantsAddressFocus, initial: true) { _, wanted in
            guard wanted else { return }
            tab.wantsAddressFocus = false
            Task { @MainActor in isFocused = true }
        }
        .onChange(of: isEditing) { _, editing in
            if !editing { isFocused = false }
        }
        .onChange(of: isFocused) { _, focused in
            isEditing = focused
            if focused { tab.controls = .shown }
            typed = ""
            text = focused ? (tab.url?.absoluteString ?? "") : displayedAddress
            filled = text
            if focused && !text.isEmpty {
                let initialURL = text
                Task { @MainActor in
                    await Task.yield()
                    guard isFocused, text == initialURL else { return }
                    UIApplication.shared.sendAction(#selector(UITextField.selectAll(_:)), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    /// Hosts the user has been to or saved, most recent first.
    private var knownHosts: [String] {
        browser.history.prefix(300).compactMap(\.url.host) + browser.bookmarks.compactMap(\.url.host)
            + browser.shortcuts.compactMap { URL(string: $0.address)?.host }
    }

    private struct Suggestion: Identifiable {
        let id: String
        let title: String
        let url: URL
        let detail: String
        let symbol: String
        var tab: BrowserTab?
    }

    /// Open tabs, then visited and saved pages, then searches: past ones and the search engine's.
    private var suggestions: [Suggestion] {
        guard !typed.isEmpty else { return [] }
        var found: [Suggestion] = []
        if openTabs {
            let others = browser.tabs.filter { $0.id != tab.id && $0.isPrivate == tab.isPrivate && $0.url != nil }
            found += AddressSuggestions.matches(typed, in: others, limit: 2) {
                [$0.title, $0.displayHost ?? "", $0.url?.absoluteString ?? ""]
            }.map {
                Suggestion(id: "tab " + $0.id.uuidString, title: $0.title, url: $0.url!, detail: "Switch to Tab",
                           symbol: "square.on.square", tab: $0)
            }
        }
        let pages = browser.bookmarks.map { ($0.title, $0.url, "bookmark") }
            + browser.history.prefix(300).map { ($0.title, $0.url, "clock") }
        var seen = Set(found.map(\.url))
        found += AddressSuggestions.matches(typed, in: pages.filter { seen.insert($0.1).inserted }, limit: 2) {
            [$0.0, $0.1.host ?? "", $0.1.absoluteString]
        }.map {
            Suggestion(id: "page " + $0.1.absoluteString, title: $0.0, url: $0.1,
                       detail: $0.1.host ?? $0.1.absoluteString, symbol: $0.2)
        }
        let recalled = pastSearches && !tab.isPrivate
            ? AddressSuggestions.matches(typed, in: browser.pastSearches, limit: 2) { [$0] } : []
        var queries = recalled
        for query in remote.prefix(4) where !queries.contains(query) { queries.append(query) }
        found += queries.compactMap { query in
            browser.preferences.searchEngine.searchURL(for: query).map {
                Suggestion(id: "search " + query, title: query, url: $0, detail: "Search",
                           symbol: recalled.contains(query) ? "clock.arrow.circlepath" : "magnifyingglass")
            }
        }
        // Five rows stay clear of the status cluster above a raised keyboard.
        return Array(found.prefix(5))
    }

    private func choose(_ suggestion: Suggestion) {
        isFocused = false
        if let other = suggestion.tab {
            browser.select(other)
        } else if suggestion.detail == "Search" {
            browser.navigate(suggestion.title, in: tab)
        } else {
            tab.load(suggestion.url)
        }
    }

    @ViewBuilder private var field: some View {
        if #available(iOS 18.0, *) {
            FillingField(text: $text, filledFrom: filled == text ? typed.count : nil)
        } else {
            TextField("Search or enter website", text: $text)
        }
    }

    private var editor: some View {
        field
            .accessibilityLabel("Address")
            .font(isFocused ? .subheadline : .subheadline.weight(.medium))
            .multilineTextAlignment(isFocused ? .leading : .center)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(standardKeyboard ? .default : .webSearch)
            .submitLabel(.go)
            .focused($isFocused)
            .onSubmit {
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                browser.navigate(text, in: tab)
                isFocused = false
            }
    }

    private var displayedAddress: String {
        tab.displayHost ?? tab.url?.absoluteString ?? ""
    }
}

/// The address text field with a filled-in ending kept selected, so typing on replaces it.
@available(iOS 18.0, *)
private struct FillingField: View {
    @Binding var text: String
    /// How many leading characters the user typed, while the rest is a filled-in ending.
    let filledFrom: Int?
    @State private var selection: TextSelection?

    var body: some View {
        TextField("Search or enter website", text: $text, selection: $selection)
            .onChange(of: filledFrom) { _, from in
                guard let from, from > 0, from < text.count else { return }
                selection = TextSelection(range: text.index(text.startIndex, offsetBy: from)..<text.endIndex)
            }
    }
}

/// Answers the page menu's Translate with a system translation session, where the system has one.
private struct PageTranslation: ViewModifier {
    @ObservedObject var tab: BrowserTab
    /// The stored target language; empty follows the device.
    let into: String

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.modifier(Session(tab: tab, into: into)) } else { content }
    }

    @available(iOS 18.0, *)
    private struct Session: ViewModifier {
        @ObservedObject var tab: BrowserTab
        let into: String
        @State private var configuration: TranslationSession.Configuration?

        func body(content: Content) -> some View {
            content
                .onChange(of: tab.translationRequests) {
                    let target = BrowserTab.translationTarget(into)
                    if configuration?.target == target {
                        configuration?.invalidate()
                    } else {
                        configuration = TranslationSession.Configuration(target: target)
                    }
                }
                .translationTask(configuration) { session in await tab.translate(with: session) }
        }
    }
}
