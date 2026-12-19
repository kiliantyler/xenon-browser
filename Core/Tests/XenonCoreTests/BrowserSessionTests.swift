#if !SWIFT_PACKAGE && os(iOS)
import Combine
import FeedbackIntakeClient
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
    func testHighlightSheetKeepsItsLayoutAcrossMeasuredPageHeights() {
        let tour = BrowserWalkthrough(highlights: ReleaseNotes.highlights)
        let window = BrowserWindow(size: CGSize(width: 580, height: 800), folds: false, usesBottomSheet: true)
        // Hidden Toolbars measured 465 pt stacked and 507 pt side by side, crossing the 470 pt breakpoint.
        for height: CGFloat in [465, 507] {
            XCTAssertEqual(tour.lessonAxis(in: CGSize(width: 560, height: height), window: window), .vertical,
                           "The sheet must stay stacked at a measured height of \(height)")
        }
    }

    func testSkySheetColorsThePresentationBelowItsContent() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        let appeared = expectation(description: "Sheet appeared")
        let host = UIHostingController(rootView: Color.black.sheet(isPresented: .constant(true)) {
            // Expose the presentation surface without trying to catch a frame of the opening spring.
            Color.clear.skySheet(nil, theme: .standard)
                .frame(height: 120).clipped()
                .onAppear { appeared.fulfill() }
        })
        window.rootViewController = host
        window.isHidden = false
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        await fulfillment(of: [appeared], timeout: 15)
        let sheet = try XCTUnwrap(host.presentedViewController)
        if let transition = sheet.transitionCoordinator {
            let finished = expectation(description: "Presentation finished")
            if transition.animate(alongsideTransition: nil, completion: { _ in finished.fulfill() }) {
                await fulfillment(of: [finished], timeout: 15)
            }
        }
        let container = try XCTUnwrap(sheet.presentationController?.containerView)
        let frame = sheet.view.convert(sheet.view.bounds, to: container)
        let sample = CGPoint(x: frame.midX, y: frame.maxY - 12)
        let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        UIGraphicsPushContext(pixel)
        defer { UIGraphicsPopContext() }
        pixel.translateBy(x: -sample.x, y: -sample.y)
        XCTAssertTrue(container.drawHierarchy(in: container.bounds, afterScreenUpdates: true))
        let rgba = try XCTUnwrap(pixel.data).assumingMemoryBound(to: UInt8.self)
        // Default's dark canvas blends navy paper into mist. System gray has nearly equal channels.
        XCTAssertGreaterThan(Int(rgba[2]) - Int(rgba[0]), 25, "Expected navy below the sheet content, got RGB \(rgba[0]), \(rgba[1]), \(rgba[2])")
    }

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

    func testMutingBookmarkSavesStillSavesAndOffersRemovalUndo() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        fixture.defaults.set(false, forKey: "xenon.notifications.bookmarkSaved")
        let browser = await fixture.browser()
        let page = try XCTUnwrap(URL(string: "https://journal.test/entry"))
        browser.toggleBookmark("Entry", page)
        XCTAssertEqual(browser.bookmarks.map(\.url), [page])
        XCTAssertNil(browser.notice, "A muted bookmark save must not publish a banner")
        browser.toggleBookmark("Entry", page)
        let removal = try XCTUnwrap(browser.notice)
        XCTAssertTrue(browser.bookmarks.isEmpty)
        removal.perform(browser)
        XCTAssertEqual(browser.bookmarks.map(\.url), [page])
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
        let window = try showing(tab.displayWebView())
        let host = try XCTUnwrap(window.rootViewController)
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        let store = XenonFeedbackStore(endpoint: nil, defaults: fixture.defaults, directory: fixture.directory,
                                       diagnosticStore: FeedbackDiagnosticStore(directory: fixture.directory))
        let report = FeedbackModalView(store: store, tab: tab, initialMode: .pageProblem) { _ in
            XenonDiagnosticsSnapshot(appVersion: "1", buildNumber: "1", osVersion: "iOS", deviceModel: "Fixture",
                                     viewportSummary: "wide", searchEngineName: "Kagi", privacy: PrivacySettings(),
                                     layoutSummary: "Top")
        }
        let controller = UIHostingController(rootView: report.environmentObject(second))
        let presented = expectation(description: "Private report visible in the second window")
        host.present(controller, animated: false) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 5)
        XCTAssertTrue(host.presentedViewController === controller)
        var invalidated = false
        let changes = second.objectWillChange.sink { invalidated = true }
        defer { changes.cancel() }
        await first.setPrivateLock(true)
        XCTAssertTrue(invalidated, "The visible private page must redraw when another window enables the lock")
        XCTAssertTrue(second.isLocked(tab))
        XCTAssertFalse(first.privateIsLocked)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { host.presentedViewController == nil }
        }, object: nil)
        await fulfillment(of: [dismissed], timeout: 5)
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
}
#endif
