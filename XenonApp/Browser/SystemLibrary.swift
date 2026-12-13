import CoreSpotlight
import Foundation
import WidgetKit
import XenonCore

/// Serialize the app group's one-shot handoffs and the projection of the saved library.
actor SystemLibrary {
    func redeem(_ id: UUID) -> URL? {
        guard let directory = try? BrowserEntry.directory() else { return nil }
        let file = directory.appending(path: id.uuidString + ".open")
        guard let item = try? BrowserEntry.read(file), item.action == .open,
              (try? FileManager.default.removeItem(at: file)) != nil,
              Date.now.timeIntervalSince(item.date) < 300 else { return nil }
        return item.page
    }

    func savedPages() -> [(URL, BrowserEntry.Receipt)] {
        guard let directory = try? BrowserEntry.directory(),
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [])
        else { return [] }
        return files.compactMap { file in
            guard let item = try? BrowserEntry.read(file) else { return nil }
            if item.action != .open { return (file, item) }
            if Date.now.timeIntervalSince(item.date) >= 300 { remove([file]) }
            return nil
        }
    }

    func remove(_ files: [URL]) {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    private var publishing = false
    private var pending: ([Bookmark], [Bookmark], [QuickLink])?

    func publish(bookmarks: [Bookmark], reading: [Bookmark], favorites: [QuickLink]) async {
        pending = (bookmarks, reading, favorites)
        guard !publishing else { return }
        publishing = true
        defer { publishing = false }
        while let (bookmarks, reading, favorites) = pending {
            pending = nil
            let tiles = favorites.prefix(4).map { BrowserEntry.Favorite(id: $0.id, title: $0.title) }
            if let directory = try? BrowserEntry.directory().deletingLastPathComponent(),
               let data = try? JSONEncoder().encode(tiles) {
                let file = directory.appending(path: "Favorites.json")
                if (try? Data(contentsOf: file)) != data,
                   (try? data.write(to: file, options: [.atomic, .completeFileProtection])) != nil {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            guard CSSearchableIndex.isIndexingAvailable() else { continue }
            let index = CSSearchableIndex.default()
            let domain = "SavedPages"
            var items: [CSSearchableItem] = []
            for (kind, pages) in [("bookmark", bookmarks), ("reading", reading)] {
                for page in pages where BrowserEntry.web(page.url) {
                    let attributes = CSSearchableItemAttributeSet(contentType: .url)
                    attributes.title = page.title
                    attributes.contentDescription = page.url.host
                    let item = CSSearchableItem(uniqueIdentifier: "\(kind)/\(page.id)", domainIdentifier: domain,
                                                attributeSet: attributes)
                    item.expirationDate = .distantFuture
                    items.append(item)
                }
            }
            do {
                try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                if !items.isEmpty { try await index.indexSearchableItems(items) }
            } catch {
                // The next library change or launch reconciles the entire domain.
            }
        }
    }
}
