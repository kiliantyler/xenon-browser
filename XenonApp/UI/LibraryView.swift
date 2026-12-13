import QuickLook
import SwiftUI
import XenonCore

struct LibraryView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State var selection: BrowserSheet
    /// Recently Closed can open from an empty overview. Other lists keep their presenting tab.
    var tab: BrowserTab?
    var didRecover: () -> Void = {}
    @State private var confirmsClear = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if selection != .recentlyClosed {
                    Picker("Library", selection: $selection) {
                        Image(systemName: "star").accessibilityLabel("Favorites").tag(BrowserSheet.favorites)
                        Image(systemName: "book").accessibilityLabel("Bookmarks").tag(BrowserSheet.bookmarks)
                        Image(systemName: "eyeglasses").accessibilityLabel("Reading List").tag(BrowserSheet.reading)
                        Image(systemName: "clock").accessibilityLabel("History").tag(BrowserSheet.history)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                LibraryList(kind: selection, tab: tab, finish: { dismiss() }, recovered: {
                    dismiss()
                    didRecover()
                }) { url in
                    if let tab, browser.tabs.contains(where: { $0 === tab }) { browser.navigate(url.absoluteString, in: tab) }
                    dismiss()
                }
            }
            .navigationTitle(selection.libraryTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if selection == .recentlyClosed && !browser.recentlyClosed.isEmpty {
                        BrowserControl(title: "Clear All", symbol: "trash") { confirmsClear = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
            }
            .confirmationDialog("Clear all recently closed tabs?",
                                isPresented: $confirmsClear, titleVisibility: .visible) {
                Button("Clear All", role: .destructive, action: browser.clearClosed)
            }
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
                .navigationTitle(page.title)
                .navigationBarTitleDisplayMode(.inline)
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
            .navigationTitle("Clear history")
            .navigationBarTitleDisplayMode(.inline)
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
    var tab: BrowserTab?
    var finish: () -> Void = {}
    var recovered: () -> Void = {}
    let open: (URL) -> Void
    @State private var sorting = false
    @State private var clearing = false
    @State private var read: Bool?
    @State private var filtering = false
    @State private var query = ""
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
        if visits.isEmpty { empty("No history", "clock") }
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
                LibraryRow(title: Text(page.title), detail: "\(page.url.host ?? "") · \(state) · \(status(page))",
                           symbol: page.offlineCopy == nil ? "eyeglasses" : "arrow.down.circle.fill", action: action)
            }
            .swipeActions { delete { browser.removeReading(page) } }
        }
        if pages.isEmpty { empty(read == nil ? "No reading list" : "No matching articles", "eyeglasses") }
    }

    var body: some View {
        List {
            switch kind {
            case .recentlyClosed:
                let entries = browser.recentlyClosed
                ForEach(entries) { entry in
                    let row = LibraryRow(title: Text(entry.title), detail: entry.url?.host ?? entry.url?.absoluteString,
                               symbol: "arrow.uturn.backward") {
                        browser.reopen(entry)
                        recovered()
                    }
                    if let url = entry.url, let tab {
                        row.pageActions(entry.title, url, tab: tab, finish: finish)
                    } else { row }
                }
                .onDelete { offsets in browser.removeClosed(Set(offsets.map { entries[$0].id })) }
                if entries.isEmpty { ContentUnavailableView("No recently closed tabs", systemImage: "arrow.uturn.backward") }
            case .history: historyRows
            case .reading: readingRows
            case .favorites:
                let favorites = browser.shortcuts.filter { matches($0.title, $0.address) }
                ForEach(favorites) { item in
                    if let url = AddressResolver.resolve(item.address) {
                        LibraryRow(title: item.title, url: url, symbol: "star", open: open)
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
                if favorites.isEmpty { empty("No favorites", "star") }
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
                if pages.isEmpty, !query.isEmpty || children.isEmpty { empty("No bookmarks", "bookmark") }
            }
        }
        .environment(\.editMode, .constant(sorting ? .active : .inactive))
        .onChange(of: kind) { sorting = false }
        .onReceive(browser.profile.folderRenamed) { renamed in
            folder = renamed(folder)
            renaming = renaming.map(renamed)
        }
        .safeAreaInset(edge: .bottom) { LibraryNotice() }
        .safeAreaInset(edge: .top) {
            if !query.isEmpty || (read != nil && kind == .reading) {
                HStack {
                    if !query.isEmpty { chip(query) { query = "" } }
                    if let read, kind == .reading { chip(read ? "Read" : "Unread") { self.read = nil } }
                    Spacer()
                }.padding(.horizontal)
            }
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
        .toolbar {
            if kind == .favorites && (sorting || browser.shortcuts.count > 1) {
                ToolbarItem(placement: .primaryAction) {
                    BrowserControl(title: sorting ? "Done Reordering" : "Reorder Favorites",
                                   symbol: sorting ? "checkmark" : "arrow.up.arrow.down") { sorting.toggle() }
                }
            }
            if kind == .history && !browser.history.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    BrowserControl(title: "Clear history", symbol: "trash") { clearing = true }
                }
            }
            if kind == .bookmarks && folder.count < 64 {
                ToolbarItem(placement: .primaryAction) {
                    BrowserControl(title: "New Folder", symbol: "folder.badge.plus") {
                        folderName = ""
                        renaming = nil
                        naming = true
                    }
                }
            }
            if kind != .recentlyClosed {
                ToolbarItem(placement: .primaryAction) {
                    BrowserControl(title: "Filter", symbol: "line.3.horizontal.decrease.circle") { filtering = true }
                        .popover(isPresented: $filtering) {
                            VStack {
                                HStack {
                                    TextField("Title or address", text: $query)
                                        .textFieldStyle(.roundedBorder)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .onSubmit { filtering = false }
                                    BrowserControl(title: "Clear", symbol: "xmark.circle") { query = ""; read = nil }
                                }
                                if kind == .reading {
                                    Picker("Reading status", selection: $read) {
                                        Text("All").tag(nil as Bool?)
                                        Text("Unread").tag(false as Bool?)
                                        Text("Read").tag(true as Bool?)
                                    }.pickerStyle(.segmented)
                                }
                            }
                            .padding().frame(idealWidth: 310)
                            .presentationCompactAdaptation(.popover)
                        }
                }
            }
        }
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
        if query.isEmpty { ContentUnavailableView(title, systemImage: symbol) }
        else { ContentUnavailableView.search(text: query) }
    }
}

extension BrowserSheet {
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
            List {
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
                    ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                                           description: Text("Files you download are kept here and in Files."))
                }
            }
            .task { await downloads.refresh() }
        }
    }
}

/// A row that opens something: a symbol, a title and a quieter line under it. The library's lists, the start page
/// and the address suggestions all show it.
struct LibraryRow: View {
    let title: Text
    var detail: String?
    var symbol = "globe"
    let action: () -> Void

    init(title: Text, detail: String? = nil, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.action = action
    }

    /// A page, with its host under the title unless another line is given.
    init(title: String, url: URL, detail: String? = nil, symbol: String = "globe", open: @escaping (URL) -> Void) {
        self.init(title: Text(title), detail: detail ?? url.host ?? url.absoluteString, symbol: symbol) { open(url) }
    }

    var body: some View {
        Button(action: action) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    title.lineLimit(1)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } icon: { Image(systemName: symbol) }
            // The browser's controls are icons alone; a row among them still shows its words.
            .labelStyle(.titleAndIcon)
            // The whole row opens the page, not only its words.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .listRowSeparator(.hidden)
    }
}
