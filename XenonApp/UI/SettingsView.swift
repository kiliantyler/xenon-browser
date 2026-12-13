import StoreKit
import SwiftUI
import Translation
import UniformTypeIdentifiers
import WebKit
import XenonCore

/// Xenon's settings, a sheet over the page.
struct SettingsView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsView.appearanceKey) private var appearance = SettingsView.appearances[0]
    @AppStorage(XenonTheme.Collection.themeKey) private var theme = XenonTheme.Collection.standard
    @State private var query = ""
    let onShowPage: () -> Void
    let onShowReleaseNotes: () -> Void
    var onSendFeedback: (() -> Void)?

    static let appearanceKey = "xenon.appearance.theme"
    static let appearances = ["Automatic", "Light", "Dark"]
    private static let defaultBrowserTitle = "Default Browser"

    var body: some View {
        NavigationStack {
            List {
                if showsDefaultBrowser {
                    Section {
                        Button(action: browser.openDefaultApps) {
                            HStack {
                                Label(Self.defaultBrowserTitle, systemImage: "globe")
                                Spacer()
                                if browser.defaultBrowser.status == true {
                                    Image(systemName: "checkmark").accessibilityLabel("Xenon is the default")
                                }
                                Image(systemName: "arrow.up.right").foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                        }
                        .help("Open Default Apps")
                    }
                }
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section { pages(.search, .privacy, .privateBrowsing) }
                    Section { pages(.bookmarks, .readingList, .history, .downloads, .tabGroups, .importExport) }
                    Section {
                        Picker(selection: $appearance) {
                            ForEach(Self.appearances, id: \.self) { Text($0).tag($0) }
                        } label: {
                            Label("Appearance", systemImage: "circle.lefthalf.filled")
                        }
                        collectionPicker("Browser Theme", symbol: "paintpalette", selection: $theme)
                        pages(.appIcon, .startPage, .toolbars, .websiteSettings, .openLinks, .features)
                    }
                    Section { pages(.support, .about) }
                } else {
                    results
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Settings")
            .settingsPage("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    BrowserControl(title: "Done", symbol: "checkmark") { dismiss() }
                }
            }
        }
    }

    private var showsDefaultBrowser: Bool {
        browser.defaultBrowser.eligible && SettingsPage.matcher(for: query)(Self.defaultBrowserTitle)
    }

    /// The controls a search names, each a way to the page that holds it.
    @ViewBuilder private var results: some View {
        let matches = SettingsPage.search(query)
        if matches.isEmpty && !showsDefaultBrowser {
            ContentUnavailableView.search(text: query)
        } else {
            ForEach(matches) { match in
                NavigationLink {
                    destination(match.page).settingsPage(match.page.title)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(match.control)
                            Text(match.page.title).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: match.page.symbol)
                    }
                }
                .accessibilityLabel(match.control + ", in " + match.page.title)
            }
        }
    }

    private func pages(_ pages: SettingsPage...) -> some View {
        ForEach(pages) { page in
            NavigationLink {
                destination(page).settingsPage(page.title)
            } label: {
                Label(page.title, systemImage: page.symbol)
                if page == .support, SupportStore.shared.active {
                    Spacer()
                    Text("Supporter").font(.caption.bold()).foregroundStyle(.tint)
                }
            }
        }
    }

    /// The page itself, the same whether the list or a search leads to it.
    @ViewBuilder private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .search:
            SearchSettings { url in
                browser.newTab(url: url)
                onShowPage()
            }
        case .privacy: PrivacySettings()
        case .privateBrowsing: PrivateBrowsingSettings()
        case .bookmarks: library(.bookmarks)
        case .readingList: library(.reading)
        case .history: library(.history)
        case .downloads: DownloadsList()
        case .tabGroups: TabGroupSettings()
        case .importExport: ImportExportSettings()
        case .appIcon: AppIconSettings()
        case .startPage: StartPageSettings()
        case .toolbars: ToolbarSettings()
        case .websiteSettings: WebsiteSettings()
        case .openLinks: OpenLinksSettings()
        case .features: FeatureSettings()
        case .support: SupportSettings()
        case .about:
            AboutSettings(showNotes: onShowReleaseNotes, sendFeedback: onSendFeedback)
        }
    }

    private var libraryTab: BrowserTab? {
        guard let tab = browser.selectedTab, !browser.isLocked(tab) else { return nil }
        return tab
    }

    private func library(_ kind: BrowserSheet) -> some View {
        LibraryList(kind: kind, tab: libraryTab, finish: onShowPage) { url in
            if let tab = libraryTab {
                browser.navigate(url.absoluteString, in: tab)
            } else {
                browser.newTab(url: url)
            }
            onShowPage()
        }
    }
}

extension View {
    /// Every settings page: a small title, and the whole sheet's width beside the status cluster.
    func settingsPage(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline).statusClusterInCorner()
    }
}

/// A row of fixed choices, shared by the settings pages.
func choice(_ title: String, _ selection: Binding<String>, _ options: [String]) -> some View {
    Picker(title, selection: selection) {
        ForEach(options, id: \.self) { Text($0).tag($0) }
    }
}

private struct SearchSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @AppStorage(ToolbarOptions.suggestionsKey) private var suggestions = true
    @AppStorage(ToolbarOptions.pastSearchesKey) private var pastSearches = true
    @AppStorage(ToolbarOptions.openTabsKey) private var openTabs = true
    @AppStorage(ToolbarOptions.fillInKey) private var fillIn = true
    @AppStorage(ToolbarOptions.startPageKey) private var startPage = false
    @AppStorage(ToolbarOptions.standardKeyboardKey) private var standardKeyboard = false
    @State private var sessionLink = ""
    @State private var linkRejected = false
    /// Opens one of Kagi's own pages in a new tab and closes settings.
    let open: (URL) -> Void

    var body: some View {
        Form {
            Picker("Search Engine", selection: $browser.preferences.searchEngine) {
                // A badge keeps each row the button it is for VoiceOver.
                ForEach(SearchEngine.allCases) { engine in
                    Text(engine.displayName).badge(engine == .recommended ? Text("Recommended") : nil).tag(engine)
                }
            }
            .pickerStyle(.inline)
            if browser.preferences.searchEngine == .kagi { kagi }
            Section {
                Toggle("Search Suggestions", isOn: $suggestions)
            } footer: {
                Text("What you type in the address field is sent to \(browser.preferences.searchEngine.displayName) "
                     + "as you type. Private tabs never send it.")
            }
            Section("Address Field") {
                Toggle("Past Searches", isOn: $pastSearches)
                Toggle("Open Tabs", isOn: $openTabs)
                Toggle("Fill In Addresses", isOn: $fillIn)
                Toggle("Show Start Page When Tapped", isOn: $startPage)
                Toggle("Standard Keyboard", isOn: $standardKeyboard)
            }
        }
    }
}

private extension SearchSettings {
    /// Kagi's account pages and the Session Link that signs private tabs in.
    @ViewBuilder var kagi: some View {
        Section {
            if browser.kagiToken == nil {
                HStack {
                    SecureField("Paste Your Session Link", text: $sessionLink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { save(sessionLink) }
                        .accessibilityLabel("Session Link")
                    PasteButton(payloadType: String.self) { save($0.first ?? "") }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("Paste Session Link")
                }
                Button("Copy Session Link from Kagi", systemImage: "link") { open(Kagi.account) }
            } else {
                LabeledContent {
                    BrowserControl(title: "Remove Session Link", symbol: "trash") { Task { await browser.setKagiSession(nil) } }
                } label: {
                    Label("Session Link Saved", systemImage: "checkmark.seal")
                }
            }
        } header: {
            Text("Kagi in Private Tabs")
        } footer: {
            if linkRejected {
                Text("That is not a Kagi Session Link. Copy it from Kagi's account settings.").foregroundStyle(.red)
            } else {
                Text("A Session Link signs private tabs in to Kagi. It opens your account, so Xenon keeps it in "
                     + "the keychain on this device and never shows it. Signing out on Kagi ends the link.")
            }
        }
        Section {
            Button("Sign In to Kagi", systemImage: "person.crop.circle") { open(Kagi.signIn) }
            Button("Kagi Settings", systemImage: "slider.horizontal.3") { open(Kagi.settings) }
        } footer: {
            Text("Regular tabs stay signed in once you sign in. Bangs go to Kagi, your own included, and the page "
                 + "menu gains Summarize with Kagi and Translate with Kagi.")
        }
    }

    func save(_ pasted: String) {
        Task { linkRejected = await !browser.setKagiSession(pasted) }
        sessionLink = ""
    }
}

private struct PrivacySettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var confirmsClear = false
    @State private var isClearing = false
    @AppStorage(BrowserTab.cookiePopupsKey) private var cookiePopups = false

    var body: some View {
        Form {
            Section {
                Toggle("Block Ads and Trackers", isOn: Binding {
                    browser.preferences.privacy.shieldLevel != .off
                } set: { browser.preferences.privacy.shieldLevel = $0 ? .standard : .off })
                Toggle("Global Privacy Control", isOn: $browser.preferences.privacy.sendGlobalPrivacyControl)
                Toggle("Answer Cookie Popups", isOn: $cookiePopups)
                NavigationLink("Filter Lists") {
                    Form {
                        PrivacyControls()
                        if let error = browser.privacyError { Text(error).foregroundStyle(.red) }
                    }
                    .settingsPage("Filter Lists")
                }
            } footer: {
                Text("Answering a cookie popup declines its cookies where the popup offers that.")
            }
            Section {
                NavigationLink("Website Data") { WebsiteDataSettings().settingsPage("Website Data") }
                Button("Clear History and Website Data", role: .destructive) { confirmsClear = true }
                    .disabled(isClearing)
            }
        }
        .confirmationDialog("Clear history, cookies, caches, and website storage?", isPresented: $confirmsClear,
                            titleVisibility: .visible) {
            Button("Clear History and Website Data", role: .destructive) {
                isClearing = true
                Task {
                    browser.clearHistory()
                    await browser.clearWebsiteData()
                    isClearing = false
                }
            }
        }
    }
}

private struct PrivateBrowsingSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @AppStorage(BrowserStore.privateBlockingKey) private var blocks = true
    @AppStorage(BrowserTab.privateDarkPagesKey) private var darkPages = false
    @AppStorage(BrowserStore.privateLockKey) private var locks = false

    var body: some View {
        Form {
            Section {
                Toggle("Block Ads and Trackers", isOn: $blocks)
                Toggle("Dark Pages", isOn: $darkPages)
            }
            Section {
                Toggle("Lock Private Tabs with " + PrivateLock.method.name, isOn: Binding { locks } set: { on in
                    Task { await browser.setPrivateLock(on) }
                })
            } footer: {
                Text("Private tabs stay hidden until you unlock them, each time Xenon comes back to the screen.")
            }
        }
        .onChange(of: blocks) { browser.refreshPrivacy() }
    }
}

/// What sites have stored on this device, removable site by site.
private struct WebsiteDataSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var records: [WKWebsiteDataRecord] = []
    @State private var loaded = false
    var body: some View {
        List {
            ForEach(records, id: \.displayName) { record in
                LabeledContent(record.displayName, value: record.dataTypes.count == 1 ? "1 kind" : "\(record.dataTypes.count) kinds")
            }
            .onDelete { offsets in
                let removed = offsets.map { records[$0] }
                records.remove(atOffsets: offsets)
                Task { await browser.clearWebsiteData(for: removed) }
            }
        }
        .overlay {
            if loaded, records.isEmpty {
                ContentUnavailableView("No website data", systemImage: "externaldrive",
                                       description: Text("Sites have stored nothing on this device."))
            }
        }
        .task {
            records = await browser.websiteData().sorted { $0.displayName < $1.displayName }
            loaded = true
        }
    }
}

private struct ImportExportSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var importing = false
    @State private var exporting = false
    @State private var document: BookmarksDocument?
    @State private var transfer: Task<Void, Never>?
    @State private var result: String?

    var body: some View {
        Form {
            Section {
                Button("Import Bookmarks") { importing = true }
                Button("Export Bookmarks") {
                    transfer = Task {
                        defer { transfer = nil }
                        let snapshot = await browser.exportBookmarks()
                        guard !Task.isCancelled else { return }
                        document = BookmarksDocument(data: snapshot.data, count: snapshot.count)
                        exporting = true
                    }
                }.disabled(browser.bookmarks.isEmpty && browser.folders.isEmpty)
            } footer: {
                Text(result ?? "Bookmarks travel as the HTML file other browsers import and export.")
            }
            .disabled(transfer != nil)
            if let transfer {
                BrowserControl(title: "Cancel transfer", symbol: "xmark.circle") { transfer.cancel() }
            }
        }
        .onDisappear { transfer?.cancel() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.html]) { picked in
            transfer = Task {
                defer { transfer = nil }
                do {
                    let found = try await BookmarkFile.load(picked.get())
                    let added = try await browser.importBookmarks(found.pages, folders: found.folders)
                    result = "Added \(added) of \(found.pages.count) bookmarks. The rest were already saved."
                } catch {
                    if !Task.isCancelled, (error as? CocoaError)?.code != .userCancelled {
                        result = "That file could not be read."
                    }
                }
            }
        }
        .fileExporter(isPresented: $exporting, document: document,
                      contentType: .html, defaultFilename: "Xenon Bookmarks") { saved in
            defer { document = nil }
            switch saved {
            case .success: result = "Exported \(document?.count ?? 0) bookmarks."
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { result = "That file could not be saved." }
            }
        }
    }
}

private struct BookmarksDocument: FileDocument {
    static let readableContentTypes = [UTType.html]
    let data: Data
    let count: Int

    init(data: Data, count: Int) {
        self.data = data
        self.count = count
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        count = 0
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct TabGroupSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var edit = GroupEdit()

    var body: some View {
        List {
            ForEach(browser.groups) { group in
                let count = browser.tabs(inGroup: group.id).count
                HStack {
                    LabeledContent(group.name, value: count == 1 ? "1 Tab" : "\(count) Tabs")
                    Menu("Group options for \(group.name)", systemImage: "ellipsis") {
                        GroupActions(group: group, edit: $edit)
                    }
                    .labelStyle(.iconOnly)
                    .help("Group options")
                }
            }
            .onMove { [groups = browser.groups] indices, destination in
                guard let index = indices.first else { return }
                browser.moveGroup(groups[index].id, by: destination - index - (destination > index ? 1 : 0))
            }
            .onDelete { [groups = browser.groups] offsets in
                if let index = offsets.first { edit.deleting = groups[index] }
            }
        }
        .modifier(GroupDialogs(edit: $edit))
        .overlay {
            if browser.groups.isEmpty {
                ContentUnavailableView("No tab groups", systemImage: "square.on.square",
                                       description: Text("Make one from the menu in the tab overview."))
            }
        }
    }
}

private struct ToolbarSettings: View {
    @Environment(\.browserWindow) private var window
    @AppStorage(ToolbarOptions.rightKey) private var onRight = true
    @AppStorage(ToolbarOptions.bottomKey) private var atBottom = false
    @AppStorage(ToolbarOptions.besideKey) private var beside = true
    @AppStorage(ToolbarOptions.clearCameraKey) private var clearsCameraFolded = ToolbarOptions.clearCameraFoldedDefault
    @AppStorage(ToolbarOptions.clearCameraOpenKey) private var clearsCameraOpen = ToolbarOptions.clearCameraOpenDefault
    @AppStorage(ToolbarOptions.tabLayoutKey) private var tabLayout = ToolbarOptions.tabLayouts[0]
    @AppStorage(ToolbarOptions.tabsOpenKey) private var tabsOpen = ToolbarOptions.tabsOpen[0]
    @AppStorage(AddressPosition.foldedKey) private var foldedAddress = AddressPosition.foldedDefault
    @AppStorage(AddressPosition.openKey) private var openAddress = AddressPosition.openDefault
    @AppStorage(ToolbarHiding.key) private var hideFolded = ToolbarHiding.onScroll.rawValue
    @AppStorage(ToolbarHiding.openKey) private var hideOpen = ToolbarHiding.onScroll.rawValue
    /// The layout picked here; until one is, the layout the window uses now.
    @State private var picked: ToolbarLayout?

    private var layout: ToolbarLayout { picked ?? window.layout }
    private var compact: Bool { layout == .compact }

    private var position: Binding<String> {
        Binding { atBottom ? "Bottom" : onRight ? "Right" : "Left" } set: { choice in
            atBottom = choice == "Bottom"
            if !atBottom { onRight = choice == "Right" }
        }
    }

    var body: some View {
        Form {
            Section {
                ToolbarPreview(window: layout == window.layout ? window.size : layout.sample(folds: window.folds),
                               addressAtTop: (compact ? foldedAddress : openAddress) == AddressPosition.choices[0])
            }
            Section {
                NavigationLink("Toolbar Buttons") {
                    ToolbarButtonSettings().settingsPage("Toolbar Buttons")
                }
                choice("Toolbar Position", position, ["Left", "Right", "Bottom"])
                NavigationLink("Page Menu") {
                    PageMenuSettings().settingsPage("Page Menu")
                }
            }
            Section {
                Picker("Layout", selection: Binding { layout } set: { picked = $0 }) {
                    ForEach(ToolbarLayout.allCases) { Text($0.title(folds: window.folds)).tag($0) }
                }
                .pickerStyle(.segmented)
                choice("Address", compact ? $foldedAddress : $openAddress, AddressPosition.choices)
                choice("Hide Toolbars", compact ? $hideFolded : $hideOpen, ToolbarHiding.allCases.map(\.rawValue))
                Toggle("Move Buttons Clear of Camera", isOn: compact ? $clearsCameraFolded : $clearsCameraOpen)
                if !compact {
                    Toggle("Address Beside Buttons", isOn: $beside).disabled(!atBottom)
                }
            } header: {
                Text("Layout")
            } footer: {
                Text("Xenon is using the \(window.layout.title(folds: window.folds)) layout now. "
                     + "Move Buttons Clear of Camera keeps a site's fixed top bar below the status icons while they "
                     + "show instead of sliding under them. When the toolbars hide, it takes the whole screen. "
                     + "Website Settings can change this for one site.")
            }
            Section {
                choice("Show Tabs Opens", $tabsOpen, ToolbarOptions.tabsOpen)
                choice("Tab Layout", $tabLayout, ToolbarOptions.tabLayouts)
            }
        }
    }
}

/// The toolbars as a window of the layout shows them, laid out by the rule the browser uses: where the address
/// and the buttons stand, in what order, with or without the handle, and which chosen buttons do not fit.
private struct ToolbarPreview: View {
    let window: CGSize
    let addressAtTop: Bool
    @AppStorage(ToolbarOptions.rightKey) private var onRight = true
    @AppStorage(ToolbarOptions.bottomKey) private var atBottom = false
    @AppStorage(ToolbarOptions.besideKey) private var beside = true
    @AppStorage("xenon.pill.fraction") private var fraction = 1.0
    @AppStorage(ToolbarButton.key) private var stored = ToolbarButton.standard

    var body: some View {
        let handle = ToolbarButton.named(stored).contains(.handle)
        var fit: (shown: [ToolbarButton], left: [ToolbarButton]) = ([], [])
        let controls = BrowserLayout.controls(pane: window, lane: nil, addressAtTop: addressAtTop, atBottom: atBottom,
                                              beside: beside, onRight: onRight, fraction: fraction,
                                              handle: handle) { room in
            fit = ToolbarButton.fitting(stored, room: room)
            return fit.shown.reduce(0) { $0 + $1.weight }
        }
        let shown = controls.bar ? fit.shown.filter { $0 != .handle } : fit.shown
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                let scale = min(proxy.size.width / window.width, proxy.size.height / window.height)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 14).fill(.background.secondary)
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
                        .frame(width: window.width * scale, height: window.height * scale)
                    Capsule().fill(.background).overlay { Capsule().strokeBorder(.separator) }
                        .overlay { Text("example.com").font(.caption2).lineLimit(1).padding(.horizontal, 4) }
                        .frame(width: controls.address.width * scale, height: controls.address.height * scale)
                        .offset(x: controls.address.minX * scale, y: controls.address.minY * scale)
                    buttons(shown, bar: controls.bar, scale: scale)
                        .frame(width: controls.buttons.width * scale, height: controls.buttons.height * scale)
                        .background(.background, in: Capsule())
                        .overlay { Capsule().strokeBorder(.separator) }
                        .offset(x: controls.buttons.minX * scale, y: controls.buttons.minY * scale)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(height: 220)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Toolbar preview")
            .accessibilityValue(summary(shown, bar: controls.bar))
            if !fit.left.isEmpty {
                Text("No room for \(fit.left.map(\.title).formatted()) in this layout.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func buttons(_ shown: [ToolbarButton], bar: Bool, scale: CGFloat) -> some View {
        let layout = bar ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            ForEach(shown) { button in
                Group {
                    if button == .handle {
                        Capsule().fill(.tertiary).frame(width: 30 * scale, height: 7 * scale)
                    } else {
                        Image(systemName: button == .backForward ? "chevron.backward" : button.symbol)
                            .font(.system(size: max(8, 20 * scale)))
                    }
                }
                .frame(width: 44 * scale, height: 44 * scale)
            }
        }
    }

    private func summary(_ shown: [ToolbarButton], bar: Bool) -> String {
        let place = bar ? "Bottom bar" : (onRight ? "Right edge" : "Left edge")
        return [place, "Address at the " + (addressAtTop ? "top" : "bottom"),
                shown.map(\.title).formatted()].joined(separator: ", ")
    }
}

/// An item of a setting that is a choice in an order: a toolbar button, a section of the start page.
protocol ShownItem: StoredOrder, Identifiable {
    var title: String { get }
    var symbol: String { get }
    var detail: String? { get }
}

extension ToolbarButton: ShownItem {}
extension StartSection: ShownItem {
    var detail: String? { nil }
}

/// The shown items of such a setting, to put in order and take away, over the rest, to add.
private struct ShownItemsEditor<Item: ShownItem, Footer: View, More: View>: View {
    let shown: [Item]
    /// The title over the items left to add.
    let rest: String
    var canAdd: (Item) -> Bool = { _ in true }
    let save: ([Item]) -> Void
    @ViewBuilder let footer: () -> Footer
    /// The sections under the two lists.
    @ViewBuilder let more: () -> More

    var body: some View {
        let hidden = Item.allCases.filter { !shown.contains($0) }
        List {
            Section {
                ForEach(shown) { item in
                    row(item)
                }
                .onMove { from, to in
                    var items = shown
                    items.move(fromOffsets: from, toOffset: to)
                    save(items)
                }
                .onDelete { offsets in
                    var items = shown
                    items.remove(atOffsets: offsets)
                    save(items)
                }
            } header: {
                Text("Shown, top to bottom")
            } footer: {
                footer()
            }
            if !hidden.isEmpty {
                Section(rest) {
                    ForEach(hidden) { item in
                        HStack {
                            row(item)
                            Spacer()
                            BrowserControl(title: "Show " + item.title, symbol: "plus.circle.fill") {
                                save(shown + [item])
                            }
                            .foregroundStyle(.green)
                            .disabled(!canAdd(item))
                        }
                    }
                }
            }
            more()
        }
        .environment(\.editMode, .constant(.active))
        // A row added to an always-editing list comes without its remove and reorder controls, so the
        // list is made again whenever the number of shown items changes.
        .id(shown.count)
    }

    private func row(_ item: Item) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                if let detail = item.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: item.symbol)
        }
    }
}

private struct ToolbarButtonSettings: View {
    @AppStorage(ToolbarButton.key) private var stored = ToolbarButton.standard

    var body: some View {
        let shown = ToolbarButton.stored(stored)
        let used = shown.reduce(0) { $0 + $1.weight }
        ShownItemsEditor(shown: shown, rest: "More Buttons",
                         canAdd: { used + $0.weight <= ToolbarButton.limit },
                         save: { stored = ToolbarButton.store($0) }) {
            Text("\(used) of \(ToolbarButton.limit), Back and Forward counting as two. A screen too small for them all shows the first that fit.")
        } more: {
            Section {
                Button("Reset Toolbar Buttons") { stored = ToolbarButton.standard }
                    .disabled(stored == ToolbarButton.standard)
            }
        }
    }
}

@MainActor @ViewBuilder
private func collectionPicker(_ title: String, symbol: String, selection: Binding<XenonTheme.Collection>) -> some View {
    if SupportStore.shared.active {
        Picker(selection: selection) {
            ForEach(XenonTheme.Collection.allCases, id: \.self) { style in
                Text(style.rawValue).tag(style)
            }
        } label: {
            Label(title, systemImage: symbol)
        }
    }
}

/// Which sections the start page shows, in what order, and whether its ground glows. Settings shows it, and so
/// does the start page's own button.
struct StartPageSettings: View {
    @AppStorage(XenonTheme.Collection.groundKey) private var ground = XenonTheme.Collection.standard
    @AppStorage(StartSection.key) private var stored = StartSection.standard
    @AppStorage(StartSection.glowKey) private var glow = true

    var body: some View {
        ShownItemsEditor(shown: StartSection.named(stored), rest: "More Sections",
                         save: { stored = StartSection.store($0) }) {
            Text("A section with nothing in it yet is left off the start page.")
        } more: {
            Section {
                collectionPicker("Background", symbol: "photo", selection: $ground)
                if ground.available == .standard { Toggle("Glow", isOn: $glow) }
            } footer: {
                if ground.available == .standard {
                    Text("A soft light in the accent colour behind the start page.")
                }
            }
            Section {
                Button("Reset Start Page") {
                    stored = StartSection.standard
                    glow = true
                    ground = .standard
                }
                .disabled(stored == StartSection.standard && glow && ground.available == .standard)
            }
        }
    }
}

private struct PageMenuSettings: View {
    @AppStorage(PageMenuItem.key) private var stored = ""

    var body: some View {
        Form {
            ForEach(PageMenuItem.sections, id: \.self) { section in
                Section {
                    ForEach(section.items + section.more) { item in
                        Toggle(isOn: Binding {
                            !PageMenuItem.hidden(stored).contains(item)
                        } set: { isOn in
                            var hidden = PageMenuItem.hidden(stored)
                            if isOn { hidden.remove(item) } else { hidden.insert(item) }
                            stored = PageMenuItem.store(hidden: hidden)
                        }) {
                            Label(item.title, systemImage: item.symbol)
                        }
                    }
                } header: {
                    Text(section.title)
                } footer: {
                    if let more = section.moreTitle, !section.more.isEmpty {
                        Text("\(section.items.map(\.title).formatted()) show at the top of the menu. The rest open from \(more).")
                    }
                }
            }
            Section {
                Button("Show All") { stored = "" }.disabled(stored.isEmpty)
            } footer: {
                Text("Settings always shows.")
            }
        }
    }
}

private struct WebsiteSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.browserWindow) private var window
    @AppStorage(BrowserTab.darkPagesKey) private var darkPages = BrowserTab.darkPagesDefault
    @AppStorage(BrowserTab.zoomFoldedKey) private var foldedZoom = 1.0
    @AppStorage(BrowserTab.zoomOpenKey) private var openZoom = 1.0
    @AppStorage(BrowserWebView.bounceKey) private var bounces = true

    var body: some View {
        Form {
            Section {
                choice("Dark Pages", $darkPages, BrowserTab.darkPagesChoices)
            } footer: {
                Text("Turns bright pages dark as they load, on all websites.")
            }
            Section {
                zoom(ToolbarLayout.compact.title(folds: window.folds), $foldedZoom)
                zoom(ToolbarLayout.wide.title(folds: window.folds), $openZoom)
            } header: {
                Text("Page Zoom")
            } footer: {
                Text("These apply to all websites. Website Settings in the page menu changes one site.")
            }
            Section {
                Toggle("Scroll Bounce", isOn: $bounces)
            }
            if !browser.siteSettings.isEmpty {
                Section {
                    ForEach(browser.siteSettings.keys.sorted(), id: \.self) { host in
                        LabeledContent(host, value: Self.summary(of: browser.siteSettings[host]))
                    }
                    .onDelete { offsets in
                        offsets.map { browser.siteSettings.keys.sorted()[$0] }.forEach(browser.forgetSite)
                    }
                } header: {
                    Text("Websites")
                } footer: {
                    Text("Change a site's settings from the page menu while you are on it.")
                }
            }
        }
    }

    private static func summary(of site: SiteSettings?) -> String {
        [site?.zoom.map { $0.formatted(.percent) }, site?.darkPage.map { $0 ? "Dark" : "Not dark" },
         site?.desktop == true ? "Desktop" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private func zoom(_ title: String, _ selection: Binding<Double>) -> some View {
        Picker(title, selection: selection) {
            ForEach(BrowserTab.zoomSteps, id: \.self) { Text($0.formatted(.percent)).tag($0) }
        }
    }
}

private struct FeatureSettings: View {
    @EnvironmentObject private var browser: BrowserStore
    @AppStorage(BrowserWebView.linkPreviewsKey) private var linkPreviews = true
    @AppStorage(BrowserTab.previewSettingKey) private var tabPreviews = true
    @AppStorage(BrowserRootView.startPageAfterKey) private var startPageAfter = 0
    @AppStorage(BrowserTab.translateIntoKey) private var translateInto = ""
    @State private var languages: [String] = []

    var body: some View {
        Form {
            Section {
                Toggle("Link Previews", isOn: $linkPreviews)
                Toggle("Tab Previews", isOn: $tabPreviews)
            }
            Section {
                Picker("Open Start Page After", selection: $startPageAfter) {
                    Text("Never").tag(0)
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) Minutes").tag($0) }
                }
            } footer: {
                Text("Away for that long, Xenon comes back on a start page.")
            }
            Section {
                Picker("Translate Pages Into", selection: $translateInto) {
                    Text("Device Language").tag("")
                    ForEach(languages, id: \.self) {
                        Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0)
                    }
                }
            }
        }
        .onChange(of: tabPreviews) { _, enabled in
            if !enabled { browser.tabs.forEach { $0.clearPagePreview() } }
        }
        .task {
            let supported = await Self.translationLanguages()
            // A stored choice stays in the list even where the system no longer offers it.
            languages = Set(supported + (translateInto.isEmpty ? [] : [translateInto])).sorted()
        }
    }

    /// Off the main actor, where the system's language list is made.
    nonisolated private static func translationLanguages() async -> [String] {
        await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
    }
}

extension AppIconCatalog {
    /// The app icon catalog bundled from `XenonApp/Resources/AppIcons.json`.
    static let bundled: Self = {
        guard let file = Bundle.main.url(forResource: "AppIcons", withExtension: "json"),
              let data = try? Data(contentsOf: file),
              let decoded = try? decode(from: data) else {
            return AppIconCatalog(categories: [
                AppIconCategory(id: "default", title: "Default", icons: [
                    AppIconEntry(id: "AppIcon", title: "Xenon", primary: true),
                ]),
            ])
        }
        return decoded
    }()
}

private struct AppIconSettings: View {
    @State private var catalog = AppIconCatalog(categories: [])
    @State private var selectedID: String?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            ForEach(catalog.available(toSupporter: SupportStore.shared.active).nonEmptyCategories) { category in
                Section(category.title) {
                    ForEach(category.icons) { icon in
                        let isSelected = selectedID == icon.id
                        Button {
                            choose(icon)
                        } label: {
                            HStack(spacing: 14) {
                                Image(icon.previewAsset)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 52, height: 52)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(icon.title)
                                        .foregroundStyle(.primary)
                                    if let subtitle = icon.subtitle {
                                        Text(subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .fontWeight(.semibold)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!UIApplication.shared.supportsAlternateIcons)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .task {
            catalog = await Task.detached { AppIconCatalog.bundled }.value
            syncSelection()
        }
        .onChange(of: SupportStore.shared.iconName) { syncSelection() }
    }

    private func syncSelection() {
        selectedID = catalog.selectedIcon(for: UIApplication.shared.alternateIconName)?.id
    }

    private func choose(_ icon: AppIconEntry) {
        guard selectedID != icon.id else { return }
        errorMessage = nil
        Task {
            do {
                try await SupportStore.shared.choose(icon, from: catalog)
                syncSelection()
            } catch {
                errorMessage = error.localizedDescription
                syncSelection()
            }
        }
    }
}

private struct AboutSettings: View {
    /// Opens what changed in this version, in a tab behind Settings.
    let showNotes: () -> Void
    /// Dismisses Settings and opens the full-screen feedback composer.
    let sendFeedback: (() -> Void)?
    #if XENON_DEV
    @State private var copiedDiag = false
    @State private var diagCount = DiagnosticLog.count
    #endif

    var body: some View {
        Form {
            Section {
                LabeledContent("Engine", value: "Apple WebKit")
                LabeledContent("Version", value: BrowserStore.version)
                Button(action: showNotes) { Label("What’s New", systemImage: "sparkles") }
                if let sendFeedback {
                    Button(action: sendFeedback) { Label("Send Feedback", systemImage: "exclamationmark.bubble") }
                }
                Link(destination: XenonFeedbackStore.repositoryURL) {
                    Label {
                        Text("Xenon Browser source code")
                    } icon: {
                        Image("GitHubMark").resizable().scaledToFit().frame(width: 20, height: 20)
                    }
                }
                // The licence asks an app for a plain way to its notices; this row is it.
                NavigationLink("License") { LicenseText().settingsPage("License") }
            }
            #if XENON_DEV
            Section("Dev Diagnostics") {
                Button {
                    UIPasteboard.general.string = DiagnosticLog.text
                    diagCount = DiagnosticLog.count
                    copiedDiag = true
                } label: {
                    Label(copiedDiag ? "Copied Diagnostic Log (\(diagCount))" : "Copy Diagnostic Log (\(diagCount))",
                          systemImage: copiedDiag ? "checkmark" : "doc.on.doc")
                }
                Button("Clear Diagnostic Log", role: .destructive) {
                    DiagnosticLog.clear()
                    diagCount = DiagnosticLog.count
                    copiedDiag = false
                }
                .disabled(diagCount == 0)
            }
            #endif
        }
        #if XENON_DEV
        .onAppear { diagCount = DiagnosticLog.count }
        #endif
    }
}

/// The notices the licence asks an app to show (who holds the copyright, that there is no warranty, that it may
/// be passed on), then the repository's own `LICENSE`, bundled as it is and shown a paragraph at a time.
private struct LicenseText: View {
    /// The file wraps its lines for a terminal; each paragraph is joined so it wraps to the screen instead.
    @State private var notices: [(heading: Bool, text: String)] = []

    nonisolated private static func licenses() -> [(heading: Bool, text: String)] {
        let files = [("Dark Reader", "DarkReader"), ("Xenon Browser", nil)]
        return files.flatMap { name, folder -> [(Bool, String)] in
            guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil, subdirectory: folder),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            let paragraphs = text.components(separatedBy: "\n\n")
                .map { $0.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }
                .filter { !$0.isEmpty }
            return paragraphs.isEmpty ? [] : [(true, name)] + paragraphs.map { (false, $0) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("© 2026 Xenon Browser contributors. Based on helium-ios by exlon360. Free software you may share and change under the GNU General Public License v3, with no warranty.")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Text("Ad and tracker blocking uses EasyList and EasyPrivacy by The EasyList authors (easylist.to), under the GNU General Public License v3 or later, or Creative Commons Attribution-ShareAlike 3.0 or later.")
                    .padding(.bottom, 8)
                ForEach(notices.indices, id: \.self) { index in
                    let notice = notices[index]
                    if notice.heading {
                        Text(notice.text).font(.headline).foregroundStyle(.primary)
                    } else {
                        Text(notice.text)
                    }
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .padding()
            .task { notices = await Task.detached { Self.licenses() }.value }
        }
    }
}

private struct SupportSettings: View {
    @Environment(\.purchase) private var purchase
    @State private var managing = false
    private let store = SupportStore.shared

    var body: some View {
        Form {
            if store.active || !store.plans.isEmpty {
                Section {
                    if store.active {
                        Label("You’re a Xenon Supporter", systemImage: "heart.fill")
                            .foregroundStyle(.tint)
                    }
                    Text("Supporters get extra app icons, browser themes and start page backgrounds. Browsing stays free.")
                    if !store.active {
                        ForEach(store.plans) { product in
                            offer(product, title: product.subscription?.subscriptionPeriod.unit == .year ? "Yearly" : "Monthly")
                        }
                    }
                } header: {
                    Text("Xenon Supporter")
                } footer: {
                    if !store.active {
                        Text("Renews automatically at the displayed price until canceled. Manage or cancel in your Apple Account at least 24 hours before renewal.")
                    }
                }
            }
            if !store.tips.isEmpty {
                Section {
                    ForEach(store.tips) { product in
                        offer(product, title: "Tip")
                    }
                } header: {
                    Text("One-Time Tip")
                } footer: {
                    Text("Tips don’t renew or unlock extras. You can tip again anytime.")
                }
            }
            if store.loading {
                ProgressView("Checking availability…")
            } else if store.plans.isEmpty && store.tips.isEmpty {
                Label("Purchases are unavailable right now.", systemImage: "cart")
            }
            Section {
                Button {
                    Task {
                        do { try await store.restore() }
                        catch { store.message = error.localizedDescription }
                    }
                } label: {
                    Label("Restore Purchases", systemImage: "arrow.clockwise")
                }
                .disabled(store.busy)
                Button { managing = true } label: {
                    Label("Manage Subscriptions", systemImage: "person.crop.circle")
                }
            }
            Section {
                Link("Privacy Policy", destination: URL(string: "https://xenonbrowser.com/privacy")!)
                Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
            }
        }
        .alert("Support Xenon", isPresented: Binding(
            get: { store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
        .manageSubscriptionsSheet(isPresented: $managing)
        .task { await store.load() }
    }

    private func offer(_ product: Product, title: String) -> some View {
        Button {
            Task { await store.purchase(product) { try await purchase($0) } }
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(product.displayPrice).fontWeight(.semibold)
            }
        }
        .disabled(store.busy)
    }
}
