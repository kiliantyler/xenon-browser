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
                    } else if selection == .history && !browser.history.isEmpty {
                        BrowserControl(title: "Clear history", symbol: "trash") { confirmsClear = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
            }
            .confirmationDialog(selection == .recentlyClosed ? "Clear all recently closed tabs?" : "Clear browsing history?",
                                isPresented: $confirmsClear, titleVisibility: .visible) {
                if selection == .recentlyClosed {
                    Button("Clear All", role: .destructive, action: browser.clearClosed)
                } else {
                    Button("Clear History", role: .destructive, action: browser.clearHistory)
                }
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
                .draggable(favorite.id.uuidString)
                .dropDestination(for: String.self) { items, _ in
                    guard let source = items.first.flatMap(UUID.init(uuidString:)),
                          let index = position(favorite) else { return false }
                    browser.moveFavorite(source, to: index)
                    return true
                }
                .accessibilityActions { moves(favorite) }
                .sheet(isPresented: $editing) {
                    if let tab { FavoriteEditor(favorite: favorite, tab: tab) }
                }
        } else if let bookmark, let tab {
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

struct LibraryList: View {
    @EnvironmentObject private var browser: BrowserStore
    let kind: BrowserSheet
    var tab: BrowserTab?
    var finish: () -> Void = {}
    var recovered: () -> Void = {}
    let open: (URL) -> Void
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

    var body: some View {
        List {
            switch kind {
            case .recentlyClosed:
                let entries = browser.recentlyClosed
                ForEach(entries) { entry in
                    LibraryRow(title: Text(entry.title), detail: entry.url?.host ?? entry.url?.absoluteString,
                               symbol: "arrow.uturn.backward") {
                        browser.reopen(entry)
                        recovered()
                    }
                }
                .onDelete { offsets in browser.removeClosed(Set(offsets.map { entries[$0].id })) }
                if entries.isEmpty { ContentUnavailableView("No recently closed tabs", systemImage: "arrow.uturn.backward") }
            case .history:
                let visits = browser.history.filter { matches($0.title, $0.url.absoluteString) }
                ForEach(visits) { visit in
                    LibraryRow(title: visit.title, url: visit.url,
                               detail: visit.lastVisitedAt.formatted(date: .abbreviated, time: .shortened), open: open)
                        .pageActions(visit.title, visit.url, tab: tab, finish: finish)
                        .swipeActions { delete { browser.removeVisit(visit.id) } }
                }
                if visits.isEmpty { empty("No history", "clock") }
            case .favorites:
                let favorites = browser.shortcuts.filter { matches($0.title, $0.address) }
                ForEach(favorites) { item in
                    if let url = AddressResolver.resolve(item.address) {
                        LibraryRow(title: item.title, url: url, symbol: "star", open: open)
                            .favoriteActions(item, tab: tab, finish: finish)
                            .swipeActions { delete { browser.removeShortcut(item) } }
                    }
                }
                if favorites.isEmpty { empty("No favorites", "star") }
            default:
                let reading = kind == .reading
                if !reading { folderRows }
                let pages = (reading ? browser.readingList : browser.bookmarks).filter {
                    (reading || (query.isEmpty ? $0.path == folder : $0.path.starts(with: folder))) &&
                        matches($0.title, $0.url.absoluteString)
                }
                ForEach(pages) { page in
                    LibraryRow(title: page.title, url: page.url, open: open)
                        .pageActions(page.title, page.url, tab: tab, bookmark: reading ? nil : page, finish: finish)
                        .swipeActions { delete { reading ? browser.removeReading(page) : browser.removeBookmark(page) } }
                }
                if pages.isEmpty, reading || !query.isEmpty || children.isEmpty { empty(reading ? "No reading list" : "No bookmarks", reading ? "eyeglasses" : "bookmark") }
            }
        }
        .safeAreaInset(edge: .bottom) { LibraryNotice() }
        .safeAreaInset(edge: .top) {
            if !query.isEmpty, kind != .recentlyClosed {
                HStack {
                    chip(query) { query = "" }
                    Spacer()
                }.padding(.horizontal)
            }
        }
        .alert(renaming == nil ? "New Folder" : "Rename Folder", isPresented: $naming) {
            TextField("Folder name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { browser.saveFolder(trimmed, under: folder, replacing: renaming) }
                .disabled(trimmed.isEmpty || children.contains(folder + [Bookmark.Folder(trimmed)]))
        }
        .toolbar {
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
                                    BrowserControl(title: "Clear", symbol: "xmark.circle") { query = "" }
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
                ForEach(downloads.active) { item in
                    VStack(alignment: .leading) {
                        Label(item.name, systemImage: "arrow.down.circle")
                        ProgressView(item.progress)
                    }
                    .listRowSeparator(.hidden)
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
                if let error = downloads.lastError {
                    Text(error).foregroundStyle(.red).listRowSeparator(.hidden)
                }
            }
            .overlay {
                if downloads.active.isEmpty, downloads.files.isEmpty {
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
