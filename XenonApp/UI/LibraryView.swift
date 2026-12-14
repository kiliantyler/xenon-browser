import QuickLook
import SwiftUI
import XenonCore

private extension EnvironmentValues {
    /// The system maps bottom-bar items to the lower end of the vertical rail.
    var bottomLibraryRail: Bool {
        if #available(iOS 27.1, *) {
            return toolbarVerticalEdge != nil
        }
        return false
    }
}

private extension ToolbarContent {
    /// Prefer the system rail for sheet actions when the display has one. Leave the title horizontal.
    @ToolbarContentBuilder func libraryRail(_ enabled: Bool) -> some ToolbarContent {
        if #available(iOS 27.1, *), enabled {
            self.axisBehavior(.verticalPreferred)
        } else {
            self
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.browserTheme) private var theme
    @Environment(\.browserAnimation) private var motion
    @State var selection: BrowserSheet
    /// Recently Closed can open from an empty overview. Other lists keep their presenting tab.
    var tab: BrowserTab?
    var didRecover: () -> Void = {}

    var body: some View {
        NavigationStack {
            LibraryList(kind: selection, tab: tab, selection: $selection, finish: { dismiss() }, recovered: {
                dismiss()
                didRecover()
            }) { url in
                if let tab, browser.tabs.contains(where: { $0 === tab }) { browser.navigate(url.absoluteString, in: tab) }
                dismiss()
            }
            .skySheet(selection.libraryTitle, theme: theme, skyHeight: selection == .recentlyClosed ? 129 : 176)
            .animation(motion, value: selection)
            .navigationTitle(selection.libraryTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

extension View {
    func pageActions(_ title: String, _ url: URL, tab: BrowserTab?, bookmark: Bookmark? = nil, finish: @escaping () -> Void = {}) -> some View {
        modifier(PageActions(title: title, url: url, tab: tab, bookmark: bookmark, finish: finish))
    }

    func favoriteActions(_ favorite: QuickLink, tab: BrowserTab?, finish: @escaping () -> Void = {}) -> some View {
        modifier(PageActions(title: favorite.title, url: AddressResolver.resolve(favorite.address),
                             tab: tab, favorite: favorite, finish: finish))
    }
}

/// A tile and its library row act on the same saved identity and the presenting pane.
private struct PageActions: ViewModifier {
    @EnvironmentObject private var browser: BrowserStore
    let title: String
    let url: URL?
    let tab: BrowserTab?
    var favorite: QuickLink?
    var bookmark: Bookmark?
    var reading: Bookmark?
    let finish: () -> Void
    @State private var editing = false

    @ViewBuilder func body(content: Content) -> some View {
        let row = content.contextMenu {
            if let url {
                Button("Open in New Tab", systemImage: "plus.square.on.square") {
                    browser.newTab(isPrivate: tab?.isPrivate ?? false, url: url)
                    finish()
                }
                Button("Copy Link", systemImage: "doc.on.doc") { UIPasteboard.general.url = url }
                ShareLink(item: url)
                Divider()
                if favorite == nil {
                    let saved = browser.isFavorite(url)
                    Button(saved ? "Remove from Favorites" : "Add to Favorites",
                           systemImage: saved ? "star.slash" : "star") { browser.toggleFavorite(title, url) }
                }
                if !browser.isBookmarked(url) {
                    Button("Add Bookmark", systemImage: "bookmark") { browser.toggleBookmark(title, url) }
                }
                if !browser.isInReadingList(url) {
                    Button("Add to Reading List", systemImage: "eyeglasses") { browser.toggleReadingList(title, url) }
                }
            }
            if let reading {
                let read = reading.readAt != nil
                Button(read ? "Mark Unread" : "Mark Read", systemImage: read ? "circle" : "checkmark.circle") {
                    browser.markRead(reading, read: !read)
                }
                if reading.offlineCopy != nil {
                    Button("Remove Offline Copy", systemImage: "minus.circle") { browser.removeCopy(reading) }
                } else {
                    Button(browser.failedArticles.contains(reading.id) ? "Retry Offline Save" : "Save Offline",
                           systemImage: "arrow.down.circle") { Task { await browser.saveOffline(reading) } }
                        .disabled(browser.savingArticles.contains(reading.id))
                }
                Button("Remove from Reading List", systemImage: "trash", role: .destructive) {
                    browser.removeReading(reading)
                }
            }
            if let bookmark {
                Button("Edit Bookmark", systemImage: "pencil") { editing = true }
                Button("Remove Bookmark", systemImage: "bookmark.slash", role: .destructive) {
                    browser.removeBookmark(bookmark)
                }
            }
            if let favorite {
                Button("Edit Favorite", systemImage: "pencil") { editing = true }
                moves(favorite)
                Button("Remove from Favorites", systemImage: "star.slash", role: .destructive) {
                    browser.removeShortcut(favorite)
                }
            }
        }
        if let favorite {
            row
                .accessibilityActions { moves(favorite) }
                .sheet(isPresented: $editing) {
                    if let tab { FavoriteEditor(favorite: favorite, tab: tab) }
                }
        } else if let bookmark {
            row.sheet(isPresented: $editing) {
                FavoriteEditor(favorite: QuickLink(id: bookmark.id, title: bookmark.title,
                                                   address: bookmark.url.absoluteString), bookmark: bookmark, tab: tab)
            }
        } else {
            row
        }
    }

    private func position(_ item: QuickLink) -> Int? { browser.shortcuts.firstIndex { $0.id == item.id } }

    @ViewBuilder private func moves(_ item: QuickLink) -> some View {
        if let index = position(item) {
            if index > 0 {
                Button("Move Earlier", systemImage: "arrow.up") { browser.moveFavorite(item.id, to: index - 1) }
            }
            if index + 1 < browser.shortcuts.count {
                Button("Move Later", systemImage: "arrow.down") { browser.moveFavorite(item.id, to: index + 1) }
            }
        }
    }
}

/// Both the start card and the list row read the copy without starting a navigation.
struct ReadingLink<Content: View>: View {
    @EnvironmentObject private var browser: BrowserStore
    let page: Bookmark
    let tab: BrowserTab?
    var finish: () -> Void = {}
    let open: (URL) -> Void
    @ViewBuilder let content: (@escaping () -> Void) -> Content
    @State private var showing = false
    @State private var article: String?

    var body: some View {
        content {
            if page.offlineCopy == nil { open(page.url) }
            else { showing = true }
        }
        .modifier(PageActions(title: page.title, url: page.url, tab: tab, reading: page, finish: finish))
        .sheet(isPresented: $showing) {
            NavigationStack {
                ScrollView {
                    if let article {
                        Text(article).font(.body).lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth: 640, alignment: .leading).padding()
                    } else { ProgressView() }
                }
                .frame(maxWidth: .infinity)
                .settingsPage(page.title)
                .toolbar {
                    BrowserControl(title: "Close offline article", symbol: "xmark") { showing = false }
                }
                .task {
                    article = await browser.offlineText(page)
                    if article == nil { showing = false }
                }
            }
        }
    }
}

private struct HistoryRange: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State var start: Date
    @State var end: Date
    @State private var all = false
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
                DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
                Button("Clear Selected Dates", role: .destructive) { all = false; confirming = true }
                Button("Clear All History", role: .destructive) { all = true; confirming = true }
            }
            .settingsPage("Clear history")
            .toolbar { BrowserControl(title: "Cancel", symbol: "xmark") { dismiss() } }
            .confirmationDialog(all ? "Clear all browsing history?" :
                "Clear visits from \(start.formatted(date: .abbreviated, time: .omitted)) through \(end.formatted(date: .abbreviated, time: .omitted))?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Confirm Clear", role: .destructive) {
                    if all { browser.clearHistory() }
                    else if let upper = Calendar.current.dateInterval(of: .day, for: end)?.end {
                        browser.clearHistory(in: Calendar.current.startOfDay(for: start)..<upper)
                    }
                    dismiss()
                }
            }
        }.presentationDetents([.medium, .large])
    }
}

struct LibraryList: View {
    @EnvironmentObject private var browser: BrowserStore
    let kind: BrowserSheet
    @Environment(\.browserTheme) private var theme
    var tab: BrowserTab?
    @Environment(\.bottomLibraryRail) private var bottomRail
    var selection: Binding<BrowserSheet>?
    private var embedded: Bool { selection != nil }
    var finish: () -> Void = {}
    var recovered: () -> Void = {}
    let open: (URL) -> Void
    @State private var sorting = false
    @State private var clearing = false
    @State private var confirmsClear = false
    @State private var read: Bool?
    @State private var filtering = false
    @State private var query = ""
    @FocusState private var filterFocused: Bool
    @State private var filterSelection: TextSelection?
    @Environment(\.browserAnimation) private var motion
    @State private var folder: Bookmark.Path = []
    @State private var renaming: Bookmark.Path?
    @State private var folderName = ""
    @State private var naming = false

    private var trimmed: String { folderName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var children: [Bookmark.Path] {
        browser.folders.filter { $0.dropLast().elementsEqual(folder) }
    }

    @ViewBuilder private var folderRows: some View {
        if !folder.isEmpty {
            LibraryRow(title: Text(folder.map(\.label).joined(separator: " › ")), symbol: "arrow.up.left") {
                folder.removeLast()
            }.accessibilityHint("Go up one folder")
        }
        if query.isEmpty {
            ForEach(children, id: \.self) { child in
                LibraryRow(title: Text(child.last?.label ?? ""), symbol: "folder") { folder = child }
                    .contextMenu {
                        Button("Rename Folder", systemImage: "pencil") {
                            renaming = child
                            folderName = child.last?.name ?? ""
                            naming = true
                        }
                    }
            }
        }
    }

    private func matches(_ title: String, _ address: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || address.localizedStandardContains(query)
    }

    @ViewBuilder private var historyRows: some View {
        let calendar = Calendar.current
        let visits = browser.history.filter { matches($0.title, $0.url.absoluteString) }.flatMap { visit in
            visit.days.keys.map { date in
                var row = visit
                row.lastVisitedAt = date
                return row
            }
        }
        let groups = Dictionary(grouping: visits) { calendar.startOfDay(for: $0.lastVisitedAt) }
        ForEach(groups.keys.sorted(by: >), id: \.self) { date in
            Section(date.formatted(date: .long, time: .omitted)) {
                ForEach(groups[date, default: []].sorted { $0.lastVisitedAt > $1.lastVisitedAt }) { visit in
                    let time = visit.lastVisitedAt.formatted(date: .omitted, time: .shortened)
                    LibraryRow(title: visit.title, url: visit.url, detail: "\(visit.url.host ?? "") · \(time)", open: open)
                        .pageActions(visit.title, visit.url, tab: tab, finish: finish)
                        .swipeActions {
                            delete {
                                if let day = calendar.dateInterval(of: .day, for: date) {
                                    browser.clearHistory(in: day.start..<day.end, only: visit.id)
                                }
                            }
                        }
                }
            }
        }
        if visits.isEmpty { empty("No history", "clock.fill") }
    }

    private func status(_ page: Bookmark) -> String {
        if browser.savingArticles.contains(page.id) { return "Saving…" }
        if browser.failedArticles.contains(page.id) { return "Save failed · Hold to retry" }
        return page.offlineCopy == nil ? "Online only" : "Available offline"
    }

    @ViewBuilder private var readingRows: some View {
        let pages = browser.readingList.filter {
            (read == nil || read == ($0.readAt != nil)) && matches($0.title, $0.url.absoluteString)
        }
        ForEach(pages) { page in
            ReadingLink(page: page, tab: tab, finish: finish, open: open) { action in
                let state = page.readAt == nil ? "Unread" : "Read"
                LibraryRow(title: Text(page.title), detail: page.url.host ?? page.url.absoluteString,
                           symbol: page.offlineCopy == nil ? "eyeglasses" : "arrow.down.circle.fill",
                           url: page.url, status: "\(state) · \(status(page))", action: action)
            }
            .swipeActions { delete { browser.removeReading(page) } }
        }
        if pages.isEmpty { empty(read == nil ? "No reading list" : "No matching articles", "eyeglasses") }
    }

    var body: some View {
        GeometryReader { space in
            // On a sideways cover the keyboard may leave room for just the field and a result.
            // Keep the same field mounted when rotating so it doesn't lose the insertion point.
            let compact = space.size.height < 180
            VStack(spacing: 0) {
                if let selection, kind != .recentlyClosed, !filtering || !compact {
                    libraryPicker(selection)
                }
                pages
                    .id(kind)
                    .transition(.opacity)
                    .safeAreaInset(edge: .bottom) { LibraryNotice() }
                if filtering {
                    filterEditor(compact: compact)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                        .layoutPriority(1)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(motion, value: filtering)
            .animation(motion, value: sorting)
            .animation(motion, value: folder)
        }
        .sheet(isPresented: $clearing) {
            let latest = browser.history.first?.lastVisitedAt ?? Date()
            HistoryRange(start: latest, end: latest)
        }
        .alert(renaming == nil ? "New Folder" : "Rename Folder", isPresented: $naming) {
            TextField("Folder name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { browser.saveFolder(trimmed, under: folder, replacing: renaming) }
                .disabled(trimmed.isEmpty || children.contains(folder + [Bookmark.Folder(trimmed)]))
        }
        .confirmationDialog("Clear all recently closed tabs?",
                            isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear All", role: .destructive, action: browser.clearClosed)
        }
        .toolbar { actions.libraryRail(embedded) }
    }

    private func libraryPicker(_ selection: Binding<BrowserSheet>) -> some View {
        Picker("Library", selection: selection) {
            Image(systemName: "star").accessibilityLabel("Favorites").tag(BrowserSheet.favorites)
            Image(systemName: "book").accessibilityLabel("Bookmarks").tag(BrowserSheet.bookmarks)
            Image(systemName: "eyeglasses").accessibilityLabel("Reading List").tag(BrowserSheet.reading)
            Image(systemName: "clock").accessibilityLabel("History").tag(BrowserSheet.history)
        }
        .pickerStyle(.segmented)
        .padding(4)
        .background {
            Capsule().fill(theme.panel)
        }
        // The rail already contributes its safe area. Match the list on both sides.
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var pages: some View {
        List {
            Group {
                rows
            }
            .listRowBackground(theme.panel)
        }
        .environment(\.libraryTint, kind.libraryTint)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(sorting ? .active : .inactive))
        .onChange(of: kind) { sorting = false }
        .onReceive(browser.profile.folderRenamed) { renamed in
            folder = renamed(folder)
            renaming = renaming.map(renamed)
        }
        .safeAreaInset(edge: .top) {
            if !filtering && (!query.isEmpty || (read != nil && kind == .reading)) {
                HStack {
                    if !query.isEmpty { chip(query) { query = "" } }
                    if let read, kind == .reading { chip(read ? "Read" : "Unread") { self.read = nil } }
                    Spacer()
                }.padding(.horizontal)
            }
        }
    }

    @ViewBuilder private var rows: some View {
        switch kind {
        case .recentlyClosed:
            let entries = browser.recentlyClosed
            ForEach(entries) { entry in
                let row = LibraryRow(title: Text(entry.title), detail: entry.url?.host ?? entry.url?.absoluteString,
                                     symbol: "arrow.uturn.backward", url: entry.url) {
                    browser.reopen(entry)
                    recovered()
                }
                if let url = entry.url, let tab {
                    row.pageActions(entry.title, url, tab: tab, finish: finish)
                } else { row }
            }
            .onDelete { offsets in browser.removeClosed(Set(offsets.map { entries[$0].id })) }
            if entries.isEmpty { empty("No recently closed tabs", "arrow.uturn.backward.circle.fill") }
        case .history: historyRows
        case .reading: readingRows
        case .favorites:
            let favorites = browser.shortcuts.filter { matches($0.title, $0.address) }
            ForEach(favorites) { item in
                if let url = AddressResolver.resolve(item.address) {
                    LibraryRow(title: item.title, url: url, symbol: "star", favorite: item, open: open)
                        .favoriteActions(item, tab: tab, finish: finish)
                        .swipeActions { delete { browser.removeShortcut(item) } }
                        .moveDisabled(!sorting)
                }
            }
            .onMove { [favorites] offsets, destination in
                guard let source = offsets.first else { return }
                let target = destination > source ? destination - 1 : destination
                guard favorites.indices.contains(target),
                      let index = browser.shortcuts.firstIndex(where: { $0.id == favorites[target].id }) else { return }
                browser.moveFavorite(favorites[source].id, to: index)
            }
            if favorites.isEmpty { empty("No favorites", "star.fill") }
        default:
            folderRows
            let pages = browser.bookmarks.filter {
                (query.isEmpty ? $0.path == folder : $0.path.starts(with: folder)) &&
                    matches($0.title, $0.url.absoluteString)
            }
            ForEach(pages) { page in
                LibraryRow(title: page.title, url: page.url, open: open)
                    .pageActions(page.title, page.url, tab: tab, bookmark: page, finish: finish)
                    .swipeActions { delete { browser.removeBookmark(page) } }
            }
            if pages.isEmpty, !query.isEmpty || children.isEmpty { empty("No bookmarks", "bookmark.fill") }
        }
    }

    @ToolbarContentBuilder private var actions: some ToolbarContent {
        let placement: ToolbarItemPlacement = embedded && bottomRail ? .bottomBar : .primaryAction
        if kind == .favorites && (sorting || browser.shortcuts.count > 1) {
            ToolbarItem(placement: placement) {
                BrowserControl(title: sorting ? "Done Reordering" : "Reorder Favorites",
                               symbol: sorting ? "checkmark" : "arrow.up.arrow.down") { sorting.toggle() }
            }
        }
        if kind == .history && !browser.history.isEmpty {
            ToolbarItem(placement: placement) {
                BrowserControl(title: "Clear history", symbol: "trash") { clearing = true }
            }
        }
        if kind == .bookmarks && folder.count < 64 {
            ToolbarItem(placement: placement) {
                BrowserControl(title: "New Folder", symbol: "folder.badge.plus") {
                    folderName = ""
                    renaming = nil
                    naming = true
                }
            }
        }
        if kind == .recentlyClosed {
            if !browser.recentlyClosed.isEmpty {
                ToolbarItem(placement: placement) {
                    BrowserControl(title: "Clear All", symbol: "trash") { confirmsClear = true }
                }
            }
        } else {
            ToolbarItem(placement: placement) {
                BrowserControl(title: "Filter", symbol: "line.3.horizontal.decrease.circle") {
                    filtering.toggle()
                }
            }
        }
        if embedded {
            ToolbarItem(placement: bottomRail ? .bottomBar : .confirmationAction) {
                BrowserControl(title: "Close", symbol: "xmark", action: finish)
            }
        }
    }

    private var readingStatus: some View {
        Picker("Reading status", selection: $read) {
            Text("All").tag(nil as Bool?)
            Text("Unread").tag(false as Bool?)
            Text("Read").tag(true as Bool?)
        }
    }

    private func filterEditor(compact: Bool) -> some View {
        let ink = theme.ink
        return VStack(spacing: 8) {
            if kind == .reading && !compact {
                readingStatus.pickerStyle(.segmented)
            }
            HStack(spacing: 6) {
                if kind == .reading && compact {
                    readingStatus.pickerStyle(.menu).labelsHidden().tint(ink)
                }
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ink.opacity(0.72))
                        .accessibilityHidden(true)
                    TextField("Title or address", text: $query, selection: $filterSelection,
                              prompt: Text("Title or address").foregroundColor(ink.opacity(0.70)))
                        .textFieldStyle(.plain)
                        .focused($filterFocused)
                        .task {
                            // Let the toolbar finish its tap and the field join the sheet before
                            // requesting the keyboard. Focus during insertion can leave it offscreen.
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            filterFocused = true
                        }
                        .task(id: filterFocused) {
                            // Becoming first responder places the caret at the end. Select only
                            // once that has happened, and never overwrite an edit made meanwhile.
                            guard filterFocused, !query.isEmpty else { return }
                            let original = query
                            await Task.yield()
                            guard !Task.isCancelled, filterFocused, query == original else { return }
                            filterSelection = TextSelection(range: query.startIndex..<query.endIndex)
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { filtering = false }
                    if !query.isEmpty {
                        BrowserControl(title: "Clear search", symbol: "xmark.circle.fill") { query = "" }
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, query.isEmpty ? 14 : 0)
                .frame(minHeight: 46)
                .foregroundStyle(ink)
                .background(theme.panel,
                            in: Capsule())
                .overlay(Capsule().stroke(ink.opacity(0.12), lineWidth: 0.5))

                BrowserControl(title: "Close filter", symbol: "xmark.circle") { filtering = false }
                    .imageScale(.large)
            }
        }
        .padding(8)
        .frame(maxWidth: 500)
        .foregroundStyle(.primary)
        .floatingBrowserControl(in: RoundedRectangle(cornerRadius: kind == .reading && !compact ? 26 : 32))
    }

    private func delete(_ action: @escaping () -> Void) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive, action: action)
    }

    private func chip(_ text: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) { Label(text, systemImage: "xmark.circle.fill").lineLimit(1).labelStyle(.titleAndIcon) }
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
            .accessibilityLabel("Remove filter \(text)").help("Remove filter")
    }

    @ViewBuilder private func empty(_ title: String, _ symbol: String) -> some View {
        if query.isEmpty {
            ContentUnavailableView {
                EmptyScene(symbol: symbol)
                Text(title).font(.title2.bold()).foregroundStyle(theme.ink)
            }
            .listRowBackground(Color.clear)
        } else { ContentUnavailableView.search(text: query) }
    }
}

extension EnvironmentValues {
    @Entry var libraryTint: Color? = nil
}

extension BrowserSheet {
    var libraryTint: Color {
        switch self {
        case .recentlyClosed: StartSection.recentlyClosed.tint
        case .favorites: StartSection.favorites.tint
        case .reading: StartSection.readingList.tint
        case .history: StartSection.recent.tint
        default: StartSection.bookmarks.tint
        }
    }

    var libraryTitle: String {
        switch self {
        case .recentlyClosed: "Recently Closed"
        case .favorites: "Favorites"
        case .reading: "Reading List"
        case .history: "History"
        default: "Bookmarks"
        }
    }
}

/// One transfer has the same name, progress and controls over the page and in Downloads.
private struct TransferRow: View {
    @ObservedObject var downloads: DownloadStore
    let item: DownloadStore.Transfer

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if let error = item.failure {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    if item.download != nil {
                        Text("Keep Xenon open to finish").font(.caption).foregroundStyle(.secondary)
                    }
                    if let progress = item.progress {
                        ProgressView(progress)
                            .progressViewStyle(TransferProgress())
                            .accessibilityLabel(item.name)
                    }
                }
            }
            if item.failure != nil, item.retryRequest != nil {
                BrowserControl(title: "Retry \(item.name)", symbol: "arrow.clockwise") { downloads.retry(item) }
            }
            if !item.finishing {
                BrowserControl(title: item.failure == nil ? "Cancel \(item.name)" : "Dismiss \(item.name)",
                               symbol: "xmark") { downloads.cancel(item) }
            }
        }
    }
}

private struct TransferProgress: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ProgressView(value: configuration.fractionCompleted).progressViewStyle(.linear)
            configuration.currentValueLabel?.font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DownloadNotice: View {
    @ObservedObject var downloads: DownloadStore
    @Environment(\.browserAnimation) private var motion
    let show: () -> Void

    var body: some View {
        ZStack { notice }
            .animation(motion, value: downloads.completed)
            .animation(motion, value: downloads.transfers.last?.id)
    }

    @ViewBuilder private var notice: some View {
        if let completed = downloads.completed {
            toolNotice {
                Text(completed.lastPathComponent).lineLimit(1).truncationMode(.middle)
                BrowserControl(title: "Show Downloads", symbol: "checkmark.circle.fill") {
                    downloads.completed = nil
                    show()
                }
                BrowserControl(title: "Dismiss", symbol: "xmark") { downloads.completed = nil }
            }
            .task(id: completed) {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                if downloads.completed == completed { downloads.completed = nil }
            }
        } else if let item = downloads.transfers.last {
            toolNotice {
                BrowserControl(title: "Show Downloads", symbol: "arrow.down.circle") { show() }
                TransferRow(downloads: downloads, item: item)
            }
        }
    }
}

/// Downloads in flight and the files already saved. A file opens in a preview and can be shared from it.
struct DownloadsList: View {
    @EnvironmentObject private var browser: BrowserStore
    @State private var previewed: URL?

    var body: some View {
        DownloadRows(downloads: browser.downloads, previewed: $previewed)
            .quickLookPreview($previewed)
    }

    private struct DownloadRows: View {
        @ObservedObject var downloads: DownloadStore
        @Binding var previewed: URL?

        var body: some View {
            Form {
                ForEach(downloads.transfers) { item in
                    TransferRow(downloads: downloads, item: item).listRowSeparator(.hidden)
                }
                ForEach(downloads.files, id: \.self) { file in
                    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    LibraryRow(title: file.lastPathComponent, url: file,
                               detail: Int64(size).formatted(.byteCount(style: .file)), symbol: "doc") {
                        previewed = $0
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { Task { await downloads.delete(file) } }
                        ShareLink(item: file)
                    }
                }
            }
            .overlay {
                if downloads.transfers.isEmpty, downloads.files.isEmpty {
                    ContentUnavailableView {
                        EmptyScene(symbol: "tray.and.arrow.down.fill")
                        Text("No downloads").font(.title2.bold())
                    } description: {
                        Text("Files you download are kept here and in Files.")
                    }
                }
            }
            .task { await downloads.refresh() }
        }
    }
}

/// A row that opens something: a symbol, a title and a quieter line under it. The library's lists, the start page
/// and the address suggestions all show it.
struct LibraryRow: View {
    @Environment(\.browserTheme) private var theme
    @Environment(\.libraryTint) private var tint
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 58
    private var site: String?
    private var favorite: QuickLink?
    private var status: String?
    private var accessory: String?
    private var accessoryTitle: String?
    private var suggestion = false
    let title: Text
    var detail: String?
    var symbol = "globe"
    let action: () -> Void

    init(title: Text, detail: String? = nil, symbol: String, url: URL? = nil, status: String? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.site = url.flatMap(AddressSuggestions.site)
        self.status = status
        self.action = action
    }

    /// A page, with its host under the title unless another line is given.
    init(title: String, url: URL, detail: String? = nil, symbol: String = "globe",
         favorite: QuickLink? = nil, accessory: String? = nil, accessoryTitle: String? = nil,
         suggestion: Bool = false, open: @escaping (URL) -> Void) {
        self.init(title: Text(title), detail: detail ?? url.host ?? url.absoluteString, symbol: symbol, url: url) { open(url) }
        self.favorite = favorite
        self.accessory = accessory
        self.accessoryTitle = accessoryTitle
        self.suggestion = suggestion
    }

    var body: some View {
        Button(action: action) {
            Group {
                if tint != nil || suggestion {
                    HStack(spacing: suggestion ? 12 : 14) {
                        artwork(tint ?? theme.tint)
                        VStack(alignment: .leading, spacing: 3) {
                            title.font((suggestion ? Font.callout : .body).weight(.semibold))
                                .kerning(suggestion ? -0.3 : 0)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            if let detail {
                                Text(detail).font(.subheadline).foregroundStyle(tintForDetail)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                            }
                            if let status {
                                Text(status).font(.footnote.weight(.medium)).foregroundStyle(tintForDetail)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let accessory {
                            Group {
                                if let accessoryTitle {
                                    ViewThatFits(in: .horizontal) {
                                        Label(accessoryTitle, systemImage: accessory)
                                            .labelStyle(.titleAndIcon).fixedSize()
                                        Image(systemName: accessory)
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 11).padding(.vertical, 8)
                                    .background(theme.tint.opacity(0.14), in: Capsule())
                                } else {
                                    Image(systemName: accessory)
                                }
                            }
                            .layoutPriority(typeSize.isAccessibilitySize ? 0 : 1)
                            .foregroundStyle(theme.tint)
                            .contentTransition(.opacity)
                            .accessibilityHidden(true)
                        }
                    }
                } else {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            title.lineLimit(1)
                            if let detail {
                                Text([detail, status].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    } icon: { Image(systemName: symbol) }
                    .labelStyle(.titleAndIcon)
                }
            }
            // The whole row opens the page, not only its words.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .foregroundStyle(tint == nil && !suggestion ? Color.primary : theme.ink)
        .listRowInsets(tint == nil ? nil : EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 16))
        .listRowSeparator(tint == nil ? .hidden : .automatic)
    }

    private var tintForDetail: Color { theme.ink.opacity(0.72) }

    /// Opening a library never contacts a site. Favorites also keep their custom marks.
    @ViewBuilder private func artwork(_ tint: Color) -> some View {
        let size = suggestion ? 44 : min(iconSize, 64)
        if let favorite {
            FavoriteIcon(favorite: favorite, fetches: false, size: size)
        } else if let site {
            IconTile(url: nil, site: site, initial: site.prefix(1).uppercased(), size: size)
        } else {
            XenonTheme.glyph(symbol, color: tint, styled: true)
        }
    }
}
