import Foundation

public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var url: URL
    public let createdAt: Date
    public var readAt: Date?
    public var offlineCopy: UUID?

    /// Sibling folders may have identical names in a Netscape file.
    public struct Folder: Codable, Hashable, Sendable {
        public let name: String
        public let occurrence: Int
        public init(_ name: String, occurrence: Int = 1) {
            self.name = name
            self.occurrence = occurrence
        }
        public var label: String { occurrence == 1 ? name : "\(name) (\(occurrence))" }
    }

    public typealias Path = [Folder]
    private var folder: Path?
    public var path: Path {
        get { folder ?? [] }
        set { folder = newValue.isEmpty ? nil : newValue }
    }

    public init(
        id: UUID = UUID(),
        title: String,
        url: URL,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.createdAt = createdAt
    }
}

/// A favorite: a page under a name, shown on the start page with its site's icon or one chosen for it.
public struct QuickLink: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var address: String
    /// What stands in for the site's own icon; the site's own while there is none.
    public var icon: Icon?

    public enum Icon: Codable, Hashable, Sendable {
        /// An emoji or a letter or two on one of the favorite colours, named by its place among them.
        case mark(String, colour: Int)
        /// A picture, cut down to the size of a tile.
        case picture(Data)
    }

    public init(id: UUID = UUID(), title: String, address: String, icon: Icon? = nil) {
        self.id = id
        self.title = title
        self.address = address
        self.icon = icon
    }
}

public struct HistoryEntry: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var url: URL
    public var lastVisitedAt: Date
    public var visitCount: Int
    // Legacy counts belong to the last known day. Keep one timestamp and count per older day.
    private var previousDays: [Date: Int]?

    public var days: [Date: Int] {
        var visits = previousDays ?? [:]
        visits[lastVisitedAt] = visitCount - visits.values.reduce(0, +)
        return visits
    }

    public func excluding(_ range: Range<Date>) -> HistoryEntry? {
        var remaining = days.filter { !range.contains($0.key) }
        guard let latest = remaining.keys.max() else { return nil }
        var entry = self
        entry.visitCount = remaining.values.reduce(0, +)
        entry.lastVisitedAt = latest
        remaining.removeValue(forKey: latest)
        entry.previousDays = remaining.isEmpty ? nil : remaining
        return entry
    }

    public init(
        id: UUID = UUID(),
        title: String,
        url: URL,
        lastVisitedAt: Date = Date(),
        visitCount: Int = 1
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.lastVisitedAt = lastVisitedAt
        self.visitCount = max(1, visitCount)
    }

    /// How much the page counts when suggestions are ranked: its visits, worth less the longer ago the last
    /// one was. A visit a week old counts half.
    public func weight(at now: Date = Date()) -> Double {
        Double(visitCount) / (1 + max(0, now.timeIntervalSince(lastVisitedAt)) / 604_800)
    }

    public mutating func recordVisit(at date: Date = Date(), title: String? = nil) {
        if !Calendar.current.isDate(date, inSameDayAs: lastVisitedAt) {
            previousDays = days
        }
        visitCount += 1
        lastVisitedAt = date
        if let title, !title.isEmpty {
            self.title = title
        }
    }
}

/// Bookmarks as the HTML file every browser imports and exports.
public enum BookmarkFile {
    public static func html(for bookmarks: [Bookmark], folders: [Bookmark.Path] = []) -> String {
        var rows = ["<!DOCTYPE NETSCAPE-Bookmark-file-1>",
                    "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
                    "<TITLE>Bookmarks</TITLE>", "<H1>Bookmarks</H1>"]
        // The first page under a folder determines where it stands among its siblings.
        // Group subsequent pages there even when edits have moved them apart.
        var children: [Bookmark.Path: [Bookmark.Path]] = [:]
        var known = Set<Bookmark.Path>()
        func include(_ path: Bookmark.Path) {
            var parent = Bookmark.Path()
            for part in path {
                let child = parent + [part]
                if known.insert(child).inserted { children[parent, default: []].append(child) }
                parent = child
            }
        }
        var first: [Bookmark.Path: Int] = [:]
        for (index, page) in bookmarks.enumerated() {
            include(page.path)
            var path = page.path
            while !path.isEmpty, first[path] == nil {
                first[path] = index
                path.removeLast()
            }
        }
        folders.forEach(include)
        let pages = Dictionary(grouping: bookmarks.enumerated(), by: { $0.element.path })
        func write(_ path: Bookmark.Path) {
            rows.append("<DL><p>")
            var pending = children[path, default: []][...]
            func writeFolders(before index: Int) {
                while let child = pending.first, (first[child] ?? Int.max) <= index {
                    pending.removeFirst()
                    if let folder = child.last { rows.append("<DT><H3>\(escape(folder.name))</H3>") }
                    write(child)
                }
            }
            for (index, page) in pages[path, default: []] {
                writeFolders(before: index)
                rows.append("<DT><A HREF=\"\(escape(page.url.absoluteString))\">\(escape(page.title))</A>")
            }
            writeFolders(before: .max)
            rows.append("</DL><p>")
        }
        write([])
        return rows.joined(separator: "\n") + "\n"
    }

    public static func bookmarks(fromHTML html: String) -> [Bookmark] { read(html).pages }

    public static func read(_ html: String) -> (pages: [Bookmark], folders: [Bookmark.Path]) {
        let token = /(?i)<H3\b[^>]*>(.*?)<\/H3>|<DL\b[^>]*>|<\/DL\s*>|<A\s[^>]*?\bHREF\s*=\s*("[^"]*"|'[^']*')[^>]*>(.*?)<\/A>/.dotMatchesNewlines()
        var folders: [Bookmark.Path] = []
        var pages: [Bookmark] = []
        var counts: [Bookmark.Path: Int] = [:]
        var stack = [Bookmark.Path()]
        var pending: String?
        for match in html.matches(of: token) {
            let path = stack.last ?? []
            if let name = match.1 {
                pending = unescape(String(name)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let quoted = match.2, let text = match.3 {
                let href = quoted.dropFirst().dropLast()
                guard let url = URL(string: unescape(String(href))), url.host != nil,
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
                let title = unescape(String(text)).trimmingCharacters(in: .whitespacesAndNewlines)
                var page = Bookmark(title: title.isEmpty ? url.host ?? url.absoluteString : title, url: url)
                page.path = path
                pages.append(page)
            } else if match.0.hasPrefix("</") {
                if stack.count > 1 { stack.removeLast() }
                pending = nil
            } else {
                var child = path
                if let name = pending, !name.isEmpty, path.count < 64 {
                    let key = path + [Bookmark.Folder(name)]
                    counts[key, default: 0] += 1
                    child.append(Bookmark.Folder(name, occurrence: counts[key, default: 1]))
                    folders.append(child)
                }
                stack.append(child)
                pending = nil
            }
        }
        return (pages, folders)
    }

    private static let entities = [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;")]

    private static func escape(_ text: String) -> String {
        entities.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private static func unescape(_ text: String) -> String {
        entities.reversed().reduce(text.replacingOccurrences(of: "&#39;", with: "'")) {
            $0.replacingOccurrences(of: $1.1, with: $1.0)
        }
    }
}
