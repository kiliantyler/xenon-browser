import Foundation

public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var url: URL
    public let createdAt: Date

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
        visitCount += 1
        lastVisitedAt = date
        if let title, !title.isEmpty {
            self.title = title
        }
    }
}

/// Bookmarks as the HTML file every browser imports and exports.
public enum BookmarkFile {
    public static func html(for bookmarks: [Bookmark]) -> String {
        let rows = bookmarks.map { "    <DT><A HREF=\"\(escape($0.url.absoluteString))\">\(escape($0.title))</A>" }
        return (["<!DOCTYPE NETSCAPE-Bookmark-file-1>",
                 "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
                 "<TITLE>Bookmarks</TITLE>", "<H1>Bookmarks</H1>", "<DL><p>"] + rows + ["</DL><p>"])
            .joined(separator: "\n") + "\n"
    }

    /// Every web link in a bookmarks file, folders flattened, in the file's order.
    public static func bookmarks(fromHTML html: String) -> [Bookmark] {
        let link = /(?i)<A\s[^>]*?HREF="([^"]*)"[^>]*>(.*?)<\/A>/.dotMatchesNewlines()
        return html.matches(of: link).compactMap { match in
            guard let url = URL(string: unescape(String(match.1))),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            let title = unescape(String(match.2)).trimmingCharacters(in: .whitespacesAndNewlines)
            return Bookmark(title: title.isEmpty ? url.host ?? url.absoluteString : title, url: url)
        }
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
