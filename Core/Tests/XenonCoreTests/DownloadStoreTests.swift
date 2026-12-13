#if !SWIFT_PACKAGE && os(iOS)
import Foundation
import WebKit
import XCTest
@testable import Xenon

@MainActor
final class DownloadStoreTests: XCTestCase {
    func testAnonymousDownloadPublishesOnceWithoutForwardingTheReferringPage() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let bytes = Data("complete file".utf8)
        let local = try LocalPageFixture { path in
            if path == "/notes.txt" { return ("application/octet-stream", bytes) }
            return ("text/html", Data("<a download href='/notes.txt'>Download</a>".utf8))
        }
        let downloads = DownloadStore(directory: fixture.directory.appending(path: "Downloads"))
        let browser = await fixture.browser()
        await browser.prepareContentRules()
        let tab = try XCTUnwrap(browser.selectedTab)
        tab.downloads = downloads
        let view = tab.displayWebView()
        let page = try local.url("/article")
        await completedNavigation(of: tab) { tab.load(page) }
        let saved = expectation(description: "The full file is in Downloads and the article is still open")
        let observer = observeDownload(downloads, in: view, returningTo: page, fulfilling: saved)
        defer { observer.cancel() }
        _ = try await view.evaluateJavaScript("document.querySelector('a').click()")
        await fulfillment(of: [saved], timeout: 15)
        let file = try XCTUnwrap(downloads.completed)
        XCTAssertEqual(file.lastPathComponent, "notes.txt")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(local.count("/notes.txt"), 1)
        XCTAssertFalse(local.sentCookieOrReferrer("/notes.txt"), "An anonymous background request must omit page identity")
    }

    func testFormsAndAuthenticatedDownloadsStayWithWebKit() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let downloads = DownloadStore(directory: fixture.directory.appending(path: "Downloads"))
        let view = WKWebView()
        var request = URLRequest(url: URL(string: "https://files.example/receipt.pdf")!)
        request.httpMethod = "POST"
        let form = await downloads.begin(request, in: view)
        XCTAssertFalse(form)
        request.httpMethod = "GET"
        request.setValue("session=fixture", forHTTPHeaderField: "Cookie")
        let session = await downloads.begin(request, in: view)
        XCTAssertFalse(session)
        XCTAssertTrue(downloads.transfers.isEmpty)
    }

    func testDownloadInventoryWaitsForTheLibraryAndDeletionKeepsTheSibling() async throws {
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let directory = fixture.directory.appending(path: "Downloads")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let older = directory.appending(path: "old.txt")
        let newer = directory.appending(path: "new.txt")
        for (file, instant) in [(older, 1_700_000_000.0), (newer, 1_700_000_001.0)] {
            try Data("download".utf8).write(to: file)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: instant)], ofItemAtPath: file.path)
        }

        let downloads = DownloadStore(directory: directory)
        XCTAssertTrue(downloads.files.isEmpty)

        await downloads.refresh()
        XCTAssertEqual(downloads.files, [newer, older])
        await downloads.delete(newer)
        XCTAssertEqual(downloads.files, [older])
        XCTAssertFalse(FileManager.default.fileExists(atPath: newer.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: older.path))
    }

}
#endif
