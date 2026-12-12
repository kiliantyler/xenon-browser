#if !SWIFT_PACKAGE && os(iOS)
import Foundation
import WebKit
import XCTest
@testable import Xenon
import XenonCore

@MainActor
final class BrowserSessionTests: XCTestCase {
    func testPrivateLockNeedsOwnerConfirmationAndRelocksOnBackground() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        var ownerResults = [false, false, true]
        let browser = fixture.browser { _ in ownerResults.removeFirst() }
        defer { browser.noteLeaving() }
        await browser.setPrivateLock(true)
        let regular = try XCTUnwrap(browser.selectedTab)
        let privateTab = browser.newTab(isPrivate: true)
        browser.openInSplitView(regular)

        browser.noteBackgrounding()
        XCTAssertTrue(browser.isLocked(privateTab))
        XCTAssertFalse(browser.isLocked(regular))
        XCTAssertEqual(browser.splitTab?.id, regular.id)
        XCTAssertEqual(browser.listedTabs(private: false).map(\.id), [regular.id])
        XCTAssertTrue(browser.listedTabs(private: true).isEmpty)

        await browser.unlockPrivate()
        await browser.setPrivateLock(false)
        XCTAssertTrue(browser.isLocked(privateTab))
        XCTAssertTrue(fixture.defaults.bool(forKey: BrowserStore.privateLockKey))
        XCTAssertTrue(browser.listedTabs(private: true).isEmpty)

        await browser.unlockPrivate()
        XCTAssertFalse(browser.isLocked(privateTab))
        XCTAssertEqual(browser.listedTabs(private: true).map(\.id), [privateTab.id])

        browser.select(regular)
        XCTAssertEqual(browser.splitTab?.id, privateTab.id)
        browser.noteBackgrounding()
        XCTAssertTrue(browser.isLocked(try XCTUnwrap(browser.splitTab)))
        XCTAssertTrue(browser.listedTabs(private: true).isEmpty)
        XCTAssertFalse(browser.isLocked(regular))
    }

    func testAnOwnerAnswerFromBeforeBackgroundingCannotUnlockPrivateTabs() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let started = expectation(description: "Owner confirmation is waiting")
        let policy = AsyncStream<Bool>.makeStream()
        let browser = fixture.browser { _ in
            started.fulfill()
            var results = policy.stream.makeAsyncIterator()
            return await results.next() == true
        }
        await browser.setPrivateLock(true)
        let tab = browser.newTab(isPrivate: true)
        browser.noteBackgrounding()

        let unlock = Task { await browser.unlockPrivate() }
        await fulfillment(of: [started], timeout: 15)
        browser.noteBackgrounding()
        policy.continuation.yield(true)
        policy.continuation.finish()
        await unlock.value
        browser.noteLeaving()

        XCTAssertTrue(browser.isLocked(tab))
        XCTAssertTrue(browser.listedTabs(private: true).isEmpty)
    }

    func testReopeningFromStartPageKeepsTheCurrentTabAndRestoresTheGroupPosition() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = fixture.browser()
        let start = try XCTUnwrap(browser.selectedTab)
        browser.newGroup(named: "Work")
        let group = try XCTUnwrap(browser.currentGroup)
        let url = try XCTUnwrap(URL(string: "https://closed.example/"))
        let page = browser.newTab(url: url)
        let neighbor = browser.newTab()
        browser.close(page)
        browser.select(start)
        browser.noteLeaving()

        let relaunched = fixture.browser()
        let original = try XCTUnwrap(relaunched.selectedTab)
        let recent = try XCTUnwrap(relaunched.recentlyClosed.first)
        relaunched.reopen(recent, in: original)
        relaunched.noteLeaving()
        XCTAssertEqual(relaunched.currentGroup, group)
        XCTAssertEqual(relaunched.selectedTab?.url, url)
        XCTAssertNil(original.url)
        XCTAssertEqual(relaunched.tabs(inGroup: group).map(\.url), [nil, url, neighbor.url])
        XCTAssertTrue(fixture.browser().recentlyClosed.isEmpty)
    }

    func testClosingASetAfterRelaunchPreservesItsPinnedTabsAndTheirSelection() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let group = TabGroup(name: "Reading")
        let keep = try XCTUnwrap(URL(string: "https://keep.example/"))
        let close = try XCTUnwrap(URL(string: "https://close.example/"))
        try fixture.write([group], key: "browser.groups.v1")
        try fixture.write([
            BrowserFixture.Tab(title: "Article", url: keep, group: group.id, selected: true, pinned: true),
            BrowserFixture.Tab(title: "Article", url: close, group: group.id, selected: nil)
        ], key: "browser.session.v1")
        let browser = fixture.browser()
        browser.close(Set(browser.listedTabs(private: false).map(\.id)))
        browser.noteLeaving()
        XCTAssertEqual(browser.tabs.map(\.url), [keep])
        XCTAssertEqual(browser.recentlyClosed.map(\.url), [close])
        let restored = fixture.browser()
        XCTAssertEqual(restored.selectedTab?.url, keep)
        XCTAssertEqual(restored.currentGroup, group.id)
    }

    func testSearchAndReorderUseTabIdentityWithinTheUnlockedSide() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = fixture.browser()
        let main = try XCTUnwrap(browser.selectedTab)
        browser.newGroup(named: "Weekends")
        let blank = try XCTUnwrap(browser.selectedTab)
        let first = browser.newTab(url: URL(string: "https://news.example/one"))
        let second = browser.newTab(url: URL(string: "https://news.example/two"))
        first.title = "Travel"
        second.title = "Travel"
        let secret = browser.newTab(isPrivate: true, url: first.url)
        secret.title = first.title
        let found = browser.listedTabs(in: main.set, matching: "travel")
        XCTAssertEqual(found.map(\.id), [first.id, second.id])
        XCTAssertEqual(browser.listedTabs(in: main.set, matching: "NEWS.example").map(\.id), [first.id, second.id])
        XCTAssertEqual(browser.listedTabs(in: main.set, matching: "weekend").map(\.id), [blank.id, first.id, second.id])
        XCTAssertEqual(browser.listedTabs(in: secret.set, matching: "Travel").map(\.id), [secret.id])
        fixture.defaults.set(true, forKey: BrowserStore.privateLockKey)
        XCTAssertTrue(browser.listedTabs(in: secret.set, matching: "Travel").isEmpty)
        XCTAssertFalse(browser.reorder(secret.id, onto: first.id))
        browser.select(found[1])
        XCTAssertEqual(browser.currentGroup, first.group)
        XCTAssertTrue(browser.reorder(second.id, onto: first.id))
        browser.togglePin(first)
        XCTAssertFalse(browser.reorder(second.id, onto: first.id))
        XCTAssertEqual(browser.siblings(of: first).map(\.id), [first.id, blank.id, second.id])
        browser.togglePin(first)
        XCTAssertTrue(browser.reorder(second.id, onto: blank.id))
        browser.noteLeaving()
        let restored = fixture.browser()
        XCTAssertEqual(restored.listedTabs(private: false).map(\.url), [first.url, second.url, nil])
        XCTAssertEqual(restored.selectedTab?.url, second.url)
    }

    func testRemovingAGroupKeepsItsPagesAndSplitWithoutChangingSelection() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = fixture.browser()
        let main = try XCTUnwrap(browser.selectedTab)
        browser.newGroup(named: "Reading")
        let group = try XCTUnwrap(browser.currentGroup)
        let first = try XCTUnwrap(browser.selectedTab)
        let second = browser.newTab(url: URL(string: "https://second.example/"))
        browser.openInSplitView(first)
        browser.deleteGroup(group)
        browser.noteLeaving()
        XCTAssertTrue(browser.groups.isEmpty)
        XCTAssertNil(browser.currentGroup)
        XCTAssertEqual(browser.tabs(inGroup: nil).map(\.id), [main.id, first.id, second.id])
        XCTAssertEqual(browser.selectedTab?.id, second.id)
        XCTAssertEqual(browser.splitTab?.id, first.id)
        let restored = fixture.browser()
        XCTAssertEqual(restored.tabs(inGroup: nil).map(\.url), [nil, nil, second.url])
        XCTAssertEqual(restored.selectedTab?.url, second.url)
        XCTAssertTrue(restored.recentlyClosed.isEmpty)
    }

    func testClosingGroupMembersKeepsPinsAndRecoversOnlyEligiblePages() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = fixture.browser()
        let main = try XCTUnwrap(browser.selectedTab)
        browser.newGroup(named: "Same")
        let empty = try XCTUnwrap(browser.currentGroup)
        browser.move([try XCTUnwrap(browser.selectedTabID)], toGroup: nil)
        XCTAssertNil(browser.selectedTab)
        XCTAssertTrue(browser.tabs(inGroup: empty).isEmpty)
        browser.newGroup(named: "Same")
        let reading = try XCTUnwrap(browser.currentGroup)
        browser.renameGroup(reading, to: "  Articles ")
        browser.moveGroup(reading, by: -1)
        let pinned = try XCTUnwrap(browser.selectedTab)
        browser.togglePin(pinned)
        let article = browser.newTab(url: URL(string: "https://news.example/"))
        browser.openInSplitView(main)
        browser.noteLeaving()
        XCTAssertEqual(fixture.browser().groups.map(\.name), ["Articles", "Same"])

        browser.deleteGroup(empty, closingTabs: true)
        XCTAssertEqual(browser.selectedTab?.id, article.id)
        browser.deleteGroup(reading, closingTabs: true)
        browser.noteLeaving()
        let restored = fixture.browser()
        XCTAssertTrue(restored.groups.isEmpty)
        XCTAssertEqual(restored.tabs.map(\.isPinned), [true, false, false])
        XCTAssertEqual(restored.recentlyClosed.map(\.url), [article.url])
        XCTAssertEqual(browser.splitTabID, main.id)
        XCTAssertEqual(browser.selectedTabID, browser.tabs.last?.id)
        browser.undoClose()
        XCTAssertEqual(browser.selectedTab?.url, article.url)
        XCTAssertNil(browser.currentGroup)
        XCTAssertEqual(browser.tabs.map(\.url), [nil, nil, nil, article.url])
        browser.noteLeaving()
    }

    func testOnlyAnActiveNewTabPreparesWebKitBeforeTheFirstAddress() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = fixture.browser()
        defer { browser.noteLeaving() }
        let start = try XCTUnwrap(browser.selectedTab)
        let background = browser.newTab(select: false)
        XCTAssertNil(start.loadedWebView)
        XCTAssertNil(background.loadedWebView)

        let blank = browser.newTab(isPrivate: true)
        let prepared = try XCTUnwrap(blank.loadedWebView)
        XCTAssertFalse(prepared.configuration.websiteDataStore.isPersistent)
        XCTAssertNil(prepared.url)
        XCTAssertFalse(prepared.isLoading)
        browser.select(start)
        XCTAssertNil(blank.loadedWebView)
        fixture.defaults.set(true, forKey: BrowserStore.privateLockKey)
        XCTAssertNil(browser.newTab(isPrivate: true).loadedWebView)
        XCTAssertTrue(browser.recentlyClosed.isEmpty)
    }

    func testBulkCloseWritesOnlyTheFinalSessionAndTenMostRecentTabs() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let group = TabGroup(name: "Work")
        let pages = try (0...21).map { index in
            BrowserFixture.Tab(title: "Page \(index)", url: try XCTUnwrap(URL(string: "about:blank#page\(index)")),
                               group: index == 0 ? nil : group.id, selected: index == 7 ? true : nil)
        }
        try fixture.write([group], key: "browser.groups.v1")
        try fixture.write(pages, key: "browser.session.v1")
        let browser = fixture.browser()
        let survivor = browser.tabs[21]
        browser.openInSplitView(survivor)
        let sessionWrites = fixture.defaults.writeCount("browser.session.v1")
        let recentWrites = fixture.defaults.writeCount("browser.recentlyClosed.v1")

        browser.close(Set(browser.tabs[1...20].map(\.id)))
        browser.noteLeaving()

        XCTAssertEqual(browser.tabs.map(\.url), [pages[0].url, pages[21].url])
        XCTAssertEqual(browser.selectedTab?.id, survivor.id)
        XCTAssertNil(browser.splitTab)
        XCTAssertEqual(browser.currentGroup, group.id)
        XCTAssertEqual(browser.recentlyClosed.map(\.url), pages[11...20].reversed().compactMap(\.url))
        XCTAssertEqual(fixture.defaults.writeCount("browser.session.v1") - sessionWrites, 1)
        XCTAssertEqual(fixture.defaults.writeCount("browser.recentlyClosed.v1") - recentWrites, 1)
        XCTAssertEqual(try fixture.read([BrowserFixture.Tab].self, key: "browser.session.v1").map(\.selected),
                       [nil, true])

        let removed = try XCTUnwrap(browser.recentlyClosed.first)
        browser.removeClosed([removed.id])
        browser.noteLeaving()
        XCTAssertEqual(fixture.browser().recentlyClosed.map(\.url), pages[11...19].reversed().compactMap(\.url))
        browser.clearClosed()
        browser.undoClose()
        browser.reopen(removed)
        browser.noteLeaving()
        let restored = fixture.browser()
        XCTAssertEqual(restored.tabs.map(\.url), [pages[0].url, pages[21].url])
        XCTAssertTrue(restored.recentlyClosed.isEmpty)
    }

    func testOnlyDisplayedRestoredPagesLoadAndOnlyAnIntentionalVisitChangesHistory() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { path in
            if path == "/icon.png" {
                let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG1sAAAAASUVORK5CYII="
                return ("image/png", Data(base64Encoded: png) ?? Data())
            }
            let html = "<title>Page \(path)</title><link rel='apple-touch-icon' href='/icon.png'>"
            return ("text/html", Data(html.utf8))
        }
        let frontURL = try local.url("/front")
        let backgroundURL = try local.url("/background")
        let splitURL = try local.url("/split")
        let seeded = [
            HistoryEntry(title: "Saved background", url: backgroundURL,
                         lastVisitedAt: Date(timeIntervalSince1970: 1_700_000_000), visitCount: 3),
            HistoryEntry(title: "Saved front", url: frontURL,
                         lastVisitedAt: Date(timeIntervalSince1970: 1_699_000_000), visitCount: 2)
        ]
        try fixture.write(seeded, key: "browser.history.v1")
        try fixture.write([
            BrowserFixture.Tab(title: "Front", url: frontURL, group: nil, selected: true),
            BrowserFixture.Tab(title: "Background", url: backgroundURL, group: nil, selected: nil),
            BrowserFixture.Tab(title: "Split", url: splitURL, group: nil, selected: nil)
        ], key: "browser.session.v1")
        let browser = fixture.browser()
        defer { browser.noteLeaving() }
        await browser.prepareContentRules()
        let front = try XCTUnwrap(browser.selectedTab)
        let background = try XCTUnwrap(browser.tabs.first { $0.url == backgroundURL })
        let companion = try XCTUnwrap(browser.tabs.first { $0.url == splitURL })

        await completedNavigation(of: front) { _ = front.displayWebView() }
        XCTAssertEqual(local.count("/front"), 1)
        XCTAssertNil(background.loadedWebView)
        XCTAssertNil(companion.loadedWebView)
        XCTAssertEqual(local.count("/background"), 0)
        XCTAssertEqual(local.count("/split"), 0)
        XCTAssertEqual(browser.history, seeded)

        browser.openInSplitView(companion)
        await completedNavigation(of: companion) { _ = companion.displayWebView() }
        XCTAssertEqual(local.count("/split"), 1)
        browser.select(background)
        await completedNavigation(of: background) { _ = background.displayWebView() }
        XCTAssertEqual(local.count("/background"), 1)
        XCTAssertEqual(browser.history, seeded)

        await completedNavigation(of: background) { background.load(backgroundURL) }
        XCTAssertEqual(local.count("/background"), 2)
        XCTAssertEqual(browser.history.first?.visitCount, 4)
        XCTAssertEqual(browser.history.first?.url, backgroundURL)
        XCTAssertEqual(browser.history.last, seeded.last)
    }

    func testRestoresAllRegularTabsAndKeepsTheFrontTab() throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let groups = [TabGroup(name: "First group"), TabGroup(name: "Second group")]
        let pages = (1...25).map { index in
            BrowserFixture.Tab(title: "Saved page \(index)", url: URL(string: "about:blank#page\(index)"),
                               group: index.isMultiple(of: 2) ? groups[0].id : groups[1].id,
                               selected: index == 25 ? true : nil)
        }
        try fixture.write(groups, key: "browser.groups.v1")
        try fixture.write(pages, key: "browser.session.v1")

        let browser = fixture.browser()
        XCTAssertEqual(browser.tabs.map(\.url), pages.map(\.url))
        XCTAssertEqual(browser.tabs.map(\.title), pages.map(\.title))
        XCTAssertEqual(browser.tabs.map(\.group), pages.map(\.group))
        XCTAssertEqual(browser.selectedTab?.url, pages.last?.url)

        let privateTab = browser.newTab(isPrivate: true, select: false, url: URL(string: "about:blank#private"))
        XCTAssertTrue(privateTab.isPrivate)
        browser.noteLeaving()
        let saved = try fixture.read([BrowserFixture.Tab].self, key: "browser.session.v1")
        XCTAssertEqual(saved, pages)
        XCTAssertEqual(fixture.browser().selectedTab?.title, pages.last?.title)
    }
}

@MainActor
struct BrowserFixture {
    struct Tab: Codable, Equatable {
        let title: String
        let url: URL?
        let group: UUID?
        let selected: Bool?
        var pinned: Bool?
    }

    private let name = "XenonTests.\(UUID().uuidString)"
    let defaults: RecordingDefaults
    let directory: URL
    let ruleStore: WKContentRuleListStore

    init() throws {
        defaults = try XCTUnwrap(RecordingDefaults(suiteName: name))
        directory = FileManager.default.temporaryDirectory.appending(path: name)
        let rules = directory.appending(path: "Compiled")
        try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
        ruleStore = try XCTUnwrap(WKContentRuleListStore(url: rules))
        defaults.set(Date.distantFuture.timeIntervalSince1970, forKey: "xenon.filters.checked")
    }

    func browser(
        data: WKWebsiteDataStore = .nonPersistent(),
        filterLists: FilterLists? = nil,
        icons: SiteIcons? = nil,
        authenticateOwner: @escaping @MainActor (String) async -> Bool = { _ in false }
    ) -> BrowserStore {
        BrowserStore(
            defaults: defaults, cachesDirectory: directory, kagiToken: nil, websiteDataStore: data,
            siteIcons: icons ?? SiteIcons(directory: directory.appending(path: "Icons"), fetch: { _ in nil }),
            filterLists: filterLists ?? FilterLists(defaults: defaults, directory: directory.appending(path: "Fetched"),
                                                     bundled: [:], store: ruleStore),
            authenticateOwner: authenticateOwner
        )
    }

    func write(_ value: some Encodable, key: String) throws {
        defaults.set(try JSONEncoder().encode(value), forKey: key)
    }

    func read<T: Decodable>(_ type: T.Type, key: String) throws -> T {
        try JSONDecoder().decode(type, from: XCTUnwrap(defaults.data(forKey: key)))
    }

    func remove() {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: directory)
    }
}

extension XCTestCase {
    @MainActor func completedNavigation(of tab: BrowserTab, action: @escaping @MainActor () -> Void) async {
        let finished = expectation(description: "The browser processed the page's navigation")
        let record = tab.onNavigation
        tab.onNavigation = { tab, url, title, countsAsVisit in
            record?(tab, url, title, countsAsVisit)
            finished.fulfill()
        }
        action()
        await fulfillment(of: [finished], timeout: 15)
        tab.onNavigation = record
    }
}

final class RecordingDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var writes: [String: Int] = [:]
    private let fixtureName: String

    init?(suiteName: String) {
        fixtureName = suiteName
        super.init(suiteName: suiteName)
    }

    override func double(forKey key: String) -> Double {
        // The scheme's argument domain applies to the hosted app only.
        (persistentDomain(forName: fixtureName)?[key] as? NSNumber)?.doubleValue ?? 0
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        super.set(value, forKey: defaultName)
        lock.withLock { writes[defaultName, default: 0] += 1 }
    }

    func writeCount(_ key: String) -> Int { lock.withLock { writes[key, default: 0] } }
}
#endif
