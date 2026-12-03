import SwiftUI

extension EnvironmentValues {
    var hasVerticalBrowserBar: Bool {
        if #available(iOS 27.1, *) { return toolbarVerticalEdge != nil }
        return false
    }
}

struct BrowserChrome: View {
    @Environment(\.hasVerticalBrowserBar) private var railAvailable
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @ObservedObject var tab: BrowserTab
    @Binding var isShowingSettings: Bool
    @Binding var sheet: BrowserSheet?
    let compact: Bool
    let supportsSplit: Bool
    let controlsEdge: VerticalEdge
    @Binding var relocated: Bool

    private var showsBack: Bool { isShowingSettings || tab.canGoBack }
    private var showsForward: Bool { !compact && !isShowingSettings && tab.canGoForward }

    private var usesRail: Bool { railAvailable && !relocated }
    private var reading: Bool { tab.isReading && tab.url != nil && !isShowingSettings }
    private var showsStrip: Bool { !compact && !reading && !isShowingSettings && browser.tabs.count > 1 }

    var body: some View {
        VStack(spacing: 2) {
            if showsStrip && controlsEdge == .bottom { strip }
            HStack(spacing: 4) {
                if !usesRail && !reading {
                    historyButtons
                    if !compact { bookmarksButton }
                }
                AddressField(tab: tab, displayOverride: isShowingSettings ? "xenon://settings" : nil) {
                    isShowingSettings = false
                }
                .id(tab.id)
                .frame(maxWidth: reading ? nil : 640)
                if !reading {
                    pageMenu
                    if !usesRail {
                        if !compact { newTabButton }
                        tabsButton
                        moveButton
                    }
                }
            }
            if showsStrip && controlsEdge == .top { strip }
        }
        .buttonStyle(BrowserIconButtonStyle(floating: true))
        .animation(motion, value: reading)
        .animation(motion, value: showsBack)
        .animation(motion, value: showsForward)
        .padding(.horizontal, compact ? 4 : 12)
        .padding(.vertical, reading ? 2 : 5)
        .foregroundStyle(.primary)
        .labelStyle(.iconOnly)
        .toolbar {
            if #available(iOS 27.1, *), usesRail {
                ToolbarItemGroup(placement: .topBarLeading) {
                    historyButtons
                    bookmarksButton
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    newTabButton
                    tabsButton
                }
                ToolbarSpacer(.fixed, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { moveButton }
                    .visibilityPriority(.high)
            }
        }
    }

    private var strip: some View {
        TabStrip(isShowingSettings: $isShowingSettings, supportsSplit: supportsSplit, onSelect: {}, horizontal: true)
    }

    private var tabsButton: some View {
        Button("Tabs", systemImage: "square.on.square") { sheet = .tabs }
            .accessibilityValue(String(browser.tabs.count))
            .help("Show tabs")
    }

    private var bookmarksButton: some View {
        Button("Bookmarks", systemImage: "book") { sheet = .bookmarks }
            .help("Bookmarks")
    }

    private var newTabButton: some View {
        Button("New Tab", systemImage: "plus") { newTab() }
            .help("New tab")
    }

    private var moveButton: some View {
        let destination = controlsEdge == .top ? "bottom" : "top"
        let moveTitle = railAvailable ? "Move controls out of rail" : "Move controls to " + destination
        let title = relocated ? "Restore browser controls" : moveTitle
        return Button(title, systemImage: relocated ? "arrow.uturn.backward" : "arrow.up.arrow.down") {
            relocated.toggle()
        }
        .accessibilityIdentifier("browser.moveControls")
        .help(title)
    }

    @ViewBuilder private var historyButtons: some View {
        if showsBack {
            Button("Back", systemImage: "chevron.backward", action: back).help("Back")
        }
        if showsForward {
            Button("Forward", systemImage: "chevron.forward", action: tab.goForward).help("Forward")
        }
    }

    private var pageMenu: some View {
        Menu("Xenon menu", systemImage: "ellipsis") {
            Section {
                Button("Privacy shields", systemImage: "shield.lefthalf.filled") { sheet = .shields }
                newTabButton.keyboardShortcut("t")
                Button("New Private Tab", systemImage: "hand.raised") { newTab(isPrivate: true) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                if supportsSplit {
                    Button(browser.splitTab == nil ? "Open Split View" : "Close Split View",
                           systemImage: "rectangle.split.2x1") {
                        isShowingSettings = false
                        browser.toggleSplitView()
                    }
                }
            }
            if compact && tab.canGoForward {
                Button("Forward", systemImage: "chevron.forward", action: tab.goForward)
            }
            if let url = tab.url, !isShowingSettings {
                Section {
                    ShareLink(item: url)
                    Button(browser.isBookmarked(url) ? "Remove Bookmark" : "Add Bookmark",
                           systemImage: browser.isBookmarked(url) ? "bookmark.slash" : "bookmark") {
                        browser.toggleBookmark(for: tab)
                    }
                }
            }
            Section {
                Button("Bookmarks", systemImage: "bookmark") { sheet = .bookmarks }
                Button("History", systemImage: "clock") { sheet = .history }
                Button("Extensions", systemImage: "puzzlepiece.extension") { sheet = .extensions }
                Button("Profile", systemImage: "person.crop.circle") { sheet = .profile }
                Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                    .keyboardShortcut(",")
            }
        }
        .help("Xenon menu")
    }

    private func back() {
        if isShowingSettings { isShowingSettings = false } else { tab.goBack() }
    }

    private func newTab(isPrivate: Bool = false) {
        isShowingSettings = false
        browser.newTab(isPrivate: isPrivate)
    }
}

struct AddressField: View {
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    var displayOverride: String? = nil
    var onNavigate: () -> Void = {}
    @FocusState private var isFocused: Bool
    @State private var text = ""

    var body: some View {
        if tab.isReading, displayOverride == nil, let host = tab.url?.host(), !host.isEmpty {
            Button {
                tab.isReading = false
            } label: {
                Text(host)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .floatingBrowserControl()
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show address bar, " + host)
            .accessibilityIdentifier("browser.domainPill")
            .help("Show browser controls")
        } else {
            editor
        }
    }

    private var editor: some View {
        HStack(spacing: 7) {
            Image(systemName: tab.isPrivate ? "hand.raised.fill" : (tab.url == nil ? "magnifyingglass" : "globe"))
                .font(.subheadline)
                .foregroundStyle(tab.isPrivate ? Color.indigo : .secondary)
                .accessibilityHidden(true)
            TextField("Search or enter URL", text: $text)
                .accessibilityLabel("Address")
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .focused($isFocused)
                .onSubmit {
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let input = text
                    onNavigate()
                    browser.navigate(input, in: tab)
                    isFocused = false
                }
            if isFocused && !text.isEmpty {
                BrowserControl(title: "Clear address", symbol: "xmark.circle.fill") { text = "" }
            } else if !isFocused && tab.url != nil && displayOverride == nil {
                BrowserControl(title: tab.isLoading ? "Stop loading" : "Reload",
                               symbol: tab.isLoading ? "xmark" : "arrow.clockwise", action: tab.reloadOrStop)
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .floatingBrowserControl()
        .onChange(of: displayedAddress, initial: true) { _, value in
            if !isFocused { text = value }
        }
        .onChange(of: isFocused) { _, focused in
            text = focused ? (displayOverride ?? tab.url?.absoluteString ?? "") : displayedAddress
        }
    }

    private var displayedAddress: String {
        displayOverride ?? tab.url?.host(percentEncoded: false) ?? tab.url?.absoluteString ?? ""
    }
}
