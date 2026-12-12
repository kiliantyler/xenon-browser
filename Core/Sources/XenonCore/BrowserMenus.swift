import Foundation

/// What the page menu can offer. Settings always shows; the rest can be turned off. The stored setting is the
/// hidden items' names, so a name never changes.
public enum PageMenuItem: String, CaseIterable, Identifiable, Sendable {
    case reader, share, favorite, bookmark, readingList, bookmarks, find, zoom, translate, kagiTranslate,
         kagiSummary, darkPage,
         contentBlockers, connection, shields, report, tabActions, desktopSite, hideToolbar, favorites, history,
         readingListOpen, downloads, moveAside

    public static let key = "xenon.menu.hidden"

    public var id: Self { self }

    public static func hidden(_ raw: String) -> Set<PageMenuItem> {
        Set(raw.split(separator: ",").compactMap { PageMenuItem(rawValue: String($0)) })
    }

    public static func store(hidden: Set<PageMenuItem>) -> String {
        hidden.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// A part of the menu: the items it shows at the top level, and under them one submenu for the rest.
    public struct Section: Hashable, Sendable {
        public let title: String
        /// The submenu's title and symbol; nil where the section has no submenu.
        public let moreTitle: String?
        public var moreSymbol: String { moreTitle == "Library" ? "books.vertical" : "ellipsis.circle" }
        public let items: [PageMenuItem]
        public let more: [PageMenuItem]

        /// The items of the section a person has left on, at the top level and in its submenu.
        public func shown(hiding hidden: Set<PageMenuItem>) -> (items: [PageMenuItem], more: [PageMenuItem]) {
            (items.filter { !hidden.contains($0) }, more.filter { !hidden.contains($0) })
        }
    }

    /// The menu's sections, top to bottom: everyday page tools, the library, tabs, then the browser's own
    /// utilities with Settings last. The less frequent items of a section wait in its submenu, so the top level
    /// fits a phone's screen without scrolling.
    public static let sections: [Section] = [
        Section(title: "Page Tools", moreTitle: "More Page Tools", items: [.reader, .find, .zoom, .translate, .share],
                more: [.darkPage, .desktopSite, .contentBlockers, .connection, .shields, .kagiTranslate,
                       .kagiSummary, .report]),
        Section(title: "Library", moreTitle: "Library", items: [.bookmark],
                more: [.favorite, .readingList, .bookmarks, .favorites, .history, .readingListOpen, .downloads]),
        Section(title: "Tabs", moreTitle: nil, items: [.tabActions], more: []),
        Section(title: "Browser", moreTitle: nil, items: [.moveAside, .hideToolbar], more: [])
    ]

    /// The rows the top level of the menu shows: each item, each non-empty submenu, and Settings.
    public static func topLevelRows(hiding hidden: Set<PageMenuItem>) -> Int {
        sections.reduce(1) { rows, section in
            let shown = section.shown(hiding: hidden)
            return rows + shown.items.count + (shown.more.isEmpty ? 0 : 1)
        }
    }
}
