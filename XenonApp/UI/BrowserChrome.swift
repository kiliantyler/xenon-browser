import SwiftUI

extension EnvironmentValues {
    var hasVerticalBrowserBar: Bool {
        if #available(iOS 27.1, *) { return toolbarVerticalEdge != nil }
        return false
    }
}

enum BrowserControlsPlacement: String {
    case automatic, top, bottom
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
    @Binding var placement: BrowserControlsPlacement
    let compactWindow: Bool
    let topLane: CGRect?
    let railCenterOffset: CGFloat
    let showTabs: () -> Void

    private var showsBack: Bool { isShowingSettings || tab.canGoBack }
    private var showsForward: Bool { !compact && !isShowingSettings && tab.canGoForward }

    private var usesRail: Bool { compactWindow && railAvailable && placement == .automatic }
    private var showsStrip: Bool { !compact && !isShowingSettings && browser.tabs.count > 1 }

    var body: some View {
        VStack(spacing: 2) {
            if showsStrip && controlsEdge == .bottom { strip }
            if compact && !usesRail {
                address
                HStack(spacing: 8) {
                    navigationGroup
                    Spacer()
                    tabActions
                }
            } else {
                AddressBarRow(lane: topLane, margin: usesRail ? 22 : 14,
                              preferredWidth: usesRail ? 340 : 360, centerOffset: usesRail ? railCenterOffset : 0) {
                    HStack(spacing: 6) { if !usesRail { navigationGroup } }
                    address
                    HStack(spacing: 6) { if !usesRail { tabActions } }
                }
                .padding(.top, topLane == nil ? 0 : 14)
                .frame(height: topLane?.height ?? 44)
            }
            if showsStrip && controlsEdge == .top { strip }
        }
        .buttonStyle(BrowserIconButtonStyle(floating: true, symbolSize: 20))
        .animation(motion, value: showsBack)
        .animation(motion, value: showsForward)
        .padding(.horizontal, compact && !usesRail ? 6 : 0)
        .padding(.vertical, topLane == nil ? 5 : 0)
        .foregroundStyle(.primary)
        .labelStyle(.iconOnly)
        .toolbar {
            if #available(iOS 27.1, *), usesRail {
                ToolbarItemGroup(placement: .topBarLeading) { historyButtons }
                ToolbarSpacer(.fixed, placement: .topBarLeading)
                ToolbarItem(placement: .topBarLeading) { bookmarksButton }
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

    private var address: some View {
        AddressField(tab: tab, displayOverride: isShowingSettings ? "xenon://settings" : nil,
                     onNavigate: { isShowingSettings = false }) { pageMenu }
            .id(tab.id)
            .frame(maxWidth: 360)
    }

    @ViewBuilder private var navigationGroup: some View {
        historyButtons
        bookmarksButton
    }

    @ViewBuilder private var tabActions: some View {
        HStack(spacing: 0) {
            newTabButton
            tabsButton
        }
        .buttonStyle(BrowserIconButtonStyle(symbolSize: 20))
        .floatingBrowserControl()
        moveButton
    }

    private var strip: some View {
        TabStrip(isShowingSettings: $isShowingSettings, supportsSplit: supportsSplit, onSelect: {}, horizontal: true)
    }

    private var tabsButton: some View {
        Button("Tabs", systemImage: "square.on.square", action: showTabs)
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
        let destination: BrowserControlsPlacement = usesRail || controlsEdge == .top ? .bottom : .top
        let moveTitle = usesRail ? "Move controls out of rail" : "Move controls to " + destination.rawValue
        let title = placement == .automatic ? moveTitle : "Restore browser controls"
        return Button(title, systemImage: placement == .automatic ? "arrow.up.arrow.down" : "arrow.uturn.backward") {
            placement = placement == .automatic ? destination : .automatic
        }
        .accessibilityIdentifier("browser.moveControls")
        .help(title)
    }

    @ViewBuilder private var historyButtons: some View {
        Button("Back", systemImage: "chevron.backward", action: back)
            .disabled(!showsBack)
            .help("Back")
        if showsForward {
            Button("Forward", systemImage: "chevron.forward", action: tab.goForward).help("Forward")
        }
    }

    private var pageMenu: some View {
        Menu("Xenon menu", systemImage: tab.isPrivate ? "hand.raised" : "line.3.horizontal.decrease") {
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

/// Keep the location centered in the window unless it would overlap either
/// action group or the system status cluster.
private struct AddressBarRow: Layout {
    let lane: CGRect?
    let margin: CGFloat
    let preferredWidth: CGFloat
    let centerOffset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 360, height: proposal.height ?? 44)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let left = bounds.minX + (lane?.minX ?? 0) + margin
        let right = bounds.minX + min(bounds.width, lane?.maxX ?? bounds.width) - margin
        let first = subviews[0].sizeThatFits(.unspecified)
        let last = subviews[2].sizeThatFits(.unspecified)
        subviews[0].place(at: CGPoint(x: left, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: right, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        let start = left + first.width + (first.width > 0 ? 6 : 0)
        let end = right - last.width - (last.width > 0 ? 6 : 0)
        let width = min(preferredWidth, max(0, end - start))
        let center = min(max(bounds.midX + centerOffset, start + width / 2), end - width / 2)
        subviews[1].place(at: CGPoint(x: center, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: width, height: 44))
    }
}

struct AddressField<Leading: View>: View {
    @Environment(\.layoutDirection) private var direction
    @EnvironmentObject private var browser: BrowserStore
    @ObservedObject var tab: BrowserTab
    var displayOverride: String? = nil
    var onNavigate: () -> Void = {}
    @ViewBuilder let leading: () -> Leading
    @FocusState private var isFocused: Bool
    @State private var text = ""

    @Environment(\.browserAnimation) private var motion

    private var collapsed: Bool {
        tab.isReading && displayOverride == nil && tab.url?.host() != nil && !isFocused
    }

    var body: some View {
        HStack(spacing: 0) {
            leading()
                .labelStyle(.iconOnly)
                .buttonStyle(BrowserIconButtonStyle())
                .frame(width: 44)
                .floatingBrowserControl(enabled: collapsed)
            HStack(spacing: 0) {
                // The host sets the compact width; the same text field handles editing in both sizes.
                Text(collapsed ? displayedAddress : " ")
                    .font(.subheadline)
                    .lineLimit(1)
                    .hidden()
                    .accessibilityHidden(true)
                    .frame(maxWidth: collapsed ? nil : .infinity)
                    .overlay {
                        editor
                    }

                if isFocused && !text.isEmpty {
                    BrowserControl(title: "Clear address", symbol: "xmark.circle.fill") { text = "" }
                } else if !isFocused && tab.url != nil && displayOverride == nil {
                    BrowserControl(title: tab.isLoading ? "Stop loading" : "Reload",
                                   symbol: tab.isLoading ? "xmark" : "arrow.clockwise", action: tab.reloadOrStop)
                }
            }
            .frame(minHeight: 44)
            .floatingBrowserControl(verticalInset: 5, enabled: collapsed)
            .frame(maxWidth: collapsed ? 210 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 2)
        .frame(minHeight: 44)
        .floatingBrowserControl(enabled: !collapsed)
        .animation(motion, value: collapsed)
        .frame(maxWidth: .infinity)
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            let offset = drag.translation
            guard !isFocused, displayOverride == nil, browser.selectedTabID == tab.id,
                  abs(offset.width) >= 50, abs(offset.width) > 2 * abs(offset.height),
                  let index = browser.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
            let movesBack = (offset.width > 0) == (direction == .leftToRight)
            let adjacent = index + (movesBack ? -1 : 1)
            if browser.tabs.indices.contains(adjacent) { browser.select(browser.tabs[adjacent]) }
        })
        .onChange(of: displayedAddress, initial: true) { _, value in
            if !isFocused { text = value }
        }
        .onChange(of: isFocused) { _, focused in
            if focused { tab.isReading = false }
            text = focused ? (displayOverride ?? tab.url?.absoluteString ?? "") : displayedAddress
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

    private var editor: some View {
        TextField("Search or enter URL", text: $text)
            .accessibilityLabel("Address")
            .font(.subheadline)
            .multilineTextAlignment(isFocused ? .leading : .center)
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
    }

    private var displayedAddress: String {
        displayOverride ?? tab.url?.host(percentEncoded: false) ?? tab.url?.absoluteString ?? ""
    }
}
