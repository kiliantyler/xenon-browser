import SwiftUI

struct BrowserChrome: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserAnimation) private var motion
    @ObservedObject var tab: BrowserTab
    @Binding var isShowingSettings: Bool
    @Binding var sheet: BrowserSheet?
    let compact: Bool
    let supportsSplit: Bool
    let showTabs: () -> Void
    var sidebarVisible = false

    private var showsBack: Bool { isShowingSettings || tab.canGoBack }
    private var showsForward: Bool { !compact && !isShowingSettings && tab.canGoForward }

    var body: some View {
        HStack(spacing: 6) {
            BrowserControl(title: sidebarVisible ? "Collapse vertical tabs" : "Expand vertical tabs",
                           symbol: compact ? "square.on.square" : "sidebar.leading", action: showTabs)
                .floatingBrowserControl()
            if showsBack {
                BrowserControl(title: "Back", symbol: "chevron.backward", action: back)
                    .floatingBrowserControl()
            }
            if showsForward {
                BrowserControl(title: "Forward", symbol: "chevron.forward", action: tab.goForward)
                    .floatingBrowserControl()
            }
            AddressField(tab: tab, displayOverride: isShowingSettings ? "xenon://settings" : nil) {
                isShowingSettings = false
            }
            .id(tab.id)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            BrowserControl(title: "Privacy shields", symbol: browser.shieldsAreEnabled(for: tab.url)
                           ? "shield.lefthalf.filled" : "shield.slash") { sheet = .shields }
                .floatingBrowserControl()
            Menu {
                Section {
                    Button("New Tab", systemImage: "plus") { newTab() }
                        .keyboardShortcut("t")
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
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 21))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Xenon menu")
            .help("Xenon menu")
            .floatingBrowserControl()
        }
        .animation(motion, value: showsBack)
        .animation(motion, value: showsForward)
        .padding(.horizontal, compact ? 8 : 14)
        .padding(.vertical, 8)
        .foregroundStyle(.primary)
        .frame(maxWidth: 850)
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
