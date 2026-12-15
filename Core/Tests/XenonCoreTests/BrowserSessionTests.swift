#if !SWIFT_PACKAGE && os(iOS)
import Combine
import Foundation
import SwiftUI
import UIKit
import WebKit
import XCTest
import os
@testable import Xenon
import XenonCore

@MainActor
final class BrowserSessionTests: XCTestCase {
    func testReconnectedWindowKeepsItsStartPageDeadlineUnlessALinkArrived() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set(5, forKey: BrowserRootView.startPageAfterKey)
        let first = await fixture.browser()
        let url = URL(string: "https://existing.example/")!
        first.open(url)
        first.noteBackgrounding()
        let returned = fixture.launch(sharing: first)
        returned.returnToForeground(at: .distantFuture)
        XCTAssertNil(returned.selectedTab?.url)
        XCTAssertEqual(returned.tabs.count, 2)
        returned.noteBackgrounding()
        let link = URL(string: "https://incoming.example/")!
        returned.open(link)
        returned.returnToForeground(at: .distantFuture)
        XCTAssertEqual(returned.selectedTab?.url, link)
        XCTAssertEqual(returned.tabOpenEvents, 0)
        await returned.noteLeaving().value
    }

    func testFallbackSessionKeepsAnIncomingAddressDuringRestore() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = fixture.launch(sceneID: "old", supportsMultipleScenes: false)
        let address = URL(string: "https://incoming.example/")!
        first.open(address)
        let next = fixture.launch(sceneID: "new", sharing: first)
        first.profile.discard(sceneID: "old")
        await next.finishRestoration()
        await first.finishRestoration()
        await next.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.tabs.map(\.url), [address])
    }

    func testChangingDesktopModeInAnotherWindowPreservesAnUnfinishedVisit() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let requested = expectation(description: "The document is waiting for its image")
        let release = DispatchGroup()
        release.enter()
        let local = try LocalPageFixture { path in
            if path == "/image", release.wait(timeout: .now()) == .timedOut {
                requested.fulfill()
                if release.wait(timeout: .now() + 15) != .success { XCTFail("Image never released") }
                return ("image/png", LocalPageFixture.pixel)
            }
            return ("text/html", Data("<title>Visit</title><img src='/image'>".utf8))
        }
        let first = await fixture.browser()
        let second = fixture.launch(sceneID: "other", sharing: first)
        await second.finishRestoration()
        await second.prepareContentRules()
        let page = try local.url("/page")
        let tab = try XCTUnwrap(second.selectedTab)
        tab.load(page)
        _ = tab.displayWebView()
        await fulfillment(of: [requested], timeout: 15)
        XCTAssertTrue(first.history.isEmpty)
        await completedNavigation(of: tab) {
            first.updateSite(for: page) { $0.desktop = true }
            release.leave()
        }
        await second.noteLeaving().value
        XCTAssertEqual(first.history.map(\.url), [page])
        XCTAssertEqual(first.history.first?.visitCount, 1)
    }

    func testReconnectingASettledWindowKeepsItsPrivatePaneInMemoryOnly() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = await fixture.browser()
        let main = try XCTUnwrap(first.selectedTab)
        let secret = first.newTab(isPrivate: true, select: false, url: URL(string: "about:blank#private"))
        first.openInSplitView(secret)
        await first.setPrivateLock(true)
        first.noteBackgrounding()
        await first.noteLeaving().value
        let next = fixture.launch(sharing: first)
        await next.finishRestoration()
        XCTAssertTrue(next.selectedTab === main)
        XCTAssertTrue(next.splitTab === secret)
        XCTAssertTrue(next.isLocked(secret))
        let cold = await fixture.browser()
        XCTAssertEqual(cold.tabs.map(\.url), [nil])
        XCTAssertNil(cold.splitTab)
    }

    func testUndoKeepsTheNewerBookmarkForTheSameDestination() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = await fixture.browser()
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        let page = URL(string: "https://saved.example/page#part")!
        first.toggleBookmark("Original", page)
        first.toggleBookmark("Original", page)
        let pending = try XCTUnwrap(first.notice)
        second.toggleBookmark("Newer", page)
        let newer = try XCTUnwrap(second.bookmarks.first)
        pending.perform(first)
        await first.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.bookmarks, [newer])
    }

    func testReconnectWhileWebKitIsLoadingRecordsTheVisitOnce() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Visit</title>".utf8)) }
        let url = try local.url("/visit")
        let first = await fixture.browser()
        await first.prepareContentRules()
        let tab = try XCTUnwrap(first.selectedTab)
        var connected: BrowserStore?
        await completedNavigation(of: tab) {
            tab.load(url)
            _ = tab.displayWebView()
            connected = fixture.launch(sharing: first)
        }
        let replacement = try XCTUnwrap(connected)
        await replacement.finishRestoration()
        await replacement.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.history.map(\.url), [url])
        XCTAssertEqual(reopened.history.first?.visitCount, 1)
        XCTAssertEqual(reopened.selectedTab?.url, url)
    }

    func testReconnectDuringRestoreKeepsTheIncomingLinkExactlyOnce() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let saved = URL(string: "https://saved.example/")!
        let link = URL(string: "https://incoming.example/")!
        try fixture.write([BrowserFixture.Tab(title: "Saved", url: saved, group: nil, selected: true)],
                          key: "browser.session.v1")
        let first = fixture.launch()
        first.open(link)
        // No suspension between connection, system delivery and reconnection.
        let next = fixture.launch(sharing: first)
        await next.finishRestoration()
        await first.finishRestoration()
        XCTAssertEqual(next.tabs.map(\.url), [saved, link])
        XCTAssertEqual(next.selectedTab?.url, link)
        await next.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.tabs.map(\.url), [saved, link])
        XCTAssertEqual(reopened.selectedTab?.url, link)
    }

    func testDiscardUsesTheSameSingleWindowSlotAsConnection() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = fixture.launch(sceneID: "system-id", supportsMultipleScenes: false)
        await first.finishRestoration()
        let url = URL(string: "https://saved.example/")!
        first.open(url)
        first.close(first.newTab(url: URL(string: "https://closed.example/")))
        await first.noteLeaving().value
        first.profile.discard(sceneID: "system-id")
        await first.profile.snapshots.finish()
        let reopened = fixture.launch(sceneID: "replacement", supportsMultipleScenes: false)
        await reopened.finishRestoration()
        XCTAssertEqual(reopened.tabs.map(\.url), [nil])
        XCTAssertTrue(reopened.recentlyClosed.isEmpty)
    }

    func testAnotherWindowCannotSaveUnderARenamedParent() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = await fixture.browser()
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        first.saveFolder("Old", under: [], replacing: nil)
        let old = try XCTUnwrap(second.folders.first)
        first.saveFolder("New", under: [], replacing: old)
        let renamed = [Bookmark.Folder("New")]
        second.saveFolder("Lost", under: old, replacing: nil)
        second.saveFolder("Child", under: renamed, replacing: nil)
        await second.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.folders, [renamed, renamed + [Bookmark.Folder("Child")]])
    }

    func testFolderRenameRevokesBookmarkUndoWithTheOldPath() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = await fixture.browser()
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        first.saveFolder("Old", under: [], replacing: nil)
        var page = Bookmark(title: "Saved", url: URL(string: "https://saved.example/")!)
        page.path = try XCTUnwrap(first.folders.first)
        second.keepBookmark(page)
        second.removeBookmark(page)
        try XCTUnwrap(second.notice).perform(second)
        XCTAssertEqual(first.bookmarks, [page])
        second.removeBookmark(page)
        let undo = try XCTUnwrap(second.notice)
        first.saveFolder("New", under: [], replacing: page.path)
        XCTAssertNil(second.notice)
        undo.perform(second)
        await first.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertTrue(reopened.bookmarks.isEmpty)
    }

    func testFallbackReplacementTakesPendingGroupsTabsAndClosuresAwayFromTheOldStore() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let old = fixture.launch(sceneID: "original", supportsMultipleScenes: false)
        await old.finishRestoration()
        old.newGroup(named: "Work")
        let group = try XCTUnwrap(old.currentGroup)
        let page = URL(string: "https://work.example/")!
        let closed = URL(string: "https://closed.example/")!
        old.newTab(url: page)
        old.close(old.newTab(select: false, url: closed))
        // A different system session inherits the single-window slot before the writer runs.
        let replacement = fixture.launch(sceneID: "replacement", sharing: old)
        await replacement.finishRestoration()
        XCTAssertEqual(replacement.currentGroup, group)
        XCTAssertEqual(replacement.groups.map(\.id), [group])
        XCTAssertEqual(replacement.recentlyClosed.map(\.url), [closed])
        XCTAssertEqual(replacement.selectedTab?.url, page)
        let latest = URL(string: "https://latest.example/")!
        replacement.newTab(url: latest)
        old.newTab(url: URL(string: "https://late.example/"))
        await old.noteLeaving().value
        await replacement.noteLeaving().value
        let reopened = await fixture.browser()
        XCTAssertEqual(reopened.selectedTab?.url, latest)
        XCTAssertEqual(reopened.currentGroup, group)
    }

    func testPrivateLockChangeReachesEveryWindowWithoutSharingTheUnlock() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = await fixture.browser()
        let second = fixture.launch(sceneID: "second", sharing: first)
        await second.finishRestoration()
        let tab = second.newTab(isPrivate: true, url: URL(string: "about:blank#private"))
        var invalidated = false
        let changes = second.objectWillChange.sink { invalidated = true }
        defer { changes.cancel() }
        await first.setPrivateLock(true)
        XCTAssertTrue(invalidated, "The visible private page must redraw when another window enables the lock")
        XCTAssertTrue(second.isLocked(tab))
        XCTAssertFalse(first.privateIsLocked)
        await second.noteLeaving().value
    }

    func testDiscardingAWindowRetiresPendingSavesWithoutClosingItsNeighbor() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = fixture.launch(sceneID: "first")
        let second = fixture.launch(sceneID: "second", sharing: first)
        await first.finishRestoration()
        await second.finishRestoration()
        let retained = URL(string: "https://retained.example/")!
        first.newTab(url: URL(string: "https://closed.example/"))
        first.profile.discard(sceneID: "first")
        await first.noteLeaving().value
        second.open(retained)
        await second.noteLeaving().value
        XCTAssertNil(fixture.defaults.data(forKey: "browser.session.v1"))
        let restored = fixture.launch(sceneID: "second")
        await restored.finishRestoration()
        XCTAssertEqual(restored.tabs.map(\.url), [retained])
    }

    func testDiscardForConnectedSceneLeavesItsWindowLiveAndLoading() async throws {
        let application = UIApplication.shared
        let scene = try XCTUnwrap(application.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let delegate = try XCTUnwrap(application.delegate)
        let window = BrowserApplication.profile.connect(scene.session.persistentIdentifier)
        await window.finishRestoration()
        XCTAssertTrue(BrowserApplication.profile.windows.contains(window))

        delegate.application?(application, didDiscardSceneSessions: [scene.session])

        XCTAssertTrue(BrowserApplication.profile.windows.contains(window),
                      "A late discard for a connected scene must not retire its live window")

        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Kept</title>".utf8)) }
        let page = try local.url("/kept")
        let previousSelection = window.selectedTabID
        let tab = window.newTab(isPrivate: true, select: false)
        defer {
            window.close(tab)
            window.selectedTabID = previousSelection
        }
        await window.prepareContentRules()
        await completedNavigation(of: tab) {
            tab.load(page)
            _ = tab.displayWebView()
        }
        XCTAssertEqual(local.count("/kept"), 1)
        XCTAssertNil(tab.lastError)
        XCTAssertEqual(tab.url, page)
    }

    func testDiscardForUnconnectedSessionRemovesSavedStateAndKeepsConnectedSession() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let live = fixture.launch(sceneID: "connected")
        let gone = fixture.launch(sceneID: "gone", sharing: live)
        await live.finishRestoration()
        await gone.finishRestoration()

        gone.newGroup(named: "Work")
        gone.open(URL(string: "https://gone.example/")!)
        gone.close(gone.newTab(select: false, url: URL(string: "https://closed.example/")!))
        await gone.noteLeaving().value
        let pictureFile = fixture.directory.appending(path: "LaunchPicture.gone.jpg")
        try LocalPageFixture.pixel.write(to: pictureFile)
        let pictureKey = "browser.launchPicture.v1.gone"
        fixture.defaults.set(Data(#"{"url":"https://gone.example/","top":120}"#.utf8), forKey: pictureKey)
        XCTAssertNotNil(fixture.defaults.data(forKey: "browser.session.v1.gone"))
        XCTAssertNotNil(fixture.defaults.data(forKey: "browser.groups.v1.gone"))
        XCTAssertNotNil(fixture.defaults.data(forKey: "browser.recentlyClosed.v1.gone"))
        XCTAssertNotNil(fixture.defaults.data(forKey: pictureKey))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pictureFile.path))

        BrowserApplication.discard(sceneIDs: ["connected", "gone"], connected: ["connected"], in: live.profile)
        await live.profile.snapshots.finish()

        XCTAssertTrue(live.profile.windows.contains(live))
        XCTAssertFalse(live.profile.windows.contains(gone))
        XCTAssertNil(fixture.defaults.data(forKey: "browser.session.v1.gone"))
        XCTAssertNil(fixture.defaults.data(forKey: "browser.groups.v1.gone"))
        XCTAssertNil(fixture.defaults.data(forKey: "browser.recentlyClosed.v1.gone"))
        XCTAssertNil(fixture.defaults.data(forKey: pictureKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pictureFile.path))

        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Live</title>".utf8)) }
        let page = try local.url("/live")
        let tab = try XCTUnwrap(live.selectedTab)
        await live.prepareContentRules()
        await completedNavigation(of: tab) {
            tab.load(page)
            _ = tab.displayWebView()
        }
        XCTAssertEqual(local.count("/live"), 1)
        XCTAssertNil(tab.lastError)
        XCTAssertEqual(tab.url, page)
    }

    func testWindowsRestoreTheirOwnSelectionAndImportTheOldSessionOnce() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let legacy = URL(string: "https://old.example/")!
        let other = URL(string: "https://other.example/")!
        let link = URL(string: "https://incoming.example/")!
        try fixture.write([BrowserFixture.Tab(title: "Old", url: legacy, group: nil, selected: true)],
                          key: "browser.session.v1")
        let first = fixture.launch(sceneID: "first")
        let second = fixture.launch(sceneID: "second", sharing: first)
        await first.finishRestoration()
        await second.finishRestoration()
        XCTAssertEqual(first.selectedTab?.url, legacy)
        XCTAssertEqual(second.tabs.map(\.url), [nil], "A second window must start fresh")
        second.open(link)
        first.newTab(select: false, url: other)
        second.newTab(url: other)
        first.newTab(isPrivate: true, select: false, url: URL(string: "https://secret.example/"))
        first.toggleSplitView()
        second.perform(.previousTab, in: try XCTUnwrap(second.selectedTab))
        XCTAssertNil(second.splitTab)
        XCTAssertEqual(first.splitTab?.url, other)
        let saving = second.noteLeaving()
        await first.noteLeaving().value
        await saving.value

        // Reconnect in the opposite order. Neither connection order nor the last writer owns both sessions.
        let right = fixture.launch(sceneID: "second")
        let left = fixture.launch(sceneID: "first", sharing: right)
        await right.finishRestoration()
        await left.finishRestoration()
        XCTAssertEqual(right.tabs.map(\.url), [link, other])
        XCTAssertEqual(right.selectedTab?.url, link)
        XCTAssertEqual(left.tabs.map(\.url), [legacy, other])
        XCTAssertEqual(left.selectedTab?.url, legacy)
    }

    func testT3VisitOffersTheThemeOnceWithoutChangingTheIcon() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let tab = try XCTUnwrap(browser.selectedTab)
        let url = URL(string: "https://t3.codes/")!
        let other = browser.newTab(isPrivate: true, select: false)
        other.onNavigation?(other, url, "T3 Code", true)
        tab.onNavigation?(tab, url, "Reconstructed", false)
        for link in ["https://t3.codes.example/", "https://example.test/t3.codes", "http://t3.codes/"] {
            tab.onNavigation?(tab, URL(string: link)!, "Other site", true)
        }
        XCTAssertNil(browser.notice)
        XCTAssertFalse(browser.profile.support.offers(.t3))
        XCTAssertFalse(browser.profile.support.availableIcons(in: .bundled).icons.contains { $0.id == "XeIcon" })
        let icon = UIApplication.shared.alternateIconName
        fixture.defaults.set("Gold", forKey: XenonTheme.Collection.groundKey)
        browser.toggleBookmark("Example", URL(string: "https://example.test/")!)
        let undo = try XCTUnwrap(browser.notice)
        tab.onNavigation?(tab, url, "T3 Code", true)
        XCTAssertEqual(browser.notice?.id, undo.id, "The page prompt must leave the bookmark undo in place")
        XCTAssertEqual(tab.offeredTheme, .t3, "A first visit should offer the T3 Code theme")
        XCTAssertNil(other.offeredTheme)
        let restored = SupportStore(defaults: fixture.defaults)
        XCTAssertTrue(restored.offers(.t3))
        XCTAssertTrue(restored.availableIcons(in: .bundled).icons.contains { $0.id == "XeIcon" })
        XCTAssertFalse(restored.active)
        XCTAssertFalse(restored.unlockAppearance(for: url), "The unlock persists across launches")
        XCTAssertNil(fixture.defaults.string(forKey: XenonTheme.Collection.themeKey))
        XCTAssertEqual(fixture.defaults.string(forKey: XenonTheme.Collection.groundKey), "Gold")
        tab.acceptThemeOffer()
        XCTAssertNil(tab.offeredTheme)
        tab.onNavigation?(tab, url, "T3 Code", true)
        XCTAssertNil(tab.offeredTheme, "A return visit must not prompt again")
        XCTAssertEqual(fixture.defaults.string(forKey: XenonTheme.Collection.themeKey), "T3 Code")
        XCTAssertNil(fixture.defaults.string(forKey: XenonTheme.Collection.groundKey))
        XCTAssertEqual(UIApplication.shared.alternateIconName, icon)
    }

    func testWindowsShareLiveLibraryEditsAndPreferences() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = fixture.launch(sceneID: "first")
        let second = fixture.launch(sceneID: "second", sharing: first)
        await first.finishRestoration()
        await second.finishRestoration()
        let url = URL(string: "https://shared.example/")!
        first.toggleBookmark("Saved", url)
        XCTAssertTrue(second.isBookmarked(url))
        second.preferences.searchEngine = .brave
        XCTAssertEqual(first.preferences.searchEngine, .brave)
        let tab = try XCTUnwrap(second.selectedTab)
        tab.onNavigation?(tab, url, "Visited", true)
        XCTAssertEqual(first.history.first?.url, url)
        first.clearHistory()
        XCTAssertTrue(second.history.isEmpty)
        await first.noteLeaving().value
        await second.noteLeaving().value
    }

    func testRendererLossBeforeFirstPaintOffersRecoveryWithoutReplayingThePage() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let page = try XCTUnwrap(URL(string: "https://restore.example/"))
        try fixture.write([BrowserFixture.Tab(title: "Restore", url: page, group: nil, selected: true)],
                          key: "browser.session.v1")
        let browser = await fixture.browser()
        let tab = try XCTUnwrap(browser.selectedTab)
        tab.showAtLaunch(UIImage(), scrolledTo: 10)
        let view = tab.displayWebView()
        tab.webViewWebContentProcessDidTerminate(view)
        XCTAssertTrue(tab.hasDrawn)
        XCTAssertNil(tab.launchPicture)
        XCTAssertNotNil(tab.lastError)
        XCTAssertEqual(tab.pageError?.kind, .crashed)
        XCTAssertTrue(tab.canRetryFailedNavigation)
        XCTAssertFalse(view.isLoading)
        XCTAssertTrue(browser.history.isEmpty)
        tab.load(URL(string: "about:blank")!)
        XCTAssertNil(tab.lastError)
        XCTAssertNil(tab.pageError)
        XCTAssertEqual(tab.url?.absoluteString, "about:blank")
    }

    func testInterruptedFirstNavigationRetiresItsCover() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let tab = await fixture.browser().newTab(url: URL(string: "https://waiting.example/"))
        let view = tab.displayWebView()
        tab.showAtLaunch(UIImage(), scrolledTo: 0)
        tab.webView(view, didFailProvisionalNavigation: nil, withError: URLError(.cancelled))
        XCTAssertNil(tab.launchPicture)
        XCTAssertTrue(tab.hasDrawn)
        XCTAssertNotNil(tab.lastError)
        XCTAssertEqual(tab.title, "waiting.example", "The failed tab must be identifiable in Tabs")
    }

    func testSceneChangeReturnsBeforeSnapshotObserversRun() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let key = "browser.session.v1"
        let saved = expectation(description: "The latest tab reached defaults")
        let last = try XCTUnwrap(URL(string: "about:blank#last"))
        let observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: fixture.defaults)
            .first { @Sendable in
                guard let data = ($0.object as? UserDefaults)?.data(forKey: key) else { return false }
                return String(decoding: data, as: UTF8.self).contains("#last")
            }.sink { @Sendable _ in saved.fulfill() }
        defer { observer.cancel() }
        browser.newTab(url: URL(string: "about:blank#first"))
        browser.noteLeaving()
        browser.noteBackgrounding()
        browser.newTab(url: last)
        browser.noteLeaving()
        XCTAssertEqual(fixture.defaults.writeCount(key), 0, "Scene changes must return without draining the writer")
        await fulfillment(of: [saved], timeout: 15)
        XCTAssertEqual(try fixture.read([BrowserFixture.Tab].self, key: key).last?.url, last)
    }

    func testLaunchDoesNotReadTheLibraryOnMain() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = fixture.launch()
        XCTAssertNotNil(browser.selectedTab)
        await browser.finishRestoration()
        XCTAssertFalse(fixture.defaults.readLibraryOnMain)
    }

    func testAddressAndSplitRemainUsableWhileTheLibraryIsHeld() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let first = URL(string: "https://first.example/")!
        let second = URL(string: "https://second.example/")!
        try fixture.write([Bookmark(title: "First", url: first)], key: "browser.bookmarks.v1")
        try fixture.write([HistoryEntry(title: "First", url: first)], key: "browser.history.v1")
        let started = expectation(description: "Library read is waiting")
        let release = DispatchSemaphore(value: 0)
        fixture.defaults.beforeLibraryRead = {
            started.fulfill()
            if release.wait(timeout: .now() + 15) != .success { XCTFail("Controls waited on storage") }
        }
        let browser = fixture.launch()
        await fulfillment(of: [started], timeout: 15)
        XCTAssertFalse(browser.startPageReady, "The start page must not draw before its favorites and history are read")
        let front = try XCTUnwrap(browser.selectedTab)
        let other = browser.newTab(isPrivate: true, select: false, url: first)
        browser.openInSplitView(other)
        browser.navigate(second.absoluteString, in: front)
        browser.toggleBookmark(for: front)
        browser.clearHistory()
        let saving = browser.noteLeaving()
        browser.select(other)
        XCTAssertTrue(browser.splitTab === front)
        XCTAssertEqual(front.url, second)
        browser.close(other)
        XCTAssertTrue(browser.selectedTab === front)
        release.signal()
        await saving.value
        let pages = try fixture.read([Bookmark].self, key: "browser.bookmarks.v1")
        XCTAssertEqual(pages.map(\.url), [second, first])
        XCTAssertTrue(try fixture.read([HistoryEntry].self, key: "browser.history.v1").isEmpty)
        XCTAssertEqual(try fixture.read([BrowserFixture.Tab].self, key: "browser.session.v1").map(\.url), [second])
    }

    func testAWindowsStartPageWaitsForItsOwnSavedTabs() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let page = try XCTUnwrap(URL(string: "https://front.example/"))
        try fixture.write([BrowserFixture.Tab(title: "Front", url: page, group: nil, selected: true)],
                          key: "browser.session.v1")
        let reading = expectation(description: "The saved tabs are being read")
        reading.assertForOverFulfill = false
        let held = DispatchGroup()
        held.enter()
        fixture.defaults.beforeSessionRead = {
            reading.fulfill()
            if held.wait(timeout: .now() + 15) != .success { XCTFail("The saved tabs were never released") }
        }
        let browser = fixture.launch()
        await fulfillment(of: [reading], timeout: 15)
        // Another window of the profile is ready, so this one still owes only its own saved tabs.
        let other = fixture.launch(sceneID: "other", sharing: browser)
        await other.finishRestoration()
        XCTAssertTrue(other.startPageReady)
        XCTAssertNil(browser.selectedTab?.url)
        XCTAssertFalse(browser.startPageReady, "The placeholder must not draw a start page a website is about to replace")
        var readyAtSwap: Bool?
        let swap = browser.$tabs.dropFirst().first().sink { _ in readyAtSwap = browser.startPageReady }
        defer { swap.cancel() }
        held.leave()
        await browser.finishRestoration()
        XCTAssertEqual(readyAtSwap, false)
        XCTAssertEqual(browser.tabs.map(\.url), [page])
        XCTAssertEqual(browser.selectedTab?.url, page)
        XCTAssertTrue(browser.startPageReady)
    }

    func testTheStartPageIsReadyOnceItsKeptIconsAndPicturesAreInMemory() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let directory = fixture.directory.appending(path: "Icons")
        let kept = SiteIconStore(directory: directory)
        kept.keep(LocalPageFixture.pixel, for: "favorite.example")
        kept.keep(LocalPageFixture.pixel, for: "visited.example")
        let photo = LocalPageFixture.pixel
        try fixture.write([QuickLink(title: "Favorite", address: "https://favorite.example"),
                           QuickLink(title: "Photo", address: "https://photo.example", icon: .picture(photo))],
                          key: "browser.shortcuts.v1")
        try fixture.write(["https://visited.example/", "https://unkept.example/"].map {
            HistoryEntry(title: $0, url: try XCTUnwrap(URL(string: $0)))
        }, key: "browser.history.v1")
        let icons = SiteIcons(directory: directory) { url in
            XCTFail("The start page waited on \(url)")
            return nil
        }
        let browser = fixture.launch(icons: icons)
        let ready = expectation(description: "The start page is ready")
        var shown: (favorite: UIImage?, visited: UIImage?, unkept: UIImage?, photo: UIImage?)?
        let observer = browser.$startPageReady.first { $0 }.sink { _ in
            shown = (icons.kept(for: "favorite.example"), icons.kept(for: "visited.example"),
                     icons.kept(for: "unkept.example"), icons.picture(for: photo))
            ready.fulfill()
        }
        defer { observer.cancel() }
        await fulfillment(of: [ready], timeout: 15)
        await browser.finishRestoration()
        XCTAssertNotNil(shown?.favorite, "A favorite's kept icon must be in memory when the page is drawn")
        XCTAssertNotNil(shown?.visited, "A card's kept icon must be in memory when the page is drawn")
        XCTAssertNotNil(shown?.photo, "A favorite's chosen picture must be decoded when the page is drawn")
        XCTAssertNil(shown?.unkept)
    }

    /// One more visit than a single read of the device brings in, each with a kept icon.
    private func keptVisits(in fixture: BrowserFixture) throws -> (icons: SiteIcons, sites: [String]) {
        let directory = fixture.directory.appending(path: "Icons")
        let kept = SiteIconStore(directory: directory)
        let sites = (0...SiteIcons.batch).map { "visit\($0).example" }
        for site in sites { kept.keep(LocalPageFixture.pixel, for: site) }
        try fixture.write(sites.map { HistoryEntry(title: $0, url: try XCTUnwrap(URL(string: "https://\($0)/"))) },
                          key: "browser.history.v1")
        return (SiteIcons(directory: directory) { url in
            XCTFail("A library list asked \(url) for an icon")
            return nil
        }, sites)
    }

    func testLaunchBringsInTheKeptIconsOfALibraryListsFirstRows() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let (icons, sites) = try keptVisits(in: fixture)
        _ = await fixture.browser(icons: icons)
        XCTAssertNotNil(icons.kept(for: sites[SiteIcons.batch - 1]))
        XCTAssertNil(icons.kept(for: sites[SiteIcons.batch]), "Rows further down wait until their list is opened")
    }

    func testOpeningALibraryListBringsInTheKeptIconsOfItsLaterRows() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let (icons, sites) = try keptVisits(in: fixture)
        let browser = await fixture.browser(icons: icons)
        await browser.warmIcons(in: .history)
        XCTAssertNotNil(icons.kept(for: sites[SiteIcons.batch]))
    }

    func testKeychainDoesNotGateOrdinaryNavigationOrPrivateLocking() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let started = expectation(description: "The Keychain read is waiting")
        let release = DispatchSemaphore(value: 0)
        let token = UUID().uuidString
        let session = KagiSession(read: {
            XCTAssertFalse(Thread.isMainThread)
            started.fulfill()
            if release.wait(timeout: .now() + 15) != .success { XCTFail("Controls waited on Keychain") }
            return token
        }, write: { _ in })
        let browser = fixture.launch(kagi: session)
        await fulfillment(of: [started], timeout: 15)
        let tab = try XCTUnwrap(browser.selectedTab)
        browser.navigate("https://ordinary.example/", in: tab)
        let secret = browser.newTab(isPrivate: true, select: false)
        await browser.setPrivateLock(true)
        browser.noteBackgrounding()
        XCTAssertTrue(browser.isLocked(secret))
        XCTAssertEqual(tab.url?.host, "ordinary.example")
        release.signal()
        await browser.finishRestoration()
        XCTAssertEqual(browser.kagiToken, token)
        XCTAssertTrue(browser.isLocked(secret))
    }

    func testNativeDeadlineRetiresCoverWithoutAWebKitReply() async throws {
        let clock = CoverClock()
        let tab = BrowserTab(url: URL(string: "https://waiting.example/"), restoring: true,
                             clock: clock, websiteDataStore: .nonPersistent())
        tab.showAtLaunch(UIImage(), scrolledTo: 20)
        let revealed = expectation(description: "The native cover ended")
        let observer = tab.$hasDrawn.first(where: { $0 }).sink { _ in revealed.fulfill() }
        defer { observer.cancel() }
        let view = tab.displayWebView()
        await fulfillment(of: [clock.started], timeout: 15)
        XCTAssertNotNil(tab.launchPicture)
        clock.advance()
        await fulfillment(of: [revealed], timeout: 15)
        XCTAssertNil(tab.launchPicture)
        XCTAssertTrue(tab.canRetryFailedNavigation)
        XCTAssertEqual(tab.pageError?.kind, .timedOut)
        XCTAssertEqual(tab.pageError?.allowsMiniGame, true)
        XCTAssertFalse(view.isLoading, "The deadline must not bypass pending privacy rules")
    }

    func testSupersededFailuresAndDownloadsCannotRetireAReplacement() throws {
        let tab = BrowserTab(websiteDataStore: .nonPersistent())
        let view = tab.displayWebView()
        let old = try XCTUnwrap(view.loadHTMLString("Old", baseURL: nil))
        tab.webView(view, didStartProvisionalNavigation: old)
        let replacement = try XCTUnwrap(view.loadHTMLString("New", baseURL: nil))
        tab.webView(view, didStartProvisionalNavigation: replacement)
        let handoff = NSError(domain: "WebKitErrorDomain", code: 102)
        tab.webView(view, didFailProvisionalNavigation: old, withError: handoff)
        XCTAssertFalse(tab.hasDrawn)
        XCTAssertNil(tab.lastError)
        tab.webView(view, didFailProvisionalNavigation: replacement, withError: handoff)
        XCTAssertTrue(tab.hasDrawn)
        XCTAssertNotNil(tab.lastError)
    }

    func testBackgroundedRestoreDefersLoadingUntilReturnToForeground() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Restored</title>".utf8)) }
        let restoredURL = try local.url("/restored")
        try fixture.write([BrowserFixture.Tab(title: "Restored", url: restoredURL, group: nil, selected: true)],
                          key: "browser.session.v1")
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let tab = try XCTUnwrap(browser.selectedTab)
        browser.noteBackgrounding()

        let view = tab.displayWebView()
        XCTAssertEqual(local.count("/restored"), 0, "A backgrounded scene must not start restored network loads")
        XCTAssertFalse(view.isLoading)
        XCTAssertNil(tab.lastError)

        await completedNavigation(of: tab) { browser.returnToForeground() }
        XCTAssertEqual(local.count("/restored"), 1)
        XCTAssertNil(tab.lastError)
        XCTAssertTrue(browser.history.isEmpty, "Resuming a restored tab must not record a duplicate history visit")
        await browser.noteLeaving().value
    }

    func testNativeDeadlineRetiresCoverWithoutAbortingAnActiveLoad() async throws {
        let requested = expectation(description: "The slow page request reached the local fixture")
        let release = DispatchGroup()
        release.enter()
        var released = false
        let releaseOnce = {
            guard !released else { return }
            released = true
            release.leave()
        }
        defer { releaseOnce() }
        let local = try LocalPageFixture { path in
            if path == "/slow", release.wait(timeout: .now()) == .timedOut {
                requested.fulfill()
                if release.wait(timeout: .now() + 15) != .success { XCTFail("Slow page never released") }
            }
            return ("text/html", Data("<title>Slow Page</title><body style='height:2000px'>Slow</body>".utf8))
        }
        let slowURL = try local.url("/slow")
        let clock = CoverClock()
        let tab = BrowserTab(url: slowURL, restoring: true, clock: clock, websiteDataStore: .nonPersistent())
        tab.configurePrivacy(ruleList: nil, filters: [], settings: PrivacySettings())
        tab.showAtLaunch(UIImage(), scrolledTo: 120)
        let revealed = expectation(description: "The native cover retired while loading continued")
        let observer = tab.$hasDrawn.first(where: { $0 }).sink { _ in revealed.fulfill() }
        defer { observer.cancel() }

        let view = tab.displayWebView()
        let hostWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        let host = try XCTUnwrap(hostWindow)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        host.addSubview(view)
        defer { view.removeFromSuperview() }
        view.layoutIfNeeded()
        await fulfillment(of: [clock.started, requested], timeout: 15)
        clock.advance()
        await fulfillment(of: [revealed], timeout: 15)

        XCTAssertNil(tab.launchPicture)
        XCTAssertNil(tab.lastError, "The cover deadline must not fail an active network navigation")
        XCTAssertTrue(view.isLoading)

        let scrolled = expectation(description: "Saved scroll position was restored after early cover retirement")
        let scrollObserver = view.scrollView.publisher(for: \.contentOffset)
            .first(where: { $0.y > 0 })
            .sink { _ in scrolled.fulfill() }
        defer { scrollObserver.cancel() }
        await completedNavigation(of: tab) { releaseOnce() }
        await fulfillment(of: [scrolled], timeout: 15)
        XCTAssertNil(tab.lastError)
        XCTAssertEqual(tab.url, slowURL)
        XCTAssertGreaterThan(view.scrollView.contentOffset.y, 0,
                             "Retiring the cover before commit must still restore the saved scroll position")
    }

    func testBackgroundInterruptedNavigationRecoversOnceOnReturnToForeground() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let firstRequested = expectation(description: "The first load is in flight before backgrounding")
        let secondRequested = expectation(description: "The second load is in flight before backgrounding")
        final class HeldPaths: @unchecked Sendable {
            private let lock = NSLock()
            private var paths: Set<String> = ["/first", "/second"]
            func take(_ path: String) -> Bool { lock.withLock { paths.remove(path) != nil } }
        }
        let heldPaths = HeldPaths()
        let firstRelease = DispatchGroup()
        firstRelease.enter()
        let secondRelease = DispatchGroup()
        secondRelease.enter()
        var releasedFirst = false
        var releasedSecond = false
        let releaseFirst = {
            guard !releasedFirst else { return }
            releasedFirst = true
            firstRelease.leave()
        }
        let releaseSecond = {
            guard !releasedSecond else { return }
            releasedSecond = true
            secondRelease.leave()
        }
        defer {
            releaseFirst()
            releaseSecond()
        }
        let local = try LocalPageFixture { path in
            let shouldHold = heldPaths.take(path)
            if shouldHold, path == "/first" {
                firstRequested.fulfill()
                if firstRelease.wait(timeout: .now() + 15) != .success { XCTFail("First page never released") }
            } else if shouldHold, path == "/second" {
                secondRequested.fulfill()
                if secondRelease.wait(timeout: .now() + 15) != .success { XCTFail("Second page never released") }
            }
            return ("text/html", Data("<title>Recovered</title>".utf8))
        }
        let firstURL = try local.url("/first")
        let secondURL = try local.url("/second")
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()

        let firstNav = try XCTUnwrap(view.load(URLRequest(url: firstURL)))
        tab.webView(view, didStartProvisionalNavigation: firstNav)
        await fulfillment(of: [firstRequested], timeout: 15)
        browser.noteBackgrounding()
        tab.webView(view, didFailProvisionalNavigation: firstNav,
                    withError: URLError(.networkConnectionLost, userInfo: [NSURLErrorFailingURLErrorKey: firstURL]))
        XCTAssertNil(tab.lastError, "A background connection drop must defer instead of stranding the tab on an error")
        XCTAssertEqual(local.count("/first"), 1)

        releaseFirst()
        await completedNavigation(of: tab) { browser.returnToForeground() }
        XCTAssertNil(tab.lastError)
        XCTAssertEqual(local.count("/first"), 2)

        // A queued failure delivered just after returning to foreground retries once, then surfaces real errors.
        let secondNav = try XCTUnwrap(view.load(URLRequest(url: secondURL)))
        tab.webView(view, didStartProvisionalNavigation: secondNav)
        await fulfillment(of: [secondRequested], timeout: 15)
        browser.noteBackgrounding()
        browser.returnToForeground()
        await completedNavigation(of: tab) {
            tab.webView(view, didFailProvisionalNavigation: secondNav,
                        withError: URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: secondURL]))
            releaseSecond()
        }
        XCTAssertNil(tab.lastError)
        XCTAssertEqual(local.count("/second"), 2)

        let foregroundFailNav = try XCTUnwrap(view.load(URLRequest(url: secondURL)))
        tab.webView(view, didStartProvisionalNavigation: foregroundFailNav)
        tab.webView(view, didFailProvisionalNavigation: foregroundFailNav,
                    withError: URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: secondURL]))
        XCTAssertNotNil(tab.lastError, "A genuine foreground failure must still show recovery immediately")
        await browser.noteLeaving().value
    }

    func testBackgroundWebContentTerminationRecoversVisibleTabAndDefersHiddenTab() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { path in
            ("text/html", Data("<title>\(path)</title>".utf8))
        }
        let frontURL = try local.url("/front")
        let hiddenURL = try local.url("/hidden")
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let hidden = browser.newTab(url: hiddenURL)
        await completedNavigation(of: hidden) { _ = hidden.displayWebView() }
        let front = browser.newTab(url: frontURL)
        await completedNavigation(of: front) { _ = front.displayWebView() }
        let frontView = try XCTUnwrap(front.loadedWebView)
        let hiddenView = try XCTUnwrap(hidden.loadedWebView)
        XCTAssertEqual(browser.history.first(where: { $0.url == frontURL })?.visitCount, 1)
        XCTAssertEqual(browser.history.first(where: { $0.url == hiddenURL })?.visitCount, 1)

        browser.noteBackgrounding()
        front.webViewWebContentProcessDidTerminate(frontView)
        hidden.webViewWebContentProcessDidTerminate(hiddenView)
        XCTAssertNil(front.lastError)
        XCTAssertNil(hidden.lastError)
        XCTAssertEqual(local.count("/front"), 1, "Must not reload while backgrounded")
        XCTAssertEqual(local.count("/hidden"), 1, "Must not reload hidden tabs while backgrounded")

        await completedNavigation(of: front) { browser.returnToForeground() }
        XCTAssertNil(front.lastError)
        XCTAssertEqual(local.count("/front"), 2)
        XCTAssertEqual(local.count("/hidden"), 1, "Hidden tabs wait until selected")
        XCTAssertEqual(browser.history.first(where: { $0.url == frontURL })?.visitCount, 1)

        await completedNavigation(of: hidden) { browser.select(hidden) }
        XCTAssertNil(hidden.lastError)
        XCTAssertEqual(local.count("/hidden"), 2)
        XCTAssertEqual(browser.history.first(where: { $0.url == hiddenURL })?.visitCount, 1)

        // A live foreground termination on the visible tab shows recovery instead of auto-reloading in a loop.
        hidden.webViewWebContentProcessDidTerminate(hiddenView)
        XCTAssertNotNil(hidden.lastError)
        XCTAssertTrue(hidden.canRetryFailedNavigation)
        await browser.noteLeaving().value
    }

    func testBackgroundSuspensionGraceExpiresSoLaterForegroundCrashShowsRecovery() async throws {
        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Idle</title>".utf8)) }
        let pageURL = try local.url("/idle")
        let clock = CoverClock()
        let tab = BrowserTab(clock: clock, websiteDataStore: .nonPersistent())
        tab.configurePrivacy(ruleList: nil, filters: [], settings: PrivacySettings())
        await completedNavigation(of: tab) {
            tab.load(pageURL)
            _ = tab.displayWebView()
        }
        let view = try XCTUnwrap(tab.loadedWebView)
        XCTAssertEqual(local.count("/idle"), 1)

        var backgrounded = true
        tab.isSceneBackgrounded = { backgrounded }
        tab.noteBackgrounding()

        let graceArmed = clock.expectSleep("Foreground return grace window armed")
        let graceEnded = clock.expectFinish("Foreground return grace window elapsed")
        backgrounded = false
        tab.resumeAfterForeground()
        await fulfillment(of: [graceArmed], timeout: 15)
        clock.advance()
        await fulfillment(of: [graceEnded], timeout: 15)
        await Task.yield()

        tab.webViewWebContentProcessDidTerminate(view)
        XCTAssertNotNil(tab.lastError, "A crash after the return grace window must present recovery instead of reloading")
        XCTAssertTrue(tab.canRetryFailedNavigation)
        XCTAssertEqual(local.count("/idle"), 1)
    }

    func testCancelledImportLeavesFoldersAndBookmarksUntouched() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let page = Bookmark(title: "Keep", url: URL(string: "https://keep.example/")!)
        browser.keepBookmark(page)
        let transfer = Task {
            try await browser.importBookmarks([Bookmark(title: "New", url: URL(string: "https://new.example/")!)],
                                              folders: [[Bookmark.Folder("New")]])
        }
        transfer.cancel()
        do {
            _ = try await transfer.value
            XCTFail("Cancelled import committed")
        } catch is CancellationError {}
        XCTAssertEqual(browser.bookmarks, [page])
        XCTAssertTrue(browser.folders.isEmpty)
    }

    func testSessionSaveNotifiesDefaultsObserversOnMainBeforeSceneExit() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let saved = expectation(description: "The session was saved without a scene change")
        let observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: fixture.defaults)
            .first { @Sendable in ($0.object as? UserDefaults)?.data(forKey: "browser.session.v1") != nil }
            .sink { @Sendable _ in
                XCTAssertTrue(Thread.isMainThread, "A snapshot worker must never enter SwiftUI's defaults observers")
                saved.fulfill()
            }
        defer { observer.cancel() }

        let page = try XCTUnwrap(URL(string: "https://saved.example/"))
        browser.newTab(url: page)
        await fulfillment(of: [saved], timeout: 15)
        await browser.noteLeaving().value
        let restoredURL = await fixture.browser().selectedTab?.url
        XCTAssertEqual(restoredURL, page)
    }

    func testSuggestionsReuseOneRankingUntilTheEditOrLibraryChanges() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        defer { browser.noteLeaving() }
        let tab = try XCTUnwrap(browser.selectedTab)
        let privateTab = browser.newTab(isPrivate: true, select: false)
        func matches() async -> AddressSuggestions.LocalResults {
            await browser.suggestions(for: "loc", in: tab).value
        }
        let earlier = browser.suggestions(for: "lo", in: tab)
        let original = await matches()
        XCTAssertTrue(earlier.isCancelled)
        let cached = await matches() === original
        XCTAssertTrue(cached)
        let changed = await browser.suggestions(for: "local", in: tab).value
        XCTAssertFalse(changed === original)
        let page = try XCTUnwrap(URL(string: "http://localhost:8080/article"))
        tab.load(page)
        tab.onNavigation?(tab, page, "Local article", true)
        let visited = await matches()
        let cachedVisit = await matches() === visited
        XCTAssertTrue(cachedVisit)
        XCTAssertEqual(visited.completion?.url, visited.sites.first?.url)
        XCTAssertEqual(visited.completion?.url.absoluteString, "http://localhost:8080/")
        XCTAssertEqual(visited.pages(besides: []).first?.url, page)
        XCTAssertTrue(visited.pages(besides: [page]).isEmpty)
        let privateMatch = await browser.suggestions(for: "loc", in: privateTab).value.sites.contains { $0.host == "localhost:8080" }
        XCTAssertFalse(privateMatch)
        browser.toggleBookmark(for: tab)
        let saved = await matches()
        XCTAssertEqual(saved.pages(besides: []).first?.symbol, "bookmark")
        XCTAssertFalse(visited === saved)
        browser.addShortcut(name: "Other", address: "http://local.test:9000/")
        let includesFavorite = await matches().sites.contains { $0.host == "local.test:9000" }
        XCTAssertTrue(includesFavorite)
        let refreshed = await matches() === saved
        XCTAssertFalse(refreshed)
        browser.clearHistory()
        let pages = await matches().pages(besides: []).map(\.url)
        XCTAssertEqual(pages, [page])
    }

    /// Light unless a test asks otherwise: Dark Pages follows the window, so the host's own appearance never decides a result.
    /// Met once nothing covers the web view in its host any more.
    private func uncovered(_ view: WKWebView) -> XCTestExpectation {
        XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { view.superview?.subviews.last === view }
        }, object: nil)
    }

    private func showing(_ view: WKWebView, style: UIUserInterfaceStyle = .light) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        host.view = view
        window.rootViewController = host
        window.overrideUserInterfaceStyle = style
        window.isHidden = false
        return window
    }

    func testOneTrustSavesOnlyRequiredCookies() async throws {
        try await checkOneTrust(inPrivateFrame: false)
    }

    func testOneTrustInCrossOriginFrameOfPrivateTab() async throws {
        try await checkOneTrust(inPrivateFrame: true)
    }

    private func checkOneTrust(inPrivateFrame: Bool) async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set(true, forKey: BrowserTab.cookiePopupsKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let banner = try LocalPageFixture { path in
            if path == "/saved" { return ("text/plain", Data()) }
            return ("text/html", Data("""
                <!doctype html><div id="onetrust-banner-sdk">
                <button id="onetrust-pc-btn-handler">Choices</button>
                <section hidden><input type="checkbox" checked disabled>Required
                <button class="save-preference-btn-handler">Save</button></section></div>
                <script>
                const banner = document.querySelector('#onetrust-banner-sdk');
                const panel = banner.querySelector('section');
                banner.querySelector('button').onclick = () => {
                  panel.hidden = false;
                  for (const name of ['Performance Cookies', 'Functional Cookies', 'Targeting Cookies']) {
                    panel.insertAdjacentHTML('beforeend', `<div class="category-item">
                      <span class="category-header">${name}</span>
                      <label><input class="category-switch-handler" type="checkbox" checked></label></div>`);
                  }
                };
                panel.querySelector('button').onclick = () => {
                  if (panel.hidden) return;
                  const choices = Array.from(panel.querySelectorAll('input'), input => input.checked);
                  banner.remove();
                  fetch('/saved', {method:'POST', body:JSON.stringify([...choices, banner.isConnected])});
                };
                </script>
                """.utf8))
        }
        let origin = try banner.url()
        let parent = try LocalPageFixture { _ in
            ("text/html", Data("<iframe src='\(origin.absoluteString)'></iframe>".utf8))
        }
        defer { withExtendedLifetime(parent) {} }
        let page = try inPrivateFrame ? parent.url() : origin
        let saved = banner.nextResponse(for: "/saved")
        let tab = browser.newTab(isPrivate: inPrivateFrame)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        await completedNavigation(of: tab) { tab.load(page) }
        let scripts = view.configuration.userContentController.userScripts
        guard scripts.contains(where: { $0.injectionTime == .atDocumentEnd && !$0.isForMainFrameOnly }) else {
            return XCTFail("No document-end script for all frames. Saved choices: \(banner.submissions("/saved"))")
        }
        await fulfillment(of: [saved], timeout: 15)
        XCTAssertEqual(banner.submissions("/saved"), ["POST [true,false,false,false,false]"])
    }

    func testDisablingCookieAnswersRemovesTheScriptOnNextNavigation() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set(true, forKey: BrowserTab.cookiePopupsKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Privacy</title>".utf8)) }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let controller = view.configuration.userContentController
        await completedNavigation(of: tab) { tab.load(page) }
        let script = try XCTUnwrap(controller.userScripts.first { $0.injectionTime == .atDocumentEnd })
        fixture.defaults.set(false, forKey: BrowserTab.cookiePopupsKey)
        await completedNavigation(of: tab) { tab.load(page.appendingPathComponent("next")) }
        XCTAssertFalse(controller.userScripts.contains { $0.source == script.source })
        withExtendedLifetime(local) {}
    }

    func testDarkPagesThemeTheFirstFrameAndKeepTheHeader() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("On", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <!doctype html><head><script>
            const rgb = (element, key) => getComputedStyle(element)[key].match(/[0-9]+/g).map(Number);
            window.start = rgb(document.documentElement, 'backgroundColor');
            </script><style>body{background:white;color:black}header{background:#002855;color:white}</style>
            </head><body><header>Shop</header>Product<script>
            window.frame = new Promise(resolve => requestAnimationFrame(() => {
              const header = document.querySelector('header');
              resolve([rgb(document.body,'backgroundColor'), rgb(document.body,'color'),
                       rgb(header,'backgroundColor'), rgb(header,'color')]);
            }));
            </script></body>
            """.utf8)) }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        await completedNavigation(of: tab) { tab.load(page) }
        let result = try await view.callAsyncJavaScript("return [window.start, ...await window.frame]", contentWorld: .page)
        let colours = try XCTUnwrap(result as? [[Int]])
        guard colours.count == 5, colours.allSatisfy({ $0.count >= 3 }) else { return XCTFail("Missing frame colours") }
        XCTAssertEqual(colours[0].count, 3, "The first page script must already see an opaque background")
        XCTAssertLessThan(colours[0][0], 100)
        XCTAssertLessThan(colours[1][0], 100, "First frame must have a dark body")
        XCTAssertGreaterThan(colours[2][0], 180)
        XCTAssertLessThan(colours[3][0], 40)
        XCTAssertLessThan(colours[3][2], 120)
        XCTAssertGreaterThan(colours[3][2], colours[3][1])
        XCTAssertGreaterThan(try XCTUnwrap(colours[4].min()), 180)
        var red: CGFloat = 0
        tab.bandColour.getRed(&red, green: nil, blue: nil, alpha: nil)
        XCTAssertEqual(red * 255, CGFloat(colours[1][0]), accuracy: 1)
    }

    func testDarkPagesStayCoveredWhileAStylesheetLoadsAndAcrossAReload() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("On", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let requested = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal(); release.signal() }
        let local = try LocalPageFixture { path in
            if path == "/site.css" {
                requested.signal()
                if release.wait(timeout: .now() + 15) != .success { XCTFail("Stylesheet was not released") }
                return ("text/css", Data("main{background:white;color:black}".utf8))
            }
            if path == "/late.js" { return ("text/javascript", Data()) }
            // Like a real page, the document is still parsing while its stylesheet loads:
            // the script after the content waits for the stylesheet.
            return ("text/html", Data("""
                <!doctype html><head><link rel="stylesheet" href="/site.css"></head>
                <body><main>Cameras</main><script src="/late.js"></script></body>
                """.utf8))
        }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        func red(_ colour: String) -> Int { Int(colour.split(whereSeparator: { !$0.isNumber }).first ?? "") ?? 255 }
        func main() async throws -> String {
            // A document that finishes parsing without `main` answers null instead of waiting forever.
            let colour = try await view.callAsyncJavaScript("""
                const main = document.querySelector('main') ?? (document.readyState !== 'loading' ? null :
                  await new Promise(resolve => {
                    const observer = new MutationObserver(() => {
                      const found = document.querySelector('main');
                      if (found) { observer.disconnect(); resolve(found); }
                    });
                    observer.observe(document, {childList: true, subtree: true});
                    addEventListener('DOMContentLoaded', () => {
                      observer.disconnect();
                      resolve(document.querySelector('main'));
                    }, {once: true});
                  }));
                return main && getComputedStyle(main).backgroundColor;
                """, contentWorld: .page)
            return try XCTUnwrap(colour as? String)
        }
        func checkCovered(_ moment: String, navigate: @escaping @MainActor () -> Void) async throws {
            var loading = ""
            try await completedNavigation(of: tab, action: navigate) {
                let arrived = await Task.detached { Self.signalled(requested) }.value
                guard arrived else { return XCTFail("The page never asked for its stylesheet, \(moment)") }
                loading = try await main()
                release.signal()
            }
            let loaded = try await main()
            XCTAssertTrue(loading.hasPrefix("rgb("), "Unthemed while the stylesheet loads, \(moment): \(loading)")
            XCTAssertLessThan(red(loading), 60, "Light while the stylesheet loads, \(moment): \(loading)")
            XCTAssertLessThan(red(loaded), 60, "Light once the stylesheet loaded, \(moment): \(loaded)")
        }
        try await checkCovered("on a fresh load") { tab.load(page) }
        try await checkCovered("after a reload") { tab.reload() }
    }

    /// A scroll view that reports what UIKit does of a flung page: a drag still, and a coast once the finger lifts.
    private final class FlungScroll: UIScrollView {
        var coasting = false
        override var isDragging: Bool { true }
        override var isDecelerating: Bool { coasting }
    }

    func testAPageStillCoastingLeavesToolbarsThatWereBroughtBack() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let tab = try XCTUnwrap(browser.selectedTab)
        let coordinator = BrowserWebView.Coordinator(tab: tab)
        let scroll = FlungScroll(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        scroll.contentSize = CGSize(width: 400, height: 20_000)
        coordinator.scrollViewWillBeginDragging(scroll)
        scroll.contentOffset.y = 200
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(tab.controls, .tucked, "The fixture's drag down must hide the toolbars")
        // The finger lifts, and a tap on the edge nub brings the toolbars back while the page coasts on.
        scroll.coasting = true
        tab.controls = .shown
        scroll.contentOffset.y = 600
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(tab.controls, .shown, "The coast hid the toolbars again")
        // The next drag down hides them as any other does.
        scroll.coasting = false
        coordinator.scrollViewWillBeginDragging(scroll)
        scroll.contentOffset.y = 800
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(tab.controls, .tucked, "The next drag down hides the toolbars")
    }

    func testAPageThatGoesSomewhereElseBringsHiddenToolbarsBack() async throws {
        // The edge nub that hidden toolbars leave shows no host, so a page must not get anywhere new behind it.
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { _ in ("text/html", Data("<a href='/next'>Next</a>".utf8)) }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let tab = try XCTUnwrap(browser.selectedTab)
        let first = try local.url()
        await completedNavigation(of: tab) { tab.load(first); _ = tab.displayWebView() }
        let view = try XCTUnwrap(tab.loadedWebView)
        tab.controls = .away
        await completedNavigation(of: tab) { view.evaluateJavaScript("document.querySelector('a').click()", completionHandler: nil) }
        XCTAssertEqual(tab.url, try local.url("/next"))
        XCTAssertEqual(tab.controls, .shown, "The page went on with the address hidden")
    }

    /// Shows a tab's page as its pane does, filling the window and inset below an 82pt status band.
    private func showingPane(of tab: BrowserTab, keepsBarsBelowTop: Bool = true) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView:
            BrowserWebView(tab: tab, top: 82, atWindowTop: true, keepsBarsBelowTop: keepsBarsBelowTop,
                           defaultZoom: 1, folded: true, onPinchClosed: {})
                .ignoresSafeArea())
        window.isHidden = false
        return window
    }

    /// A page three windows tall, with a tab bar fixed to its bottom when `pinned`.
    private func tallPage(pinned: Bool) throws -> LocalPageFixture {
        try LocalPageFixture { _ in ("text/html", Data("""
            <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
            <style>body{margin:0;height:300vh}nav{position:\(pinned ? "fixed" : "static");bottom:0;left:0;right:0;
            height:50px}</style><nav>Shop</nav><main>Cameras</main>
            """.utf8)) }
    }

    /// How far the site's tab bar ends below the page's visible bottom, where the controls begin, once the
    /// page has come to rest at its top or away from it.
    private func overhang(in view: WKWebView, atTop: Bool) async throws -> Int? {
        try await view.callAsyncJavaScript("""
            const nav = document.querySelector('nav'), deadline = performance.now() + 5000;
            const overhang = () => Math.round(nav.getBoundingClientRect().bottom) - innerHeight;
            const frame = () => new Promise(requestAnimationFrame);
            while ((scrollY === 0) !== atTop && performance.now() < deadline) await frame();
            await frame(); await frame();
            while (overhang() !== 0 && performance.now() < deadline) await frame();
            return overhang();
            """, arguments: ["atTop": atTop], contentWorld: .page) as? Int
    }

    /// Told of the controls over its bottom edge, WebKit no longer counts the scroll view's top inset: unless
    /// it is told of the status band too, a new page starts under the band and its tab bar hangs that far below
    /// the controls while the page rests at its top.
    @available(iOS 26.0, *)
    private func assertASitesTabBarEndsWhereTheControlsBegin(keepsBarsBelowTop: Bool, file: StaticString = #filePath,
                                                             line: UInt = #line) async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try tallPage(pinned: true)
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showingPane(of: tab, keepsBarsBelowTop: keepsBarsBelowTop)
        defer { window.isHidden = true; window.rootViewController = nil }
        tab.pageBottom = BrowserLayout.PageBottom(expanded: 76, obscured: 76)
        let scroll = view.scrollView
        for visit in ["first", "next"] {
            let page = try local.url()
            await completedNavigation(of: tab) { tab.load(page) }
            let top = try await overhang(in: view, atTop: true)
            XCTAssertEqual(scroll.contentOffset.y, -82, "The \(visit) page starts below the band", file: file, line: line)
            XCTAssertEqual(top, 0, "At the top of the \(visit) page", file: file, line: line)
            scroll.contentOffset.y = 300
            let scrolled = try await overhang(in: view, atTop: false)
            XCTAssertEqual(scrolled, 0, "Scrolled down the \(visit) page", file: file, line: line)
        }
        // A page that sends itself back to its top comes to rest below the band, as one pulled there does.
        try await view.evaluateJavaScript("scrollTo(0, 0)", contentWorld: .page)
        let returned = try await overhang(in: view, atTop: true)
        XCTAssertEqual(scroll.contentOffset.y, -82, "A page sent to its top rests below the band", file: file, line: line)
        XCTAssertEqual(returned, 0, "Back at the top of the page", file: file, line: line)
    }

    func testASitesTabBarEndsWhereTheControlsBeginOnAPageKeptBelowTheStatusBand() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("WebKit takes obscured insets from iOS 26") }
        try await assertASitesTabBarEndsWhereTheControlsBegin(keepsBarsBelowTop: true)
    }

    func testASitesTabBarEndsWhereTheControlsBeginOnAPageThatScrollsUnderTheStatusBand() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("WebKit takes obscured insets from iOS 26") }
        try await assertASitesTabBarEndsWhereTheControlsBegin(keepsBarsBelowTop: false)
    }

    /// WebKit seats a page's pinned bars where the page will come to rest, at once. Edges changed in one step
    /// drop a site's tab bar below the window, to ride back up as the page slides: against the way the toolbars
    /// leave. Moved a frame at a time with the page, the bar goes down with them.
    func testASitesTabBarGoesDownWithTheToolbarsThatSlideAway() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("WebKit takes obscured insets from iOS 26") }
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try tallPage(pinned: true)
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showingPane(of: tab)
        defer { window.isHidden = true; window.rootViewController = nil }
        tab.pageBottom = BrowserLayout.PageBottom(expanded: 76, obscured: 76)
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        let shown = try await overhang(in: view, atTop: true)
        XCTAssertEqual(shown, 0, "The site's tab bar starts where the controls begin")
        let gone = expectation(description: "Nothing covers the page")
        var steps: [UIEdgeInsets] = []
        let observer = view.publisher(for: \.obscuredContentInsets).removeDuplicates()
            .handleEvents(receiveOutput: { steps.append($0) })
            .first { $0.top == 0 && $0.bottom == 0 }.sink { _ in gone.fulfill() }
        defer { observer.cancel() }
        tab.controls = .away
        tab.pageBottom = BrowserLayout.PageBottom(expanded: 76, obscured: 0)
        await fulfillment(of: [gone], timeout: 5)
        XCTAssertTrue(steps.contains { $0.bottom > 0 && $0.bottom < 76 }, "The site's tab bar dropped in one step: \(steps)")
        XCTAssertTrue(steps.contains { $0.top > 0 && $0.top < 82 }, "The page lost its top cover in one step: \(steps)")
        XCTAssertEqual(steps.map(\.bottom), steps.map(\.bottom).sorted(by: >), "The site's tab bar rose on its way down")
        XCTAssertEqual(view.scrollView.contentOffset.y, 0, "The page comes to rest at the window's top")
    }

    /// A pane on a system before iOS 26, where WebKit takes no obscured insets, with controls over its
    /// bottom 76pt and a page loaded that scrolls up under the status band.
    private func framedPane(showing local: LocalPageFixture, in fixture: BrowserFixture) async throws
        -> (tab: BrowserTab, view: WKWebView, host: BrowserWebView.PageHost, window: UIWindow) {
        if #available(iOS 26, *) { throw XCTSkip("Runs on a simulator before iOS 26, where the web view is framed") }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showingPane(of: tab, keepsBarsBelowTop: false)
        window.layoutIfNeeded()
        let host = try XCTUnwrap(view.superview as? BrowserWebView.PageHost)
        tab.pageBottom = BrowserLayout.PageBottom(expanded: 76, obscured: 76)
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        return (tab, view, host, window)
    }

    /// Before iOS 26 WebKit is told nothing of what covers a page. A page with a tab bar of its own ends above
    /// the controls instead, and below the status band its bar would otherwise hang under.
    func testASitesTabBarEndsAboveTheControlsWhereWebKitTakesNoObscuredInsets() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let pane = try await framedPane(showing: try tallPage(pinned: true), in: fixture)
        defer { pane.window.isHidden = true; pane.window.rootViewController = nil }
        // The page is ended above the controls once its bar is found, a look at the page after it has loaded.
        let ended = CGRect(x: 0, y: 82, width: pane.host.bounds.width, height: pane.host.bounds.height - 82 - 76)
        let found = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { pane.view.frame == ended }
        }, object: nil)
        await fulfillment(of: [found], timeout: 5)
        XCTAssertEqual(pane.view.frame, ended, "The page runs from the status band to the controls")
        let top = try await overhang(in: pane.view, atTop: true)
        XCTAssertEqual(top, 0, "At the top of the page")
        pane.view.scrollView.contentOffset.y = 300
        let scrolled = try await overhang(in: pane.view, atTop: false)
        XCTAssertEqual(scrolled, 0, "Scrolled down the page")
    }

    func testAPageWithNoBarOfItsOwnScrollsClearOfTheControlsWhereWebKitTakesNoObscuredInsets() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let pane = try await framedPane(showing: try tallPage(pinned: false), in: fixture)
        defer { pane.window.isHidden = true; pane.window.rootViewController = nil }
        XCTAssertEqual(pane.view.frame, pane.host.bounds, "The page runs behind the controls")
        XCTAssertEqual(pane.view.scrollView.contentInset.bottom, 76, "Its end scrolls up clear of them")
    }

    func testSlowPullReturnsThePinnedHeaderWithoutAFullBandJump() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
            <style>body{margin:0;height:300vh}aside{height:25px;background:black}
            nav{position:sticky;top:0;height:42px;background:navy;color:white}</style>
            <aside></aside><nav>Shop</nav><main>Cameras</main>
            """.utf8)) }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showingPane(of: tab)
        defer { window.isHidden = true; window.rootViewController = nil }
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        tab.controls = .tucked
        let pinned = expectation(description: "The blue navigation bar is pinned")
        let pin = tab.$pinsItsTop.first(where: { $0 }).sink { _ in pinned.fulfill() }
        defer { pin.cancel() }
        let scroll = view.scrollView
        _ = try await view.callAsyncJavaScript("""
            scrollTo(0, 200);
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            """, contentWorld: .page)
        tab.notePinnedTop()
        await fulfillment(of: [pinned], timeout: 15)
        let y = try await view.evaluateJavaScript("document.querySelector('nav').getBoundingClientRect().top")
        XCTAssertEqual(y as? Int, 0)
        for y in stride(from: 200, through: 183, by: -1) { scroll.contentOffset.y = CGFloat(y) }
        XCTAssertEqual(view.frame.minY, 0, accuracy: 1)
        let restored = expectation(description: "The header reached the bottom of the status band")
        var positions: [CGFloat] = []
        var offsets = [CGFloat]()
        let movement = scroll.publisher(for: \.contentOffset).map(\.y).removeDuplicates().sink { offsets.append($0) }
        let frame = scroll.publisher(for: \.contentOffset).map { _ in view.frame.minY }
        let position: AnyPublisher<CGFloat, Never>
        if #available(iOS 26.0, *) {
            position = frame.combineLatest(view.publisher(for: \.obscuredContentInsets))
                .map { $0 + $1.top }.eraseToAnyPublisher()
        } else {
            position = frame.eraseToAnyPublisher()
        }
        let observer = position.removeDuplicates().handleEvents(receiveOutput: { positions.append($0) })
            .first { $0 >= 82 }.sink { _ in restored.fulfill() }
        defer { movement.cancel(); observer.cancel() }
        // The exposed edge can be white at an intermediate viewport height.
        // It must not replace the blue band when the final height arrives.
        let host = try XCTUnwrap(view.superview as? BrowserWebView.PageHost)
        let backdrop = host.backgroundColor
        var changed = false
        let paint = host.publisher(for: \.backgroundColor).sink { if $0 != backdrop { changed = true } }
        defer { paint.cancel() }
        _ = try await view.evaluateJavaScript("""
            const heightBefore = visualViewport.height;
            const nav = document.querySelector('nav');
            let intermediate = false;
            visualViewport.addEventListener('resize', () => {
              const covered = heightBefore - visualViewport.height;
              const moving = covered > 0 && covered < 82;
              if (moving) intermediate = true;
              nav.style.background = moving ? 'white' : '';
            });
            """)
        tab.controls = try XCTUnwrap(ToolbarHiding.onScroll.dragged(.tucked, from: 200, to: 183, within: 0...1000))
        await fulfillment(of: [restored], timeout: 5)
        XCTAssertTrue(positions.contains { $0 > 0 && $0 < 82 }, "The entire band moved in one step: \(positions)")
        if #available(iOS 26.0, *) {
            XCTAssertEqual(offsets, [183], "Restoring controls must not write over the user's scroll")
            XCTAssertEqual(view.obscuredContentInsets.top, 82, accuracy: 1)
            let settled = try await view.callAsyncJavaScript("""
                await new Promise(resolve => requestAnimationFrame(() =>
                  requestAnimationFrame(() => requestAnimationFrame(resolve))));
                return intermediate && getComputedStyle(nav).backgroundColor === 'rgb(0, 0, 128)';
                """, contentWorld: .page)
            XCTAssertEqual(settled as? Bool, true)
            XCTAssertFalse(changed, "The status band flashed an intermediate colour at the end of the slide")
        } else {
            XCTAssertEqual(view.frame.minY, 82, accuracy: 1)
        }
        XCTAssertEqual(scroll.contentOffset.y - view.frame.minY, 183, accuracy: 1)
    }

    func testStatusBandTracksTheBannerAndStickyHeaderWithDarkPagesOff() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="theme-color" content="white">
            <style>body{margin:0;background:white;height:250vh}
            aside{height:25px;background:black}nav{position:sticky;top:0;height:42px;
            background:linear-gradient(#00478f,#002855);color:white}</style>
            <aside></aside><nav>Shop</nav><main>Cameras</main>
            """.utf8)) }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        view.scrollView.contentInsetAdjustmentBehavior = .never
        let window = try showing(view, style: .light)
        defer { window.isHidden = true; window.rootViewController = nil }
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        func checkBand(at offset: Int, blue: Int) async throws {
            let position = try await view.callAsyncJavaScript("""
                scrollTo(0, target);
                await new Promise(resolve => requestAnimationFrame(() =>
                  requestAnimationFrame(() => requestAnimationFrame(resolve))));
                return scrollY;
                """, arguments: ["target": offset], contentWorld: .page)
            XCTAssertEqual(position as? Int, offset)
            var r: CGFloat = 0, b: CGFloat = 0
            XCTAssertTrue(tab.bandColour.getRed(&r, green: nil, blue: &b, alpha: nil))
            XCTAssertEqual(r, 0, accuracy: 0.01, "The white body must not replace the top edge at \(offset)")
            XCTAssertEqual(b * 255, CGFloat(blue), accuracy: 1, "Wrong header colour at \(offset)")
        }
        try await checkBand(at: 0, blue: 0)
        try await checkBand(at: 60, blue: 143)
        // While the viewport shrinks, the sticky bar can still cover the
        // edge even though WebKit reports its top several pixels above it.
        _ = try await view.evaluateJavaScript("document.querySelector('nav').style.transform = 'translateY(-9px)'")
        try await checkBand(at: 58, blue: 143)
        _ = try await view.evaluateJavaScript("document.querySelector('nav').style.removeProperty('transform')")
        // During sticky layout WebKit can expose the white content under the bar for one frame.
        var flashedWhite = false
        let paints = view.publisher(for: \.underPageBackgroundColor).sink { color in
            var red: CGFloat = 0
            if color?.getRed(&red, green: nil, blue: nil, alpha: nil) == true && red > 0.9 { flashedWhite = true }
        }
        defer { paints.cancel() }
        _ = try await view.callAsyncJavaScript("""
            const nav = document.querySelector('nav');
            nav.style.visibility = 'hidden';
            // A style mutation and a scroll can report the same gap before the next paint.
            document.body.classList.add('scrolling');
            scrollTo(0, 59);
            dispatchEvent(new Event('scroll'));
            await new Promise(resolve => requestAnimationFrame(resolve));
            nav.style.removeProperty('visibility');
            document.body.classList.remove('scrolling');
            scrollTo(0, 58);
            """, contentWorld: .page)
        try await checkBand(at: 26, blue: 143)
        XCTAssertFalse(flashedWhite, "A transient gap must not flash the page background behind the status icons")
        try await checkBand(at: 22, blue: 0)
        tab.toggleDarkPage()
        try await checkBand(at: 0, blue: 0)
        tab.toggleDarkPage()
        try await checkBand(at: 0, blue: 0)
    }

    func testDarkStatusBandMatchesTheStripAboveTheSiteHeader() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("On", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <meta name="viewport" content="width=device-width">
            <style>body{margin:0;background:white} nav{position:sticky;top:0;background:#00478f;color:white}
            #strip{height:22px;background:black linear-gradient(white,navy) bottom/100% 6px no-repeat}
            nav:focus-within #strip{visibility:hidden}</style>
            <nav><div id="strip"></div><input type="button" value="Shop"></nav><main style="height:200vh">Photo</main>
            """.utf8)) }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        view.scrollView.contentInsetAdjustmentBehavior = .never
        let window = try showing(view)
        window.makeKeyAndVisible()
        view.becomeFirstResponder()
        defer { window.isHidden = true; window.rootViewController = nil }
        await completedNavigation(of: tab) { tab.load(page) }
        let result = try await view.callAsyncJavaScript("""
            await document.fonts.ready;
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            return [document.querySelector('#strip'), document.body].map(e => getComputedStyle(e).backgroundColor)
            """, contentWorld: .page)
        let colors = try XCTUnwrap(result as? [String])
        XCTAssertEqual(colors.first, "rgb(0, 0, 0)")
        XCTAssertNotEqual(colors.first, colors.last)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        XCTAssertTrue(tab.bandColour.getRed(&r, green: &g, blue: &b, alpha: nil))
        XCTAssertEqual([r, g, b], [0, 0, 0], "The band should meet the black strip without a charcoal seam")
        // Hold the document below the viewport edge while the page reports its colour.
        view.scrollView.contentOffset.y = -60
        let pull = try await view.callAsyncJavaScript("""
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            dispatchEvent(new Event('resize'));
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            return [scrollY, document.querySelector('#strip').getBoundingClientRect().top];
            """, contentWorld: .page)
        let offsets = try XCTUnwrap(pull as? [Double])
        XCTAssertLessThan(try XCTUnwrap(offsets.first), -1)
        XCTAssertGreaterThan(try XCTUnwrap(offsets.last), 1)
        XCTAssertTrue(tab.bandColour.getRed(&r, green: &g, blue: &b, alpha: nil))
        XCTAssertEqual([r, g, b], [0, 0, 0], "Pulling down must not replace the black strip with the body colour")
        view.scrollView.contentOffset.y = 0
        let focused = try await view.callAsyncJavaScript("""
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            const control = document.querySelector('nav input');
            control.focus({preventScroll: true});
            if (document.activeElement !== control) throw new Error('Focus did not move');
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            if (getComputedStyle(document.querySelector('#strip')).visibility !== 'hidden') throw new Error('Strip still present');
            return getComputedStyle(document.querySelector('nav')).backgroundColor.match(/[0-9]+/g).map(Number);
            """, contentWorld: .page)
        let color = try XCTUnwrap(focused as? [Int])
        XCTAssertGreaterThan(try XCTUnwrap(color.last), 0)
        XCTAssertTrue(tab.bandColour.getRed(&r, green: &g, blue: &b, alpha: nil))
        XCTAssertEqual(b * 255, CGFloat(try XCTUnwrap(color.last)), accuracy: 1, "Focus changed the header without scrolling")
    }

    func testDarkBandUsesAVerticalEndpointOrThePageBehindAnUnsupportedGradient() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("On", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { path in
            let fill = path == "/" ? "linear-gradient(0deg, black, white)" : "linear-gradient(to right, navy, black)"
            return ("text/html", Data("""
                <style>body{margin:0;background:white}header{height:60px;background:red \(fill)}</style>
                <header>Shop</header>
                """.utf8))
        }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        await completedNavigation(of: tab) { tab.load(page) }
        let result = try await view.evaluateJavaScript("""
            const gradient = getComputedStyle(document.querySelector('header')).backgroundImage;
            Array.from(gradient.matchAll(/rgb[(]([0-9]+),/g), match => Number(match[1]))
            """)
        let stops = try XCTUnwrap(result as? [Int])
        XCTAssertEqual(stops.count, 2)
        XCTAssertNotEqual(stops.first, stops.last)
        var red: CGFloat = 0
        XCTAssertTrue(tab.bandColour.getRed(&red, green: nil, blue: nil, alpha: nil))
        XCTAssertEqual(red * 255, CGFloat(try XCTUnwrap(stops.last)), accuracy: 1)

        let horizontal = try local.url("/horizontal")
        await completedNavigation(of: tab) { tab.load(horizontal) }
        let backgrounds = try await view.evaluateJavaScript("""
            [document.querySelector('header'), document.body].map(e =>
              Number(getComputedStyle(e).backgroundColor.match(/[0-9]+/)[0]))
            """)
        let channels = try XCTUnwrap(backgrounds as? [Int])
        XCTAssertNotEqual(channels.first, channels.last)
        XCTAssertTrue(tab.bandColour.getRed(&red, green: nil, blue: nil, alpha: nil))
        XCTAssertEqual(red * 255, CGFloat(try XCTUnwrap(channels.last)), accuracy: 1,
                       "An opaque gradient hides the red backing colour")
    }

    func testNewFrameKeepsTheDisplayedThemeAfterADownload() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { path in
            if path == "/file.bin" { return ("application/octet-stream", Data([1, 2, 3])) }
            return ("text/html", Data("<body style='background:white'>Article</body>".utf8))
        }
        let tab = try XCTUnwrap(browser.selectedTab)
        let downloads = DownloadStore(directory: fixture.directory.appending(path: "Downloads"))
        tab.downloads = downloads
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        tab.toggleDarkPage()
        let finished = expectation(description: "The navigation became a download")
        let observer = observeDownload(downloads, in: view, returningTo: page, fulfilling: finished)
        defer { observer.cancel() }
        _ = try await view.evaluateJavaScript("location.href = '/file.bin'")
        await fulfillment(of: [finished], timeout: 15)
        XCTAssertEqual(view.url, page)
        XCTAssertTrue(tab.isDarkPage)
        let result = try await view.callAsyncJavaScript("""
            const frame = document.createElement('iframe');
            frame.srcdoc = '<body style="background:white">Child</body>';
            const loaded = new Promise(resolve => frame.onload = resolve);
            document.body.append(frame);
            await loaded;
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            return [window, frame.contentWindow].map(w => w.getComputedStyle(w.document.body).backgroundColor);
            """, contentWorld: .page)
        XCTAssertEqual(result as? [String], ["rgb(24, 26, 27)", "rgb(24, 26, 27)"])
    }

    func testLiveDarkPageToggleCannotChangeAnIncomingDocument() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("<body>Article</body>".utf8)) }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        await completedNavigation(of: tab) { tab.load(page) }
        let next = try XCTUnwrap(view.loadHTMLString("Next", baseURL: URL(string: "https://next.example/")))
        tab.webView(view, didStartProvisionalNavigation: next)
        tab.toggleDarkPage()
        XCTAssertTrue(tab.isDarkPage)
        tab.webView(view, didCommit: next)
        XCTAssertFalse(tab.isDarkPage, "The button's choice belongs to the outgoing document's site")
    }

    func testPreparingAnotherNavigationKeepsTheCurrentThemeUntilCommit() async {
        let configuration = WKWebViewConfiguration()
        let bridge = DarkPages(configuration: configuration, network: .ephemeral)
        await bridge.prepare()
        let controller = configuration.userContentController
        bridge.install(on: controller, enabled: true)
        bridge.committed()
        controller.removeAllUserScripts()
        bridge.install(on: controller, enabled: false)
        XCTAssertTrue(bridge.enabled, "A cancelled navigation or download leaves the current document active")
        bridge.committed()
        XCTAssertFalse(bridge.enabled)
    }

    func testToggleReachesAFrameStillLoadingAnImage() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let started = expectation(description: "Frame is waiting for its image")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let local = try LocalPageFixture { path in
            if path == "/held.png" {
                started.fulfill()
                if release.wait(timeout: .now() + 15) != .success { XCTFail("Frame did not resume") }
                return ("image/png", LocalPageFixture.pixel)
            }
            return ("text/html", Data("<body style='background:white'>Article</body>".utf8))
        }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        await completedNavigation(of: tab) { tab.load(page) }
        _ = try await view.evaluateJavaScript("""
            window.frameShown = new Promise(resolve => {
              const frame = document.createElement('iframe');
              frame.srcdoc = '<body style="background:white"><img src="/held.png"></body>';
              frame.onload = () => resolve(true);
              document.body.append(frame);
            }); true
            """)
        await fulfillment(of: [started], timeout: 15)
        tab.toggleDarkPage()
        release.signal()
        _ = try await view.callAsyncJavaScript("return await window.frameShown", contentWorld: .page)
        let color = try await view.evaluateJavaScript("frames[0].getComputedStyle(frames[0].document.body).backgroundColor")
        XCTAssertEqual(color as? String, "rgb(24, 26, 27)")
    }

    /// Dark Reader allows only public HTTPS names on the default port. Only the native
    /// session can see this sheet. WebKit itself never needs a live network connection.
    final class FixtureSheet: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.lastPathComponent == "card.css"
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            if request.url?.host != "assets.example" { XCTFail("Blocked CSS reached the native network") }
            if let query = request.url?.query, query.hasPrefix("hold-") {
                NotificationCenter.default.post(name: Notification.Name(String(query.prefix { $0 != "&" })), object: nil)
                return
            }
            let legacy = request.url?.query == "legacy"
            let type = legacy ? "text/css; charset=windows-1252" : "text/css"
            guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                  headerFields: ["Content-Type": type]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let query = request.url?.query, let count = Int(query) {
                client?.urlProtocol(self, didLoad: Data(repeating: 32, count: count))
                if count != 16_385 { client?.urlProtocolDidFinishLoading(self) }
                return
            }
            let css = legacy ? Data([46, 99, 97, 102, 233, 123, 125]) : Data("#card { background-color: white !important; color: black }".utf8)
            client?.urlProtocol(self, didLoad: css)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    func testBackRestoresTheCurrentDarkPagePreference() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <body style="background:white"><script>
            addEventListener('pageshow', event => window.restored = event.persisted);
            </script>Article</body>
            """.utf8)) }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        let first = try local.url("/first"), second = try local.url("/second")
        await completedNavigation(of: tab) { tab.load(first) }
        tab.toggleDarkPage()
        let color = "getComputedStyle(document.body).backgroundColor"
        let dark = try await view.evaluateJavaScript(color)
        XCTAssertEqual(dark as? String, "rgb(24, 26, 27)")
        await completedNavigation(of: tab) { tab.load(second) }
        tab.toggleDarkPage()
        await completedNavigation(of: tab) { tab.goBack() }
        let restored = try await view.evaluateJavaScript("window.restored")
        XCTAssertEqual(restored as? Bool, true)
        let current = try await view.evaluateJavaScript(color)
        XCTAssertEqual(current as? String, "rgb(255, 255, 255)")
        XCTAssertFalse(tab.isDarkPage)
    }

    func testReloadKeepsTheDarkPageOnScreenUntilTheNewOneIsThemed() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("On", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let requested = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let local = try LocalPageFixture { path in
            if path == "/site.css" {
                requested.signal()
                if release.wait(timeout: .now() + 15) != .success { XCTFail("Stylesheet was not released") }
                return ("text/css", Data("header{background:navy;color:white}".utf8))
            }
            if path == "/late.js" { return ("text/javascript", Data()) }
            return ("text/html", Data("""
                <!doctype html><head><link rel="stylesheet" href="/site.css"></head>
                <body><header>Cameras</header><script src="/late.js"></script></body>
                """.utf8))
        }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        let page = try local.url()
        release.signal()
        await completedNavigation(of: tab) { tab.load(page) }
        XCTAssertTrue(tab.isDarkPage)
        var whileLoading: UIView?
        var tapped: UIView?
        try await completedNavigation(of: tab, action: { tab.reload() }) {
            let arrived = await Task.detached { Self.signalled(requested) && Self.signalled(requested) }.value
            guard arrived else { return XCTFail("The reloaded page never asked for its stylesheet") }
            whileLoading = view.superview?.subviews.last
            tapped = view.superview?.hitTest(CGPoint(x: view.frame.midX, y: view.frame.midY), with: nil)
            release.signal()
        }
        XCTAssertFalse(whileLoading === view, "The dark page being left stays on screen while the new one is themed")
        XCTAssertFalse(tapped?.isDescendant(of: view) ?? true, "A tap on the picture never reaches the page hidden under it")
        // A reload also waits for the page to be rebuilt; testReloadKeepsThePageOnScreenUntilItsScriptsHaveRebuiltIt
        // proves that report lifts the picture without the deadline.
        await fulfillment(of: [uncovered(view)], timeout: 5)
        XCTAssertTrue(view.superview?.subviews.last === view, "The themed page shows once it is ready")
    }

    func testReloadKeepsThePageOnScreenUntilItsScriptsHaveRebuiltIt() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let contentRequested = DispatchSemaphore(value: 0)
        let releaseContent = DispatchSemaphore(value: 0)
        defer { releaseContent.signal() }
        // A 1×1 PNG.
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="))
        // Each load asks for its own content, so a reload can never take it from the cache.
        let loads = OSAllocatedUnfairLock(initialState: 0)
        let local = try LocalPageFixture { path in
            if path.hasPrefix("/photo") { return ("image/png", png) }
            if path.hasPrefix("/content") {
                contentRequested.signal()
                if releaseContent.wait(timeout: .now() + 15) != .success { XCTFail("Content was not released") }
                return ("text/html", Data("""
                    <header style="position:fixed;top:0;left:0;right:0;height:50px;background:rgb(0,0,128)">Shop</header>
                    <div style="height:6000px;padding-top:50px">Cameras<img src="/photo.png" width="100" height="100"></div>
                    """.utf8))
            }
            let load = loads.withLock { $0 += 1; return $0 }
            // Like many shops, the page builds its content with a script after load.
            return ("text/html", Data("""
                <!doctype html><meta name="viewport" content="width=device-width"><body style="margin:0"><main></main>
                <script>addEventListener('load', async () => {
                  document.querySelector('main').innerHTML = await (await fetch('/content\(load)')).text();
                });</script></body>
                """.utf8))
        }
        let page = try local.url()
        // Only the page's own report can lift the picture: the native deadline never fires.
        let tab = BrowserTab(defaults: fixture.defaults, clock: StoppedClock(), websiteDataStore: .nonPersistent())
        tab.configurePrivacy(ruleList: nil, filters: [], settings: PrivacySettings())
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        releaseContent.signal()
        await completedNavigation(of: tab) { tab.load(page) }
        let built = await Task.detached { Self.signalled(contentRequested) }.value
        XCTAssertTrue(built, "The first load fetched its content")
        // The picture records the height the web view reports, which follows the page a frame later.
        let measured = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { view.scrollView.contentSize.height / view.scrollView.zoomScale >= 5000 }
        }, object: nil)
        await fulfillment(of: [measured], timeout: 5)
        // The bar arrives after load, so nothing has looked for it yet.
        tab.notePinnedTop()
        let pinned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { tab.pinsItsTop }
        }, object: nil)
        await fulfillment(of: [pinned], timeout: 5)
        let band = tab.bandColour
        await completedNavigation(of: tab) { tab.reload() }
        let asked = await Task.detached { Self.signalled(contentRequested) }.value
        XCTAssertTrue(asked, "The reloaded page asked for its content")
        // The empty page has loaded and had time to report itself; its content is still on its way.
        _ = try await view.callAsyncJavaScript("""
            for (let frame = 0; frame < 12; frame++) await new Promise(next => requestAnimationFrame(next));
            """, contentWorld: .defaultClient)
        XCTAssertFalse(view.superview?.subviews.last === view,
                       "A reload keeps the page on screen until its scripts have rebuilt it")
        XCTAssertTrue(tab.pinsItsTop, "The band keeps the held page's bar while the empty page sits under the picture")
        XCTAssertEqual(tab.bandColour, band, "The band keeps the held page's colour")
        releaseContent.signal()
        await fulfillment(of: [uncovered(view)], timeout: 5)
        XCTAssertTrue(view.superview?.subviews.last === view,
                      "The rebuilt page shows once its pictures on screen are drawn")
        XCTAssertTrue(tab.pinsItsTop, "The rebuilt page's bar, added after load, is found before the page shows")
        XCTAssertEqual(tab.bandColour, band, "The band takes the rebuilt page's colour, not the empty page's")
    }

    func testDarkPageButtonKeepsItsChoiceForTheSite() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("<body style='background:white'>Article</body>".utf8)) }
        let page = try local.url()
        var windows: [UIWindow] = []
        defer { windows.forEach { $0.isHidden = true; $0.rootViewController = nil } }
        // Dark Reader themes only a document on screen, as a selected tab is.
        func open(_ tab: BrowserTab) async throws {
            await completedNavigation(of: tab) { _ = tab.displayWebView() }
            windows.append(try showing(tab.displayWebView()))
        }
        func reloaded(_ tab: BrowserTab) async throws -> String? {
            await completedNavigation(of: tab) { tab.reload() }
            return try await tab.displayWebView().evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String
        }
        let tab = browser.newTab(url: page)
        try await open(tab)
        tab.toggleDarkPage()
        let kept = try await reloaded(tab)
        XCTAssertTrue(tab.isDarkPage, "A reload keeps the button's choice")
        XCTAssertEqual(kept, "rgb(24, 26, 27)")
        XCTAssertEqual(browser.site(for: page).darkPage, true, "The Shields panel shows the button's choice")
        let other = browser.newTab(url: page)
        try await open(other)
        XCTAssertTrue(other.isDarkPage, "Another tab on the site opens dark")

        browser.select(tab)
        tab.toggleDarkPage()
        let light = try await reloaded(tab)
        XCTAssertFalse(tab.isDarkPage, "Turning it back off also lasts")
        XCTAssertEqual(light, "rgb(255, 255, 255)")
        XCTAssertNil(browser.site(for: page).darkPage, "A choice that matches the setting is forgotten")

        let secret = browser.newTab(isPrivate: true, url: page)
        try await open(secret)
        secret.toggleDarkPage()
        _ = try await reloaded(secret)
        XCTAssertTrue(secret.isDarkPage, "A private tab keeps its choice while it is open")
        XCTAssertNil(browser.site(for: page).darkPage, "A private choice leaves no site setting behind")
        browser.updateSite(for: page) { $0.darkPage = false }
        _ = try await reloaded(secret)
        XCTAssertFalse(secret.isDarkPage, "Website Settings overrides a private tab's own choice")

        browser.select(tab)
        // The same fixture under another name is another site.
        var elsewhere = try XCTUnwrap(URLComponents(url: page, resolvingAgainstBaseURL: false))
        elsewhere.host = "localhost"
        let next = try XCTUnwrap(elsewhere.url)
        await completedNavigation(of: tab) {
            tab.load(next)
            tab.toggleDarkPage()
        }
        XCTAssertEqual(browser.site(for: page).darkPage, true, "A load on its way leaves the choice with the page on screen")
        XCTAssertNil(browser.site(for: next).darkPage)
    }

    private func privateDarkBrowser(_ fixture: BrowserFixture, blocking: Bool) async -> BrowserStore {
        fixture.defaults.set(true, forKey: BrowserTab.privateDarkPagesKey)
        fixture.defaults.set(blocking, forKey: BrowserStore.privateBlockingKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let tab = browser.newTab(isPrivate: true, select: false)
        tab.stylesheetConfiguration.protocolClasses = [FixtureSheet.self]
        // Only the synthetic HTTPS origin is supplied by URLProtocol instead of WebKit.
        // Exercise the real frame policy for every other address, with shields both on and off.
        tab.stylesheetPolicy = { address, frame, view in
            if URL(string: address)?.host == "assets.example" { return true }
            return try await DarkPages.allowsStylesheet(address, in: frame, of: view)
        }
        browser.select(tab)
        return browser
    }

    func testDisablingShieldsStillRespectsDocumentStylePolicy() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await privateDarkBrowser(fixture, blocking: false)
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <meta http-equiv="Content-Security-Policy" content="style-src 'unsafe-inline'">
            <style>@import url("https://forbidden.example/card.css");</style>
            """.utf8)) }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        let denied = try await view.callAsyncJavaScript("""
            try {
              await webkit.messageHandlers.darkPages.postMessage('https://forbidden.example/card.css');
              return false;
            } catch { return true; }
            """, contentWorld: .defaultClient)
        XCTAssertEqual(denied as? Bool, true)
    }

    func testRemovingAFrameReleasesItsStylesheetSlots() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await privateDarkBrowser(fixture, blocking: false)
        let name = "hold-" + UUID().uuidString
        let imports = (0..<4).map { "<style>@import url('https://assets.example/card.css?\(name)&slot=\($0)');</style>" }.joined()
        let local = try LocalPageFixture { path in
            let html = path == "/frame"
                ? "<meta http-equiv=\"Content-Security-Policy\" content=\"style-src 'unsafe-inline'\">" + imports
                : "<iframe src='/frame'></iframe>"
            return ("text/html", Data(html.utf8))
        }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        let started = expectation(forNotification: Notification.Name(name), object: nil)
        started.expectedFulfillmentCount = 4
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        await fulfillment(of: [started], timeout: 15)
        let loaded = try await view.callAsyncJavaScript("""
            document.querySelector('iframe').remove();
            try { return !!(await webkit.messageHandlers.darkPages.postMessage('https://assets.example/card.css')); }
            catch { return false; }
            """, contentWorld: .defaultClient)
        XCTAssertEqual(loaded as? Bool, true, "A removed frame must not starve the parent")
    }

    func testTurningDarkPagesBackOnReleasesOccupiedSlots() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await privateDarkBrowser(fixture, blocking: false)
        let local = try LocalPageFixture { _ in ("text/html", Data("<body>Article</body>".utf8)) }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        let name = "hold-" + UUID().uuidString
        let started = expectation(forNotification: Notification.Name(name), object: nil)
        started.expectedFulfillmentCount = 4
        _ = try await view.callAsyncJavaScript("""
            const bridge = webkit.messageHandlers.darkPages;
            window.requests = Promise.allSettled(Array.from({length: 4}, () =>
              bridge.postMessage('https://assets.example/card.css?' + name)));
            """, arguments: ["name": name], contentWorld: .defaultClient)
        await fulfillment(of: [started], timeout: 15)
        tab.toggleDarkPage()
        _ = try await view.callAsyncJavaScript("await window.requests", contentWorld: .defaultClient)
        tab.toggleDarkPage()
        let loaded = try await view.callAsyncJavaScript("""
            try { return !!(await webkit.messageHandlers.darkPages.postMessage('https://assets.example/card.css')); }
            catch { return false; }
            """, contentWorld: .defaultClient)
        XCTAssertEqual(loaded as? Bool, true, "Cancelled requests must release the occupied slots")
    }

    func testStylesheetBudgetChargesOnlyDeliveredBytesAcrossCancellation() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureSheet.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let capacity = 32_768
        var remaining = capacity
        func read(_ count: Int, cancel: Bool = false) async throws -> String {
            let url = try XCTUnwrap(URL(string: "https://assets.example/card.css?\(count)"))
            return try await DarkPages.stylesheet(url, session: session, limit: remaining) { charge in
                guard charge <= remaining else { return false }
                remaining -= charge
                if cancel && remaining == 0 { withUnsafeCurrentTask { $0?.cancel() } }
                return true
            }
        }
        let partial = Task { try await read(16_385, cancel: true) }
        _ = await partial.result
        XCTAssertTrue(partial.isCancelled, "The first byte of the second chunk must reach the reader")
        XCTAssertEqual(remaining, capacity - 16_385)
        let tiny = try await read(1)
        XCTAssertEqual(tiny.utf8.count, 1)
        XCTAssertEqual(remaining, capacity - 16_386)
        let rest = try await read(capacity - 16_386)
        XCTAssertEqual(rest.utf8.count, capacity - 16_386)
        XCTAssertEqual(remaining, 0)
    }

    func testNativeStylesheetBudgetBelongsToTheDocument() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await privateDarkBrowser(fixture, blocking: false)
        let local = try LocalPageFixture { _ in ("text/html", Data("<body>Article</body>".utf8)) }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let first = try local.url("/article"), second = try local.url("/next")
        await completedNavigation(of: tab) { tab.load(first) }
        let load = """
            const bridge = webkit.messageHandlers.darkPages;
            let loaded = 0;
            for (let i = 0; i < count; ++i) {
              try {
                await bridge.postMessage('https://assets.example/card.css?' + i);
                loaded++;
              } catch { break; }
            }
            return loaded;
            """
        let limited = try await view.callAsyncJavaScript(load, arguments: ["count": 33], contentWorld: .defaultClient)
        XCTAssertEqual(limited as? Int, 32)
        await completedNavigation(of: tab) { tab.load(second) }
        let next = try await view.callAsyncJavaScript(load, arguments: ["count": 1], contentWorld: .defaultClient)
        XCTAssertEqual(next as? Int, 1)
    }

    func testPrivateDarkPageThemesCrossOriginSheet() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await privateDarkBrowser(fixture, blocking: false)
        let local = try LocalPageFixture { _ in
            ("text/html", Data("""
                <meta http-equiv="Content-Security-Policy" content="style-src 'unsafe-inline'">
                <style>@import url("https://assets.example/card.css");</style>
                <div id=card>Card</div>
                """.utf8))
        }
        let tab = try XCTUnwrap(browser.selectedTab)
        let view = tab.displayWebView()
        let window = try showing(view)
        defer { window.isHidden = true; window.rootViewController = nil }
        let page = try local.url()
        await completedNavigation(of: tab) { tab.load(page) }
        XCTAssertFalse(view.configuration.websiteDataStore.isPersistent)
        XCTAssertNil(tab.stylesheetConfiguration.httpCookieStorage)
        XCTAssertNil(tab.stylesheetConfiguration.urlCredentialStorage)
        XCTAssertNil(tab.stylesheetConfiguration.urlCache)
        let legacy = try await view.callAsyncJavaScript("""
            return await webkit.messageHandlers.darkPages.postMessage('https://assets.example/card.css?legacy');
            """, contentWorld: .defaultClient)
        XCTAssertEqual(legacy as? String, ".café{}")
        let styled = expectation(description: "The cross-origin background is themed")
        view.callAsyncJavaScript("""
            const card = document.querySelector('#card');
            const color = () => getComputedStyle(card).backgroundColor;
            if (!globalThis.DarkReader?.isEnabled() || color() !== 'rgba(0, 0, 0, 0)') return color();
            return new Promise(resolve => {
              const observer = new MutationObserver(() => {
                if (color() === 'rgba(0, 0, 0, 0)') return;
                observer.disconnect();
                resolve(color());
              });
              observer.observe(document.head, {childList: true, subtree: true});
            });
            """, arguments: [:], in: nil, in: .defaultClient) { result in
                XCTAssertEqual(try? result.get() as? String, "rgb(24, 26, 27)")
                styled.fulfill()
            }
        await fulfillment(of: [styled], timeout: 15)
    }

    func testRemovingDarkPageOverrideRestoresTheOpenDocument() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set("Off", forKey: BrowserTab.darkPagesKey)
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("""
            <body style="background:white">Light<iframe srcdoc="<body style='background:white'>Light"></iframe></body>
            """.utf8)) }
        let page = try local.url()
        let tab = try XCTUnwrap(browser.selectedTab)
        await completedNavigation(of: tab) { tab.load(page); _ = tab.displayWebView() }
        let view = try XCTUnwrap(tab.loadedWebView)
        let dark = expectation(description: "The page was darkened")
        let state = tab.$isDarkPage.first { $0 }.sink { _ in dark.fulfill() }
        defer { state.cancel() }
        browser.updateSite(for: page) { $0.darkPage = true }
        await fulfillment(of: [dark], timeout: 15)
        let backgrounds = """
            [document, frames[0].document].map(doc => doc.defaultView.getComputedStyle(doc.body).backgroundColor)
            """
        let themed = try await view.evaluateJavaScript(backgrounds)
        XCTAssertEqual(themed as? [String], ["rgb(24, 26, 27)", "rgb(24, 26, 27)"])
        browser.updateSite(for: page) { $0.darkPage = nil }
        let restored = try await view.evaluateJavaScript(backgrounds)
        XCTAssertEqual(restored as? [String], ["rgb(255, 255, 255)", "rgb(255, 255, 255)"])
        XCTAssertFalse(tab.isDarkPage)
        XCTAssertEqual(local.count("/"), 1)
    }

    func testDarkPageDefaultsAndZoomFollowTheCurrentSite() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let local = try LocalPageFixture { _ in ("text/html", Data("<body style='background:white'>Light</body>".utf8)) }
        let page = try local.url()
        for (choice, privateMode, style) in [("On", false, UIUserInterfaceStyle.light), ("Off", true, .light),
                                              ("Match System", false, .dark), ("Match System", false, .light)] {
            fixture.defaults.set(choice, forKey: BrowserTab.darkPagesKey)
            fixture.defaults.set(privateMode, forKey: BrowserTab.privateDarkPagesKey)
            let tab = browser.newTab(isPrivate: privateMode)
            let view = tab.displayWebView()
            let window = try showing(view, style: style)
            defer { window.isHidden = true; window.rootViewController = nil }
            view.updateTraitsIfNeeded()
            XCTAssertEqual(view.traitCollection.userInterfaceStyle, style)
            browser.updateSite(for: page) { $0.darkPage = false; $0.zoom = 1.25 }
            await completedNavigation(of: tab) { tab.load(page) }
            tab.defaultZoom = 1
            XCTAssertEqual(tab.effectiveZoom, 1.25)
            tab.zoom = 1.5
            XCTAssertEqual(tab.effectiveZoom, 1.5)
            browser.forgetSite("127.0.0.1")
            tab.zoom = nil
            XCTAssertEqual(tab.effectiveZoom, 1)
            let applied = try await view.evaluateJavaScript(
                "getComputedStyle(document.body).backgroundColor !== 'rgb(255, 255, 255)'", contentWorld: .defaultClient)
            XCTAssertEqual(applied as? Bool, privateMode || choice == "On" || style == .dark)
            browser.close(tab)
        }
    }

    func testNextTabInTheSecondPaneChangesOnlyThatPane() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        defer { browser.noteLeaving() }
        let first = try XCTUnwrap(browser.selectedTab)
        let second = browser.newTab(select: false), third = browser.newTab(select: false)
        browser.openInSplitView(second)
        browser.perform(.nextTab, in: second)
        XCTAssertEqual(browser.selectedTabID, first.id)
        XCTAssertEqual(browser.splitTabID, third.id)
        // The tab the other pane shows is passed over, so the next press keeps going round.
        browser.perform(.nextTab, in: third)
        XCTAssertEqual(browser.splitTabID, second.id)
        XCTAssertEqual(browser.selectedTabID, first.id)
    }

    func testResettingOneSiteLeavesAnotherSitesSettings() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        defer { browser.noteLeaving() }
        let first = try XCTUnwrap(browser.selectedTab), second = browser.newTab(select: false)
        first.url = URL(string: "https://first.test/a")
        second.url = URL(string: "https://second.test/b")
        for tab in [first, second] {
            browser.updateSite(for: tab.url) { $0.zoom = 1.25; $0.darkPage = true }
            browser.toggleShields(for: tab)
        }
        XCTAssertTrue(browser.siteHasOwnSettings(first.url))
        browser.resetSite(for: first)
        XCTAssertFalse(browser.siteHasOwnSettings(first.url))
        XCTAssertTrue(browser.shieldsAreEnabled(for: first.url))
        XCTAssertEqual(browser.site(for: second.url), SiteSettings(zoom: 1.25, darkPage: true))
        XCTAssertFalse(browser.shieldsAreEnabled(for: second.url))
    }

    func testSystemActionsPreserveThePageAndResolveOnlyCurrentFavorites() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let original = URL(string: "https://original.example/")!
        browser.open(original)
        browser.open(URL(string: "xenon://private")!)
        XCTAssertTrue(browser.selectedTab?.isPrivate == true)
        let favorite = QuickLink(title: "Saved", address: "https://saved.example/a?b=1#part")
        browser.keepShortcut(favorite)
        let request = URL(string: "xenon://favorite/\(favorite.id)")!
        browser.open(request)
        XCTAssertEqual(browser.selectedTab?.url?.absoluteString, favorite.address)
        XCTAssertFalse(try XCTUnwrap(browser.selectedTab).isPrivate)
        browser.removeShortcut(favorite)
        browser.open(request)
        XCTAssertEqual(browser.tabs.map(\.url), [original, nil, URL(string: favorite.address)])
    }

    func testWidgetUsesTheCurrentSearchEngineForSavedQueries() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let saved = QuickLink(title: "Planets", address: "nearby planets")
        browser.keepShortcut(saved)
        browser.preferences.searchEngine = .brave
        browser.open(BrowserEntry.link("favorite/\(saved.id)"))
        XCTAssertEqual(browser.selectedTab?.url, SearchEngine.brave.searchURL(for: saved.address))
    }

    func testWidgetReadingStateSurvivesReopeningAndSkipsRemovedPages() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let directory = fixture.directory.appending(path: "Incoming", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let article = URL(string: "https://reading.example/article?source=test#paragraph")!
        browser.toggleReadingList("Article", article)
        let saved = try XCTUnwrap(browser.readingList.first)
        XCTAssertThrowsError(try BrowserEntry.widgetPages(in: directory))
        XCTAssertTrue(try SystemLibrary.publishWidget(in: directory, bookmarks: [], reading: [saved], favorites: []))
        let snapshot = try Data(contentsOf: BrowserEntry.widgetFile(in: directory))
        XCTAssertFalse(String(decoding: snapshot, as: UTF8.self).contains("reading.example"))
        try BrowserEntry.ReadingChange(id: saved.id, read: true).save(in: directory)
        let shown = try BrowserEntry.widgetPages(in: directory)
        XCTAssertEqual(shown["reading"]?.first?.read, true)
        let changes = try BrowserEntry.ReadingChange.pending(in: directory).map(\.1)
        browser.applyReadingChanges(changes)
        XCTAssertNotNil(browser.readingList.first?.readAt)
        browser.removeReading(saved)
        browser.toggleReadingList("Saved again", article)
        browser.applyReadingChanges(changes)
        XCTAssertNil(try XCTUnwrap(browser.readingList.first).readAt)
    }

    func testRejectMalformedIncomingLink() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        browser.open(URL(string: "https:missing-host")!)
        XCTAssertNil(browser.selectedTab?.url)
    }

    func testMovingBetweenWindowsTransfersTheLiveTabWithoutClosingIt() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let source = await fixture.browser()
        let destination = fixture.launch(sceneID: "second", sharing: source)
        await destination.finishRestoration()
        let target = try XCTUnwrap(destination.selectedTab)
        let moving = source.newTab(url: URL(string: "https://moving.example/"))
        let view = moving.displayWebView()
        let secret = source.newTab(isPrivate: true, select: false)
        XCTAssertFalse(destination.reorder(secret.id, onto: target.id))
        XCTAssertTrue(destination.reorder(moving.id, onto: target.id))
        XCTAssertTrue(destination.selectedTab === moving)
        XCTAssertTrue(destination.selectedTab?.loadedWebView === view)
        XCTAssertFalse(source.tabs.contains { $0 === moving })
        XCTAssertTrue(source.recentlyClosed.isEmpty)
        XCTAssertEqual(source.tabCloseEvents, 0)
        XCTAssertFalse(destination.reorder(moving.id, onto: moving.id))
        XCTAssertEqual(destination.tabs.count, 2)
    }

    func testIncomingAddressStaysPublicAndPreservesItsScheme() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let incoming = try XCTUnwrap(URL(string: "http://example.test:8080/path"))
        browser.open(incoming)
        XCTAssertEqual(browser.selectedTab?.url, incoming)
        XCTAssertFalse(browser.preferences.privacy.upgradeConnections)
        let marker = UUID().uuidString
        let page = try XCTUnwrap(SearchEngine.kagi.searchURL(for: "ordinary"))
        let signed = Kagi.signedIn(page, token: marker)
        browser.open(signed)
        let tab = try XCTUnwrap(browser.selectedTab)
        XCTAssertTrue(tab.url == page && tab.editableAddress == page.absoluteString)
        if DiagnosticLog.isEnabled {
            let line = DiagnosticLog.redacted(signed, isPrivate: false)
            XCTAssertTrue(line.contains("ordinary") && !line.contains(marker))
            XCTAssertEqual(DiagnosticLog.redacted(signed, isPrivate: true), "<private>")
        }
        await browser.noteLeaving().value
    }

    func testSessionSettingStaysOutOfPublicAndSavedAddresses() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let name = "KagiTests." + UUID().uuidString
        let defaults = try XCTUnwrap(RecordingDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let isolated = KagiSession(read: { defaults.string(forKey: "synthetic-session") },
                                   write: { defaults.set($0, forKey: "synthetic-session") })
        let browser = await fixture.browser(kagi: isolated)
        let first = UUID().uuidString
        let marker = UUID().uuidString
        let accepted = await browser.setKagiSession(first)
        XCTAssertTrue(accepted)
        let firstToken = await fixture.browser(kagi: isolated).kagiToken == first
        XCTAssertTrue(firstToken)
        let rejected = await browser.setKagiSession("not a link")
        XCTAssertFalse(rejected)
        XCTAssertEqual(defaults.string(forKey: "synthetic-session"), first)
        let updated = await browser.setKagiSession(marker)
        XCTAssertTrue(updated)
        let latestToken = await fixture.browser(kagi: isolated).kagiToken == marker
        XCTAssertTrue(latestToken)
        let publicPage = try XCTUnwrap(SearchEngine.kagi.searchURL(for: "ordinary"))
        let signed = Kagi.signedIn(publicPage, token: marker)
        XCTAssertTrue(signed.absoluteString.contains(marker))
        let tab = try XCTUnwrap(browser.selectedTab)
        tab.load(signed)
        tab.onNavigation?(tab, signed, "Ordinary page", true)
        await browser.noteLeaving().value
        let page = try XCTUnwrap(tab.url)
        XCTAssertTrue(page == publicPage && tab.editableAddress == publicPage.absoluteString)
        XCTAssertTrue(browser.history.first?.url == publicPage)
        XCTAssertEqual(browser.history.first?.title, "Ordinary page")
        let session = try fixture.read([BrowserFixture.Tab].self, key: "browser.session.v1")
        XCTAssertTrue(session.first?.url == publicPage)
        let data = try PropertyListSerialization.data(fromPropertyList: fixture.defaults.dictionaryRepresentation(),
                                                       format: .binary, options: 0)
        XCTAssertNil(data.range(of: Data(marker.utf8)))
        var draft = XenonFeedbackDraft()
        draft.open(mode: .pageProblem, pageContext: XenonPageContext(url: page, isPrivate: false))
        draft.siteSharing = .fullURL
        XCTAssertTrue(draft.reportBody.contains("ordinary") && !draft.reportBody.contains(marker))
        XCTAssertFalse(DiagnosticLog.redacted(signed, isPrivate: false).contains(marker))
        let removed = await browser.setKagiSession(nil)
        XCTAssertTrue(removed)
        let cleared = await fixture.browser(kagi: isolated).kagiToken
        XCTAssertNil(cleared)
    }

    func testSavedSectionsReopenIndependentlyWhileVisitsAggregate() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let tab = try XCTUnwrap(browser.selectedTab)
        let sections = try ["one", "two"].map { try XCTUnwrap(URL(string: "https://example.test/page#\($0)")) }
        let imported = BookmarkFile.bookmarks(fromHTML: BookmarkFile.html(for:
            sections.map { Bookmark(title: "Section", url: $0) }))
        let added = try await browser.importBookmarks(imported)
        let duplicates = try await browser.importBookmarks(imported)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(duplicates, 0)
        let exported = BookmarkFile.bookmarks(fromHTML: BookmarkFile.html(for: browser.bookmarks))
        XCTAssertEqual(exported.map(\.url), sections)
        for page in exported {
            browser.navigate(page.url.absoluteString, in: tab)
            XCTAssertEqual(tab.url, page.url)
            browser.toggleReadingList(for: tab)
            tab.onNavigation?(tab, page.url, page.title, true)
        }
        XCTAssertEqual(browser.history.map(\.visitCount), [2])
        XCTAssertEqual(browser.readingList.map(\.url), Array(sections.reversed()))
        browser.toggleReadingList(for: tab)
        browser.toggleBookmark(for: tab)
        XCTAssertEqual(browser.readingList.map(\.url), [sections[0]])
        XCTAssertEqual(browser.bookmarks.map(\.url), [sections[0]])
        await browser.noteLeaving().value
    }

    func testNewWindowSubmitsTheOriginalFormOnce() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { path in
            let form = """
            <form method="post" action="/receipt" target="_blank">
            <input name="note" value="one+two"></form>
            """
            return ("text/html", Data((path == "/receipt" ? "<!doctype html><title>Receipt</title><p>Saved</p>" : form).utf8))
        }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        browser.newGroup(named: "Source")
        let source = try XCTUnwrap(browser.selectedTab)
        let url = try local.url()
        await completedNavigation(of: source) { source.load(url); _ = source.displayWebView() }
        let view = try XCTUnwrap(source.loadedWebView)
        view.uiDelegate?.webViewDidClose?(view)
        XCTAssertTrue(browser.selectedTab === source)
        let previous = browser.newTab(select: false, url: try local.url("/previous"))
        browser.close(previous)
        // The ordinary close successor is deliberately not the opener.
        browser.newTab(select: false, url: try local.url("/other"))
        view.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let opened = expectation(description: "The new tab finished loading")
        let titled = expectation(description: "WebKit published the receipt title")
        var titleObserver: AnyCancellable?
        let observer = browser.$tabs.dropFirst().first().sink { tabs in
            guard let child = tabs.last else { return }
            titleObserver = child.$title.first { $0 == "Receipt" }.sink { _ in titled.fulfill() }
            let record = child.onNavigation
            child.onNavigation = { tab, url, title, counts in
                record?(tab, url, title, counts)
                opened.fulfill()
            }
            _ = child.displayWebView()
        }
        defer { observer.cancel(); titleObserver?.cancel() }
        _ = try await view.evaluateJavaScript("document.forms[0].submit()")
        await fulfillment(of: [opened, titled], timeout: 15)
        XCTAssertEqual(local.submissions("/receipt"), ["POST note=one%2Btwo"])
        XCTAssertEqual(browser.selectedTab?.title, "Receipt")
        XCTAssertEqual(browser.selectedTab?.group, source.group)
        XCTAssertTrue(source.loadedWebView === view)
        let receipt = try XCTUnwrap(browser.selectedTab)
        await browser.noteLeaving().value
        let restored = await fixture.browser()
        XCTAssertEqual(restored.history.first?.url, receipt.url)
        XCTAssertEqual(restored.selectedTab?.url, receipt.url)
        let restoredView = try XCTUnwrap(restored.selectedTab?.displayWebView())
        restoredView.uiDelegate?.webViewDidClose?(restoredView)
        XCTAssertEqual(restored.selectedTab?.url, receipt.url)

        let closed = expectation(description: "WebKit closed the receipt")
        let removal = browser.$tabs.first { !$0.contains { $0 === receipt } }.sink { _ in closed.fulfill() }
        defer { removal.cancel() }
        _ = try await receipt.displayWebView().evaluateJavaScript("window.close()")
        await fulfillment(of: [closed], timeout: 15)
        XCTAssertTrue(browser.selectedTab === source)
        XCTAssertEqual(browser.undoTabs.map(\.id), [previous.id])
        XCTAssertEqual(browser.recentlyClosed.map(\.id), [previous.id])
    }

    func testPrivateCompanionWindowKeepsItsStoreAndLeavesTheFrontPageAlone() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let primary = try XCTUnwrap(browser.selectedTab)
        let source = browser.newTab(isPrivate: true, select: false)
        browser.openInSplitView(source)
        let local = try LocalPageFixture { _ in ("text/html", Data("<title>Companion</title>".utf8)) }
        let page = try local.url()
        await completedNavigation(of: source) { source.load(page); _ = source.displayWebView() }
        let configuration = try XCTUnwrap(source.loadedWebView?.configuration)
        let child = try XCTUnwrap(source.onOpenWindow?(configuration, try local.url("/link"), nil))
        let window = try XCTUnwrap(browser.splitTab)
        XCTAssertTrue(window.isPrivate)
        XCTAssertTrue(window.displayWebView() === child)
        XCTAssertTrue(child.configuration.websiteDataStore === configuration.websiteDataStore)
        XCTAssertFalse(child.configuration.userContentController === source.loadedWebView?.configuration.userContentController)
        XCTAssertTrue(browser.selectedTab === primary)
        child.uiDelegate?.webViewDidClose?(child)
        XCTAssertTrue(browser.splitTab === source)
        XCTAssertTrue(browser.selectedTab === primary)
        let orphan = try XCTUnwrap(source.onOpenWindow?(configuration, page, nil))
        browser.close(source)
        XCTAssertNil(source.onOpenWindow?(configuration, page, nil))
        XCTAssertTrue(browser.splitTab?.loadedWebView === orphan)
        orphan.uiDelegate?.webViewDidClose?(orphan)
        XCTAssertNil(browser.splitTab)
        XCTAssertTrue(browser.history.isEmpty)
    }

    func testWindowCloseRequiresTheLiveChildAndKeepsBackgroundFocus() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let source = try XCTUnwrap(browser.selectedTab)
        let view = source.displayWebView()
        let url = try XCTUnwrap(URL(string: "about:blank#child"))
        let child = try XCTUnwrap(source.onOpenWindow?(view.configuration, url, nil))
        let window = try XCTUnwrap(browser.selectedTab)
        child.uiDelegate?.webViewDidClose?(view)
        XCTAssertTrue(browser.selectedTab === window)
        let front = browser.newTab()
        child.uiDelegate?.webViewDidClose?(child)
        XCTAssertEqual(browser.tabCloseEvents, 0)
        XCTAssertEqual(browser.tabs.map(\.id), [source.id, front.id])
        XCTAssertTrue(browser.selectedTab === front)

        browser.select(source)
        let orphan = try XCTUnwrap(source.onOpenWindow?(view.configuration, url, nil))
        browser.close(source)
        child.uiDelegate?.webViewDidClose?(child)
        XCTAssertTrue(browser.selectedTab?.loadedWebView === orphan)
        orphan.uiDelegate?.webViewDidClose?(orphan)
        XCTAssertTrue(browser.selectedTab === front)
        XCTAssertEqual(browser.tabs.map(\.id), [front.id])
    }

    func testChildCallbackStaysLiveButOutOfSavedBrowsingData() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let local = try LocalPageFixture { path in
            ("text/html", Data("<title>\(path)</title><p>Finished</p>".utf8))
        }
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let source = try XCTUnwrap(browser.selectedTab)
        let page = try local.url("/article?code=ordinary")
        await completedNavigation(of: source) { source.load(page); _ = source.displayWebView() }
        let callback = try local.url("/return?state=local&code=fixture-result")
        let view = try XCTUnwrap(source.onOpenWindow?(source.displayWebView().configuration, callback, nil))
        let child = try XCTUnwrap(browser.selectedTab)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.rootViewController?.view = view
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        await completedNavigation(of: child) { child.load(callback) }
        let location = try await view.evaluateJavaScript("location.href")
        XCTAssertEqual(location as? String, callback.absoluteString)
        let preview: UIImage? = await withCheckedContinuation { continuation in
            child.capturePagePreview { continuation.resume(returning: $0) }
        }
        XCTAssertNil(preview)
        func checkSavedPages() async throws {
            await browser.noteLeaving().value
            XCTAssertEqual(browser.history.map(\.url), [page])
            let saved = try fixture.read([BrowserFixture.Tab].self, key: "browser.session.v1")
            XCTAssertEqual(saved.map(\.url), [page])
            let restored = await fixture.browser()
            XCTAssertEqual(restored.tabs.map(\.url), [page])
            XCTAssertEqual(restored.history.map(\.url), [page])
            XCTAssertTrue(restored.recentlyClosed.isEmpty)
            XCTAssertTrue(browser.undoTabs.isEmpty)
            XCTAssertNil(fixture.defaults.data(forKey: "browser.launchPicture.v1"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.appending(path: "LaunchPicture.jpg").path))
        }
        try await checkSavedPages()
        // Removing the result from the address does not replace the callback document or its title.
        let clean = try local.url("/return")
        let rewritten = expectation(description: "The callback replaced its history entry")
        let address = child.$url.first { $0 == clean }.sink { _ in rewritten.fulfill() }
        defer { address.cancel() }
        _ = try await view.evaluateJavaScript("history.replaceState(null, '', '/return')")
        await fulfillment(of: [rewritten], timeout: 15)
        try await checkSavedPages()
        view.uiDelegate?.webViewDidClose?(view)
        XCTAssertTrue(browser.selectedTab === source)
        try await checkSavedPages()
    }

    func testManualCloseOmitsOnlyTheCallbackChild() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let source = try XCTUnwrap(browser.selectedTab)
        let page = try XCTUnwrap(URL(string: "https://example.test/receipt"))
        let configuration = source.displayWebView().configuration
        _ = try XCTUnwrap(source.onOpenWindow?(configuration, page, nil))
        let receipt = try XCTUnwrap(browser.selectedTab)
        let callback = try XCTUnwrap(URL(string: "https://example.test/return#access_token=fixture-result"))
        _ = try XCTUnwrap(receipt.onOpenWindow?(receipt.displayWebView().configuration, callback, nil))
        let child = try XCTUnwrap(browser.selectedTab)
        XCTAssertEqual(child.url, callback)
        await browser.noteLeaving().value
        let restoredPages = await fixture.browser().tabs.compactMap(\.url)
        XCTAssertEqual(restoredPages, [page])
        browser.close([receipt.id, child.id])
        XCTAssertEqual(browser.undoTabs.map(\.url), [page])
        XCTAssertEqual(browser.recentlyClosed.map(\.url), [page])
    }

    func testPrivateLockDismissesMarkup() async throws {
        try await checkLockedOutput(markup: true)
    }

    func testPrivateLockDismissesExport() async throws {
        try await checkLockedOutput(markup: false)
    }

    private func checkLockedOutput(markup: Bool) async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        await browser.setPrivateLock(true)
        let tab = browser.newTab(isPrivate: true)
        let view = tab.displayWebView()
        let window = try showing(view)
        let root = try XCTUnwrap(window.rootViewController)
        defer {
            root.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 320, height: 480)).pdfData {
            $0.beginPage()
            "Private article".draw(at: CGPoint(x: 10, y: 10), withAttributes: nil)
        }
        let document = try PageDocument(data: data)
        XCTAssertTrue(tab.isDisplayedInWindow() && !tab.isPrivateLocked())
        XCTAssertTrue(tab.loadedWebView?.window === window)
        XCTAssertNil(tab.pageError)
        tab.present(document, markup: markup)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                guard let output = root.presentedViewController else { return false }
                return output.viewIfLoaded?.window != nil && !output.isBeingPresented
            }
        }, object: nil)
        await fulfillment(of: [visible], timeout: 15)
        let output = try XCTUnwrap(root.presentedViewController)
        // Two in-flight PDF generations can finish after the first viewer is already visible.
        let second = try PageDocument(data: data)
        tab.present(second, markup: !markup)
        XCTAssertTrue(root.presentedViewController === output)
        browser.noteBackgrounding()
        XCTAssertTrue(browser.isLocked(tab))
        XCTAssertTrue(output.view.isHidden, "The private document must be hidden as soon as the tab locks")
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { root.presentedViewController == nil }
        }, object: nil)
        await fulfillment(of: [dismissed], timeout: 15)
    }

    func testPrivateLockNeedsOwnerConfirmationAndRelocksOnBackground() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        var ownerResults = [false, false, true]
        let browser = await fixture.browser { _ in ownerResults.removeFirst() }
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
        let browser = await fixture.browser { _ in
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
        await browser.noteLeaving().value

        XCTAssertTrue(browser.isLocked(tab))
        XCTAssertTrue(browser.listedTabs(private: true).isEmpty)
    }

    func testOnlyAForegroundNewTabDismissesUndoAndStillAllowsReopening() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let url = try XCTUnwrap(URL(string: "https://closed.example/"))
        let page = browser.newTab(url: url)
        browser.close(page)
        XCTAssertEqual(browser.undoTabs.map(\.id), [page.id])

        browser.newTab(select: false)
        XCTAssertEqual(browser.undoTabs.map(\.id), [page.id])
        let start = browser.newTab()
        XCTAssertTrue(browser.undoTabs.isEmpty)
        XCTAssertEqual(browser.recentlyClosed.map(\.url), [url])

        browser.perform(.reopenClosedTab, in: start)
        XCTAssertEqual(browser.selectedTab?.url, url)
        await browser.noteLeaving().value
    }

    func testReopeningFromStartPageKeepsTheCurrentTabAndRestoresTheGroupPosition() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let start = try XCTUnwrap(browser.selectedTab)
        browser.newGroup(named: "Work")
        let group = try XCTUnwrap(browser.currentGroup)
        let url = try XCTUnwrap(URL(string: "https://closed.example/"))
        let page = browser.newTab(url: url)
        let neighbor = browser.newTab()
        browser.close(page)
        browser.select(start)
        await browser.noteLeaving().value

        let relaunched = await fixture.browser()
        let original = try XCTUnwrap(relaunched.selectedTab)
        let recent = try XCTUnwrap(relaunched.recentlyClosed.first)
        relaunched.reopen(recent, in: original)
        await relaunched.noteLeaving().value
        XCTAssertEqual(relaunched.currentGroup, group)
        XCTAssertEqual(relaunched.selectedTab?.url, url)
        XCTAssertNil(original.url)
        XCTAssertEqual(relaunched.tabs(inGroup: group).map(\.url), [nil, url, neighbor.url])
        let emptyClosed = await fixture.browser().recentlyClosed.isEmpty
        XCTAssertTrue(emptyClosed)
    }

    func testClosingASetAfterRelaunchPreservesItsPinnedTabsAndTheirSelection() async throws {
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
        let browser = await fixture.browser()
        browser.close(Set(browser.listedTabs(private: false).map(\.id)))
        await browser.noteLeaving().value
        XCTAssertEqual(browser.tabs.map(\.url), [keep])
        XCTAssertEqual(browser.recentlyClosed.map(\.url), [close])
        let restored = await fixture.browser()
        XCTAssertEqual(restored.selectedTab?.url, keep)
        XCTAssertEqual(restored.currentGroup, group.id)
    }

    func testSearchAndReorderUseTabIdentityWithinTheUnlockedSide() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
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
        await browser.noteLeaving().value
        let restored = await fixture.browser()
        XCTAssertEqual(restored.listedTabs(private: false).map(\.url), [first.url, second.url, nil])
        XCTAssertEqual(restored.selectedTab?.url, second.url)
    }

    func testRemovingAGroupKeepsItsPagesAndSplitWithoutChangingSelection() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let main = try XCTUnwrap(browser.selectedTab)
        browser.newGroup(named: "Reading")
        let group = try XCTUnwrap(browser.currentGroup)
        let first = try XCTUnwrap(browser.selectedTab)
        let second = browser.newTab(url: URL(string: "https://second.example/"))
        browser.openInSplitView(first)
        browser.deleteGroup(group)
        await browser.noteLeaving().value
        XCTAssertTrue(browser.groups.isEmpty)
        XCTAssertNil(browser.currentGroup)
        XCTAssertEqual(browser.tabs(inGroup: nil).map(\.id), [main.id, first.id, second.id])
        XCTAssertEqual(browser.selectedTab?.id, second.id)
        XCTAssertEqual(browser.splitTab?.id, first.id)
        let restored = await fixture.browser()
        XCTAssertEqual(restored.tabs(inGroup: nil).map(\.url), [nil, nil, second.url])
        XCTAssertEqual(restored.selectedTab?.url, second.url)
        XCTAssertTrue(restored.recentlyClosed.isEmpty)
    }

    func testClosingGroupMembersKeepsPinsAndRecoversOnlyEligiblePages() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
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
        await browser.noteLeaving().value
        let restoredGroups = await fixture.browser().groups.map(\.name)
        XCTAssertEqual(restoredGroups, ["Articles", "Same"])

        browser.deleteGroup(empty, closingTabs: true)
        XCTAssertEqual(browser.selectedTab?.id, article.id)
        browser.deleteGroup(reading, closingTabs: true)
        await browser.noteLeaving().value
        let restored = await fixture.browser()
        XCTAssertTrue(restored.groups.isEmpty)
        XCTAssertEqual(restored.tabs.map(\.isPinned), [true, false, false])
        XCTAssertEqual(restored.recentlyClosed.map(\.url), [article.url])
        XCTAssertEqual(browser.splitTabID, main.id)
        XCTAssertEqual(browser.selectedTabID, browser.tabs.last?.id)
        browser.undoClose()
        XCTAssertEqual(browser.selectedTab?.url, article.url)
        XCTAssertNil(browser.currentGroup)
        XCTAssertEqual(browser.tabs.map(\.url), [nil, nil, nil, article.url])
        await browser.noteLeaving().value
    }

    func testOnlyAnActiveNewTabPreparesWebKitBeforeTheFirstAddress() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        defer { browser.noteLeaving() }
        let start = try XCTUnwrap(browser.selectedTab)
        let background = browser.newTab(select: false)
        XCTAssertNil(start.loadedWebView)
        XCTAssertNil(background.loadedWebView)
        XCTAssertEqual(browser.tabOpenEvents, 0)

        let blank = browser.newTab(in: TabSet(isPrivate: true, group: nil))
        XCTAssertEqual(browser.tabOpenEvents, 1)
        let prepared = try XCTUnwrap(blank.loadedWebView)
        XCTAssertFalse(prepared.configuration.websiteDataStore.isPersistent)
        XCTAssertNil(prepared.url)
        XCTAssertFalse(prepared.isLoading)
        browser.select(start)
        XCTAssertNil(blank.loadedWebView)
        fixture.defaults.set(true, forKey: BrowserStore.privateLockKey)
        XCTAssertNil(browser.newTab(isPrivate: true).loadedWebView)
        XCTAssertEqual(browser.tabOpenEvents, 1)
        XCTAssertTrue(browser.recentlyClosed.isEmpty)
    }

    func testSwipeCloseUsesStrongerFeedbackThanTappingClose() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let browser = await fixture.browser()
        let start = try XCTUnwrap(browser.selectedTab)
        let card = browser.newTab()
        browser.close(card, swiped: true)
        XCTAssertEqual(browser.tabCloseFeedback, .medium)
        browser.close(start)
        XCTAssertEqual(browser.tabCloseFeedback, .soft)
        await browser.noteLeaving().value
    }

    func testBulkCloseWritesOnlyTheFinalSessionAndTenMostRecentTabs() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let group = TabGroup(name: "Work")
        let pages = try (0...21).map { index in
            BrowserFixture.Tab(title: "Page \(index)", url: try XCTUnwrap(URL(string: "about:blank#page\(index)")),
                               group: index == 0 ? nil : group.id, selected: index == 7 ? true : nil)
        }
        try fixture.write([group], key: "browser.groups.v1")
        try fixture.write(pages, key: "browser.session.v1")
        let browser = await fixture.browser()
        let survivor = browser.tabs[21]
        browser.openInSplitView(survivor)
        let sessionWrites = fixture.defaults.writeCount("browser.session.v1")
        let recentWrites = fixture.defaults.writeCount("browser.recentlyClosed.v1")

        let batch = Set(browser.tabs[1...20].map(\.id))
        browser.close(batch)
        XCTAssertEqual(browser.tabCloseEvents, 1)
        XCTAssertEqual(browser.tabCloseFeedback, .medium)
        browser.close(batch)
        XCTAssertEqual(browser.tabCloseEvents, 1)
        await browser.noteLeaving().value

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
        await browser.noteLeaving().value
        let recent = await fixture.browser().recentlyClosed.map(\.url)
        XCTAssertEqual(recent, pages[11...19].reversed().compactMap(\.url))
        browser.clearClosed()
        browser.undoClose()
        browser.reopen(removed)
        await browser.noteLeaving().value
        let restored = await fixture.browser()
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
        let browser = await fixture.browser()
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

    func testRestoresAllRegularTabsAndKeepsTheFrontTab() async throws {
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

        let browser = await fixture.browser()
        XCTAssertEqual(browser.tabs.map(\.url), pages.map(\.url))
        XCTAssertEqual(browser.tabs.map(\.title), pages.map(\.title))
        XCTAssertEqual(browser.tabs.map(\.group), pages.map(\.group))
        XCTAssertEqual(browser.selectedTab?.url, pages.last?.url)

        let privateTab = browser.newTab(isPrivate: true, select: false, url: URL(string: "about:blank#private"))
        XCTAssertTrue(privateTab.isPrivate)
        await browser.noteLeaving().value
        let saved = try fixture.read([BrowserFixture.Tab].self, key: "browser.session.v1")
        XCTAssertEqual(saved, pages)
        let restoredTitle = await fixture.browser().selectedTab?.title
        XCTAssertEqual(restoredTitle, pages.last?.title)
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
        kagi: KagiSession = KagiSession(read: { nil }, write: { _ in }),
        authenticateOwner: @escaping @MainActor (String) async -> Bool = { _ in false },
        handLink: @escaping @MainActor (URL, LinkApp?) async -> Bool = { _, _ in false }
    ) async -> BrowserStore {
        let browser = launch(data: data, filterLists: filterLists, icons: icons, kagi: kagi,
                             authenticateOwner: authenticateOwner, handLink: handLink)
        await browser.finishRestoration()
        return browser
    }

    func launch(
        sceneID: String = "single",
        supportsMultipleScenes: Bool = true,
        sharing: BrowserStore? = nil,
        data: WKWebsiteDataStore = .nonPersistent(),
        filterLists: FilterLists? = nil,
        icons: SiteIcons? = nil,
        kagi: KagiSession = KagiSession(read: { nil }, write: { _ in }),
        authenticateOwner: @escaping @MainActor (String) async -> Bool = { _ in false },
        handLink: @escaping @MainActor (URL, LinkApp?) async -> Bool = { _, _ in false }
    ) -> BrowserStore {
        let profile = sharing?.profile ?? BrowserStore.Profile(
            defaults: defaults, cachesDirectory: directory, supportsMultipleScenes: supportsMultipleScenes,
            kagiSession: kagi, websiteDataStore: data,
            siteIcons: icons ?? SiteIcons(directory: directory.appending(path: "Icons"), fetch: { _ in nil }),
            support: SupportStore(defaults: defaults),
            filterLists: filterLists ?? FilterLists(defaults: defaults, directory: directory.appending(path: "Fetched"),
                                                     bundled: [:], store: ruleStore),
            handLink: handLink, authenticateOwner: authenticateOwner
        )
        return profile.connect(sceneID)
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
    /// The file can finish before WebKit restores the address of the document that stayed open.
    @MainActor func observeDownload(_ downloads: DownloadStore, in view: WKWebView, returningTo page: URL,
                                    fulfilling expectation: XCTestExpectation) -> AnyCancellable {
        downloads.$completed.combineLatest(view.publisher(for: \.url))
            .first { file, address in file != nil && address == page }
            .sink { _ in expectation.fulfill() }
    }

    /// Waits off the main actor, so a fixture can hold a response until the test has looked at the page.
    nonisolated static func signalled(_ semaphore: DispatchSemaphore) -> Bool {
        semaphore.wait(timeout: .now() + 15) == .success
    }

    @MainActor func completedNavigation(of tab: BrowserTab, action: @escaping @MainActor () -> Void) async {
        await completedNavigation(of: tab, action: action, during: {})
    }

    /// `during` runs after the navigation starts and before it finishes.
    @MainActor func completedNavigation(of tab: BrowserTab, action: @escaping @MainActor () -> Void,
                                        during: @MainActor () async throws -> Void) async rethrows {
        let finished = expectation(description: "The browser processed the page's navigation")
        let record = tab.onNavigation
        tab.onNavigation = { tab, url, title, countsAsVisit in
            record?(tab, url, title, countsAsVisit)
            finished.fulfill()
        }
        defer { tab.onNavigation = record }
        action()
        try await during()
        await fulfillment(of: [finished], timeout: 15)
    }
}

/// A clock whose deadlines never arrive, so only the page's own reports move the tab on.
/// (`CoverClock` asserts the 3 s cover deadline, so it cannot stand in for other deadlines.)
private struct StoppedClock: Clock {
    var now: ContinuousClock.Instant { .now }
    var minimumResolution: Duration { .nanoseconds(1) }
    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
        // The stream never yields; cancelling the waiting task ends it.
        let (never, source) = AsyncStream<Void>.makeStream()
        for await _ in never { break }
        withExtendedLifetime(source) {}
        try Task.checkCancellation()
    }
}

private final class CoverClock: Clock, @unchecked Sendable {
    let now = ContinuousClock.now
    let minimumResolution = Duration.nanoseconds(1)
    let started = XCTestExpectation(description: "Native deadline is armed")
    private let lock = NSLock()
    private var nextSleep: XCTestExpectation?
    private var nextFinish: XCTestExpectation?
    private let ticks = AsyncStream<Void>.makeStream()

    func expectSleep(_ description: String) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: description)
        lock.withLock { nextSleep = expectation }
        return expectation
    }

    func expectFinish(_ description: String) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: description)
        lock.withLock { nextFinish = expectation }
        return expectation
    }

    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
        XCTAssertEqual(now.duration(to: deadline), .seconds(3))
        let (sleepExpectation, finishExpectation) = lock.withLock {
            let pair = (nextSleep, nextFinish)
            nextSleep = nil
            nextFinish = nil
            return pair
        }
        (sleepExpectation ?? started).fulfill()
        for await _ in ticks.stream { break }
        try Task.checkCancellation()
        finishExpectation?.fulfill()
    }

    func advance() { ticks.continuation.yield(()) }
}

final class RecordingDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    var beforeLibraryRead: (@Sendable () -> Void)?
    /// Runs before the first window's saved tabs are read off the main thread.
    var beforeSessionRead: (@Sendable () -> Void)?
    private(set) var readLibraryOnMain = false

    override func data(forKey key: String) -> Data? {
        if key == "browser.bookmarks.v1" {
            if Thread.isMainThread { readLibraryOnMain = true }
            else { beforeLibraryRead?() }
        }
        if key == "browser.session.v1", !Thread.isMainThread { beforeSessionRead?() }
        return super.data(forKey: key)
    }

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
