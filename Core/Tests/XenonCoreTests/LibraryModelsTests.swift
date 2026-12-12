import Foundation
import Testing
@testable import XenonCore

@Suite("Bookmark and history models")
struct LibraryModelsTests {
    @Test func bookmarkCodableRoundTrip() throws {
        let bookmark = Bookmark(
            id: UUID(uuidString: "71C65FC9-E35B-4250-BDE4-8B9B7C3D9FB4")!,
            title: "Xenon Browser",
            url: URL(string: "https://example.com/")!,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let decoded = try JSONDecoder().decode(
            Bookmark.self,
            from: JSONEncoder().encode(bookmark)
        )
        #expect(decoded == bookmark)
    }

    @Test func historyEntryClampsInitialVisitCount() {
        let entry = HistoryEntry(
            title: "Example",
            url: URL(string: "https://example.com/")!,
            visitCount: -4
        )
        #expect(entry.visitCount == 1)
    }

    @Test func recordingVisitUpdatesCountDateAndNonemptyTitle() {
        let firstDate = Date(timeIntervalSince1970: 100)
        let secondDate = Date(timeIntervalSince1970: 200)
        var entry = HistoryEntry(
            title: "Old",
            url: URL(string: "https://example.com/")!,
            lastVisitedAt: firstDate
        )

        entry.recordVisit(at: secondDate, title: "New")
        #expect(entry.visitCount == 2)
        #expect(entry.lastVisitedAt == secondDate)
        #expect(entry.title == "New")

        entry.recordVisit(at: Date(timeIntervalSince1970: 300), title: "")
        #expect(entry.visitCount == 3)
        #expect(entry.title == "New")
    }

    @Test func historyEntryCodableRoundTrip() throws {
        let history = HistoryEntry(
            id: UUID(uuidString: "EE069EA7-4BE7-4819-A38F-952F66F21DB2")!,
            title: "Example",
            url: URL(string: "https://example.com/page")!,
            lastVisitedAt: Date(timeIntervalSince1970: 500),
            visitCount: 7
        )
        let decoded = try JSONDecoder().decode(
            HistoryEntry.self,
            from: JSONEncoder().encode(history)
        )
        #expect(decoded == history)

        var visited = decoded
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: history.lastVisitedAt)
        let next = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        let end = try #require(calendar.date(byAdding: .day, value: 2, to: start))
        visited.recordVisit(at: next)
        visited.recordVisit(at: end.addingTimeInterval(-1))
        visited.recordVisit(at: end)
        let restored = try JSONDecoder().decode(HistoryEntry.self, from: JSONEncoder().encode(visited))
        let kept = try #require(restored.excluding(next..<end))
        #expect(kept.visitCount == 8)
        #expect(kept.days == [history.lastVisitedAt: 7, end: 1])
    }

    @Test func bookmarkFileKeepsTitlesAndLinksBothWays() {
        let saved = [Bookmark(title: "Tom & \"Jerry\" <3", url: URL(string: "https://example.com/it's-a-page?a=1&b=2")!),
                     Bookmark(title: "Swift", url: URL(string: "https://swift.org/")!)]
        let read = BookmarkFile.bookmarks(fromHTML: BookmarkFile.html(for: saved))
        #expect(read.map(\.title) == saved.map(\.title))
        #expect(read.map(\.url) == saved.map(\.url))
        // Another browser's file: links that are not web pages are left out.
        let foreign = """
        <DL><p><DT><H3>Folder</H3><DL><p>
        <DT><A HREF="https://a.test/" ADD_DATE="1700000000" ICON="data:x">A</A>
        <DT><a href="javascript:void(0)">Bookmarklet</a>
        </DL><p><DT><A HREF='http://b.test/'></A></DL>
        """
        #expect(BookmarkFile.bookmarks(fromHTML: foreign).map(\.title) == ["A", "b.test"])
    }

    @Test func nestedFoldersSurviveAnotherBrowsersFileAndRepeatedRoundTrips() {
        let tree = """
        <DL><p>
            <DT><H3>Work &amp; play</H3>
            <DL><p>
                <DT><A HREF="https://a.test/#one">Notes</A>
                <DT><H3>Notes</H3>
                <DL><p>
                    <DT><A HREF="https://a.test/#two">Notes</A>
                </DL><p>
                <DT><A HREF="https://b.test/">B</A>
            </DL><p>
            <DT><H3>Work &amp; play</H3>
            <DL><p>
                <DT><A HREF="https://c.test/">C</A>
            </DL><p>
        </DL><p>
        """
        let first = BookmarkFile.html(for: BookmarkFile.bookmarks(fromHTML: tree))
        let rows = first.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let expected = tree.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(Array(rows.drop(while: { $0 != "<DL><p>" })) == expected)
        #expect(BookmarkFile.html(for: BookmarkFile.bookmarks(fromHTML: first)) == first)
    }

    @Test func aFavoriteKeptBeforeIconsCouldBeChosenStillLoads() throws {
        let id = UUID()
        let old = #"[{"id":"\#(id.uuidString)","title":"News","address":"news.example"}]"#
        #expect(try JSONDecoder().decode([QuickLink].self, from: Data(old.utf8))
                == [QuickLink(id: id, title: "News", address: "news.example")])
        // An icon chosen for one is kept with it.
        let chosen = [QuickLink(title: "A", address: "a.example", icon: .mark("🦊", colour: 3)),
                      QuickLink(title: "B", address: "b.example", icon: .picture(Data([1, 2, 3])))]
        #expect(try JSONDecoder().decode([QuickLink].self, from: JSONEncoder().encode(chosen)) == chosen)
    }

    @Test func closingATabHandsOverInsideItsOwnSet() {
        let group = UUID()
        let regular = TabSet(isPrivate: false, group: nil)
        let grouped = TabSet(isPrivate: false, group: group)
        let secret = TabSet(isPrivate: true, group: group)
        let sets = [regular, grouped, secret, regular, grouped]
        #expect(TabSet.successor(closing: 0, in: sets) == 3)
        #expect(TabSet.successor(closing: 4, in: sets) == 1)
        // The last tab of a set has no successor, and a private tab belongs to no group.
        #expect(TabSet.successor(closing: 2, in: sets) == nil)
        #expect(secret == TabSet(isPrivate: true, group: nil))
    }
}
