import SwiftUI

private extension EnvironmentValues {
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
    let showTabs: () -> Void
    var sidebarVisible = false

    private var showsBack: Bool { isShowingSettings || tab.canGoBack }
    private var showsForward: Bool { !compact && !isShowingSettings && tab.canGoForward }

    private var usesRail: Bool { railAvailable && !relocated }
    private var stacksActions: Bool { compact && !usesRail }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if !usesRail && !stacksActions { navigationActions }
                AddressField(tab: tab, displayOverride: isShowingSettings ? "xenon://settings" : nil) {
                    isShowingSettings = false
                }
                .id(tab.id)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
                if !usesRail && !stacksActions { inlinePageActions }
            }
            if stacksActions {
                HStack(spacing: 6) {
                    navigationActions
                    inlinePageActions
                }
            }
        }
        .buttonStyle(BrowserIconButtonStyle(floating: true))
        .animation(motion, value: showsBack)
        .animation(motion, value: showsForward)
        .padding(.horizontal, compact ? 8 : 14)
        .padding(.vertical, 8)
        .foregroundStyle(.primary)
        .frame(maxWidth: 850)
        .labelStyle(.iconOnly)
        .toolbar {
            if #available(iOS 27.1, *), usesRail {
                ToolbarItemGroup(placement: .bottomBar) {
                    navigationActions
                    newTabButton
                    pageActions
                }
                ToolbarItem(placement: .bottomBar) { moveButton }
                    .visibilityPriority(.high)
            }
        }
    }

    private var newTabButton: some View {
        Button("New Tab", systemImage: "plus") { newTab() }
            .help("New tab")
    }

    @ViewBuilder private var inlinePageActions: some View {
        if relocated { newTabButton }
        pageActions
        moveButton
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

    @ViewBuilder private var navigationActions: some View {
        Button(sidebarVisible ? "Collapse vertical tabs" : "Expand vertical tabs",
               systemImage: compact ? "square.on.square" : "sidebar.leading", action: showTabs)
            .help(sidebarVisible ? "Collapse vertical tabs" : "Expand vertical tabs")
        if showsBack {
            Button("Back", systemImage: "chevron.backward", action: back).help("Back")
        }
        if showsForward {
            Button("Forward", systemImage: "chevron.forward", action: tab.goForward).help("Forward")
        }
    }

    @ViewBuilder private var pageActions: some View {
        Button("Privacy shields", systemImage: browser.shieldsAreEnabled(for: tab.url)
               ? "shield.lefthalf.filled" : "shield.slash") { sheet = .shields }
            .help("Privacy shields")
        Menu("Xenon menu", systemImage: "ellipsis") {
            Section {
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
