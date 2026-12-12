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
                LibraryList(kind: selection, recovered: {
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

/// Bookmarks, the reading list or history as rows that open a page. The library sheet and the start
/// page both show it.
struct LibraryList: View {
    @EnvironmentObject private var browser: BrowserStore
    let kind: BrowserSheet
    var recovered: () -> Void = {}
    let open: (URL) -> Void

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
            case .history:
                ForEach(browser.history) { visit in
                    LibraryRow(title: visit.title, url: visit.url,
                               detail: visit.lastVisitedAt.formatted(date: .abbreviated, time: .shortened), open: open)
                }
                .onDelete(perform: browser.deleteHistory)
            case .reading:
                ForEach(browser.readingList) { LibraryRow(title: $0.title, url: $0.url, open: open) }
                    .onDelete(perform: browser.deleteReadingList)
            case .favorites:
                ForEach(browser.shortcuts) { favorite in
                    if let url = AddressResolver.resolve(favorite.address) {
                        LibraryRow(title: favorite.title, url: url, symbol: "star", open: open)
                    }
                }
                .onDelete { offsets in offsets.map { browser.shortcuts[$0] }.forEach(browser.removeShortcut) }
            default:
                ForEach(browser.bookmarks) { LibraryRow(title: $0.title, url: $0.url, open: open) }
                    .onDelete(perform: browser.deleteBookmarks)
            }
        }
        .overlay {
            switch kind {
            case .recentlyClosed where browser.recentlyClosed.isEmpty:
                ContentUnavailableView("No recently closed tabs", systemImage: "arrow.uturn.backward")
            case .history where browser.history.isEmpty:
                ContentUnavailableView("No history", systemImage: "clock",
                                       description: Text("Pages you visit in regular tabs appear here."))
            case .favorites where browser.shortcuts.isEmpty:
                ContentUnavailableView("No favorites", systemImage: "star",
                                       description: Text("Add a page from the browser menu or the start page."))
            case .reading where browser.readingList.isEmpty:
                ContentUnavailableView("No reading list", systemImage: "eyeglasses",
                                       description: Text("Save a page for later from the browser menu."))
            case .bookmarks where browser.bookmarks.isEmpty:
                ContentUnavailableView("No bookmarks", systemImage: "bookmark",
                                       description: Text("Save a page from the browser menu."))
            default:
                EmptyView()
            }
        }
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
