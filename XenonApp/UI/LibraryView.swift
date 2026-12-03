import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State var selection: BrowserSheet
    let onNavigate: () -> Void
    @State private var confirmsClear = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Library", selection: $selection) {
                    Text("Bookmarks").tag(BrowserSheet.bookmarks)
                    Text("History").tag(BrowserSheet.history)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)
                List {
                    if selection == .bookmarks {
                        ForEach(browser.bookmarks) { bookmark in
                            row(bookmark.title, url: bookmark.url)
                        }
                        .onDelete(perform: browser.deleteBookmarks)
                    } else {
                        ForEach(browser.history) { visit in
                            row(visit.title, url: visit.url,
                                detail: visit.lastVisitedAt.formatted(date: .abbreviated, time: .shortened))
                        }
                        .onDelete(perform: browser.deleteHistory)
                    }
                }
                .overlay {
                    if selection == .bookmarks && browser.bookmarks.isEmpty {
                        ContentUnavailableView("No bookmarks", systemImage: "bookmark",
                                               description: Text("Save a page from the browser menu."))
                    } else if selection == .history && browser.history.isEmpty {
                        ContentUnavailableView("No history", systemImage: "clock",
                                               description: Text("Pages you visit in regular tabs appear here."))
                    }
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if selection == .history && !browser.history.isEmpty {
                        BrowserControl(title: "Clear history", symbol: "trash") { confirmsClear = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    BrowserControl(title: "Close", symbol: "xmark") { dismiss() }
                }
            }
            .confirmationDialog("Clear browsing history?", isPresented: $confirmsClear) {
                Button("Clear History", role: .destructive, action: browser.clearHistory)
            }
        }
    }

    private func row(_ title: String, url: URL, detail: String? = nil) -> some View {
        Button {
            if let tab = browser.selectedTab {
                onNavigate()
                browser.navigate(url.absoluteString, in: tab)
            }
            dismiss()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).lineLimit(1)
                    Text(detail ?? url.host ?? url.absoluteString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } icon: { Image(systemName: "globe") }
        }
        .foregroundStyle(.primary)
        .listRowSeparator(.hidden)
    }
}
