import CoreGraphics
import FeedbackIntakeClient
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import XenonCore

private final class StubDeviceAttestation: DeviceAttestation, @unchecked Sendable {
    let isSupported = true
    func generateKey() async throws -> String { "stub-key" }
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data { Data("att".utf8) }
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data { Data("asr".utf8) }
}

private final class StubTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(Data, Int, [String: String])]
    var requests: [URLRequest] = []

    init(_ responses: [(Data, Int, [String: String])]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let next = lock.withLock { () -> (Data, Int, [String: String]) in
            requests.append(request)
            precondition(!responses.isEmpty, "Unexpected request: \(request.url?.path ?? "")")
            return responses.removeFirst()
        }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://intake.example.com")!,
            statusCode: next.1,
            httpVersion: "HTTP/1.1",
            headerFields: next.2
        )!
        return (next.0, response)
    }
}

final class FeedbackTests: XCTestCase {
    func testPageContextRespectsSiteSharingAndPrivateTabPrivacy() {
        let regularURL = URL(string: "https://example.com/article?token=secret#section")!
        let regular = XenonPageContext(url: regularURL, isPrivate: false)
        XCTAssertEqual(regular.defaultSharingMode, .domainOnly)
        XCTAssertEqual(regular.sharedSiteValue(for: .domainOnly), "example.com")
        XCTAssertEqual(regular.sharedSiteValue(for: .fullURL), regularURL.absoluteString)
        XCTAssertNil(regular.sharedSiteValue(for: .omit))

        let privateTab = XenonPageContext(url: regularURL, isPrivate: true)
        XCTAssertNil(privateTab.url)
        XCTAssertNil(privateTab.host)
        XCTAssertEqual(privateTab.defaultSharingMode, .omit)
        XCTAssertNil(privateTab.sharedSiteValue(for: .domainOnly))
        XCTAssertNil(privateTab.sharedSiteValue(for: .fullURL))
        XCTAssertNil(privateTab.sharedSiteValue(for: .omit))
    }

    func testPageProblemDraftValidationAndTitleGeneration() {
        let ctx = XenonPageContext(url: URL(string: "https://news.example.org/story/1")!, isPrivate: false)
        var draft = XenonFeedbackDraft()
        draft.open(mode: .pageProblem, pageContext: ctx)

        XCTAssertEqual(draft.siteSharing, .domainOnly)
        XCTAssertFalse(draft.isComplete)

        // Picking "Other" alone still requires notes.
        draft.toggle(.other)
        XCTAssertFalse(draft.isComplete)

        // Picking a concrete problem makes the report complete by itself.
        draft.toggle(.darkPageWrong)
        XCTAssertTrue(draft.isComplete)
        XCTAssertEqual(draft.reportKind, .bug)
        XCTAssertEqual(draft.reportTitle, "news.example.org: Dark Page")
        XCTAssertTrue(draft.reportBody.contains("Site: news.example.org"))
        XCTAssertTrue(draft.reportBody.contains("Problem: Dark Page, Other"))
        XCTAssertFalse(draft.reportBody.contains("/story/1"))

        // Switching to omit hides the site completely.
        draft.siteSharing = .omit
        XCTAssertEqual(draft.reportTitle, "Page problem: Dark Page")
        XCTAssertFalse(draft.reportBody.contains("news.example.org"))
    }

    func testDiagnosticsSnapshotContainsOnlyAllowlistedBrowserState() {
        let snapshot = XenonDiagnosticsSnapshot(
            appVersion: "1.2.0",
            buildNumber: "42",
            osVersion: "iOS 18.2",
            deviceModel: "iPhone18,1",
            viewportSummary: "390x844 (folded, single)",
            searchEngineName: "Kagi",
            privacy: PrivacySettings(shieldLevel: .aggressive, blockScripts: true),
            filterListVersions: ["easylist": "20261210", "easyprivacy": "20261211"],
            privacyError: nil,
            layoutSummary: "Toolbar: Right, Address: Bottom, Appearance: Dark",
            siteShieldsEnabled: true,
            siteOverridesSummary: "Dark Page=on, Zoom=125%",
            activePageModes: ["Dark Page", "Reader"],
            lastPageError: "The Internet connection appears to be offline.",
            metricKitReportCount: 2,
            devDiagnosticLogTail: nil
        )
        let text = snapshot.formattedText
        XCTAssertTrue(text.contains("Xenon Browser 1.2.0 (42)"))
        XCTAssertTrue(text.contains("Search: Kagi"))
        XCTAssertTrue(text.contains("Shields: aggressive"))
        XCTAssertTrue(text.contains("Filter lists: easylist=20261210, easyprivacy=20261211"))
        XCTAssertTrue(text.contains("Active page modes: Dark Page, Reader"))
        XCTAssertTrue(text.contains("MetricKit crash/hang reports attached: 2"))
        XCTAssertFalse(text.contains("Dev Diagnostic Log"))
    }

    @MainActor
    func testFeedbackStorePersistsDraftRetriesIdempotentlyAndConfirmsWithReference() async throws {
        let suiteName = "XenonFeedbackTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "XenonFeedbackTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let diagDir = FileManager.default.temporaryDirectory
            .appending(path: "XenonFeedbackDiag-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: diagDir)
        }

        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        let diagStore = FeedbackDiagnosticStore(directory: diagDir)
        diagStore.record([
            FeedbackDiagnosticReport(
                kind: .hang,
                start: fixedNow.addingTimeInterval(-30).ISO8601Format(),
                end: fixedNow.ISO8601Format(),
                build: "42",
                frames: ["11111111-1111-4111-8111-111111111111 + 64"]
            ),
        ], now: fixedNow)

        let endpoint = try XCTUnwrap(FeedbackEndpoint.parse(origin: "https://intake.example.com", appId: "xenon"))
        let transport = StubTransport([
            (Data(#"{"challenge":"chal-1"}"#.utf8), 200, [:]),
            (Data(#"{"status":"registered"}"#.utf8), 200, [:]),
            // First attempt + automatic retry both return 503-equivalent 500 -> locks draft as unconfirmed
            (Data(), 500, [:]),
            (Data(), 500, [:]),
            // Explicit user Retry succeeds with identical bytes
            (Data(#"{"reportId":"98765432abcdef00","attachments":[]}"#.utf8), 202, [:]),
        ])

        let store = XenonFeedbackStore(
            endpoint: endpoint,
            transport: transport.send,
            device: StubDeviceAttestation(),
            defaults: defaults,
            directory: tempDir,
            diagnosticStore: diagStore,
            nowProvider: { fixedNow }
        )

        store.open(mode: .general, pageContext: nil)
        store.edit {
            $0.kind = .feature
            $0.toggle(.controlsAndDuo)
            $0.notes = "Add keyboard shortcut for split view."
        }
        XCTAssertTrue(store.canSend)

        let snapshot = XenonDiagnosticsSnapshot(
            appVersion: "1.0.0",
            buildNumber: "1",
            osVersion: "iOS 18.2",
            deviceModel: "iPhone18,1",
            viewportSummary: "390x844",
            searchEngineName: "DuckDuckGo",
            privacy: PrivacySettings(),
            layoutSummary: "Toolbar: Right"
        )

        // First send fails with unknown outcome and locks draft for idempotent retry.
        await store.send(snapshot: snapshot)
        XCTAssertTrue(store.isLocked)
        XCTAssertNotNil(store.error)
        XCTAssertNil(store.confirmation)
        let lockedBody = try XCTUnwrap(store.pendingBody)

        // Reloading the store from UserDefaults restores the locked draft cleanly.
        let reloaded = XenonFeedbackStore(
            endpoint: endpoint,
            transport: transport.send,
            device: StubDeviceAttestation(),
            defaults: defaults,
            directory: tempDir,
            diagnosticStore: diagStore,
            nowProvider: { fixedNow }
        )
        XCTAssertTrue(reloaded.isLocked)
        XCTAssertEqual(reloaded.pendingBody, lockedBody)

        // Retrying sends the exact locked payload and confirms with the 8-char reference.
        await reloaded.send(snapshot: snapshot)
        XCTAssertFalse(reloaded.isLocked)
        XCTAssertEqual(reloaded.confirmation?.reference, "98765432")
        XCTAssertEqual(reloaded.draft.notes, "")
        XCTAssertEqual(transport.requests.last?.httpBody, lockedBody)
    }

    func testSanitizeDevLogRedactsURLsAndPreservesTimingEvents() {
        let raw = """
        [  0.102s] tab[abc] didStartProvisional url=https://secret.example.com/private/path?token=123
        [  0.450s] tab[abc] didFinish url=http://intranet.local/admin theme=rgba(0,0,0,1.00)
        """
        let sanitized = XenonDiagnosticsSnapshot.sanitizeDevLog(raw)
        XCTAssertFalse(sanitized.contains("secret.example.com"))
        XCTAssertFalse(sanitized.contains("token=123"))
        XCTAssertFalse(sanitized.contains("intranet.local"))
        XCTAssertTrue(sanitized.contains("url=<redacted-url>"))
        XCTAssertTrue(sanitized.contains("theme=rgba(0,0,0,1.00)"))

        let snapshot = XenonDiagnosticsSnapshot(
            appVersion: "1.0.0",
            buildNumber: "1",
            osVersion: "iOS 18.2",
            deviceModel: "iPhone18,1",
            viewportSummary: "390x844",
            searchEngineName: "DuckDuckGo",
            privacy: PrivacySettings(),
            layoutSummary: "Toolbar: Right",
            devDiagnosticLogTail: raw
        )
        XCTAssertFalse(snapshot.formattedText.contains("secret.example.com"))
        XCTAssertTrue(snapshot.formattedText.contains("<redacted-url>"))
    }

    @MainActor
    func testSwitchingContextClearsStagedImagesAndFilesAndBuildsPrivacySafeGitHubFallback() async throws {
        let suiteName = "XenonFeedbackContextTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "XenonFeedbackContext-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = XenonFeedbackStore(endpoint: nil, defaults: defaults, directory: tempDir)
        let siteA = XenonPageContext(url: URL(string: "https://site-a.example/page?secret=1")!, isPrivate: false)
        store.open(mode: .pageProblem, pageContext: siteA)

        // Attach a valid 1x1 PNG image to Site A.
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let imgData = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(imgData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        await store.addImage(imgData as Data, format: .jpeg)
        XCTAssertEqual(store.draft.images.count, 1)
        let stagedFile = store.imageURL(for: try XCTUnwrap(store.draft.images.first))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedFile.path))

        // Unconfigured fallback URL respects domain-only sharing (never leaks /page?secret=1).
        store.edit { $0.toggle(.darkPageWrong) }
        let fallback = try XCTUnwrap(store.githubFallbackURL())
        XCTAssertTrue(fallback.absoluteString.contains("site-a.example"))
        XCTAssertFalse(fallback.absoluteString.contains("secret=1"))

        // Switching to a Private tab clears images from both the draft and disk.
        let privateTab = XenonPageContext(url: URL(string: "https://private.example/secret")!, isPrivate: true)
        store.open(mode: .pageProblem, pageContext: privateTab)
        XCTAssertTrue(store.draft.images.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedFile.path))
    }
}
