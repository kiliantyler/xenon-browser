import Foundation
import XCTest
@testable import XenonCore

final class NavigationFailureTests: XCTestCase {
    func testClassifyDistinguishesAllErrorKindsAndActionEligibility() {
        let offline = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorNotConnectedToInternet,
            localizedDescription: "The Internet connection appears to be offline.",
            destination: URL(string: "https://news.ycombinator.com/")
        )
        XCTAssertEqual(offline.kind, .offline)
        XCTAssertEqual(offline.title, "You’re Offline")
        XCTAssertEqual(offline.badge, "Xe-54 · OFFLINE")
        XCTAssertEqual(offline.host, "news.ycombinator.com")
        XCTAssertTrue(offline.allowsRetry)
        XCTAssertTrue(offline.allowsMiniGame)
        XCTAssertNil(offline.searchQuery)
        XCTAssertEqual(offline.details.first?.value, "NSURLErrorNotConnectedToInternet")

        let dns = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorCannotFindHost,
            localizedDescription: "A server with the specified hostname could not be found.",
            destination: URL(string: "https://xenonbrowzer.com/"),
            addressInput: "xenonbrowzer.com"
        )
        XCTAssertEqual(dns.kind, .notFound)
        XCTAssertEqual(dns.title, "Server Not Found")
        XCTAssertEqual(dns.searchQuery, "xenonbrowzer.com")
        XCTAssertTrue(dns.allowsRetry)
        XCTAssertFalse(dns.allowsMiniGame)

        let badURL = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorUnsupportedURL,
            localizedDescription: "unsupported URL",
            destination: URL(string: "ftp://files.example/pub"),
            addressInput: "ftp://files.example/pub"
        )
        XCTAssertEqual(badURL.kind, .notFound)
        XCTAssertFalse(badURL.allowsRetry)
        XCTAssertEqual(badURL.searchQuery, "files.example")

        let cert = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorServerCertificateHasBadDate,
            localizedDescription: "The certificate for this server has expired.",
            destination: URL(string: "https://expired.badssl.com/")
        )
        XCTAssertEqual(cert.kind, .certificate)
        XCTAssertEqual(cert.title, "Connection Not Private")
        XCTAssertEqual(cert.reason, "This site’s certificate has expired")
        XCTAssertTrue(cert.allowsRetry)
        XCTAssertFalse(cert.allowsMiniGame)

        let timeout = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            localizedDescription: "The request timed out.",
            destination: URL(string: "https://slow.example/")
        )
        XCTAssertEqual(timeout.kind, .timedOut)
        XCTAssertEqual(timeout.title, "Connection Timed Out")
        XCTAssertTrue(timeout.allowsRetry)
        XCTAssertTrue(timeout.allowsMiniGame)

        let crashed = PageError.classify(
            domain: "WKErrorDomain",
            code: 2,
            localizedDescription: "Web content process terminated.",
            destination: URL(string: "https://heavy.example/")
        )
        XCTAssertEqual(crashed.kind, .crashed)
        XCTAssertEqual(crashed.title, "Page Stopped Responding")
        XCTAssertTrue(crashed.allowsRetry)
        XCTAssertFalse(crashed.allowsMiniGame)

        let blocked = PageError.classify(
            domain: "WebKitErrorDomain",
            code: 103,
            localizedDescription: "Restricted port",
            destination: URL(string: "http://example.com:25/")
        )
        XCTAssertEqual(blocked.kind, .general)
        XCTAssertFalse(blocked.allowsRetry)
        XCTAssertFalse(blocked.allowsMiniGame)
        XCTAssertEqual(blocked.details.first?.value, "WebKitErrorCannotUseRestrictedPort")
    }

    func testClassifyRedactsCredentialsAndKagiTokensFromDisplayAndDetails() {
        let secret = "kagi-secret-token-999"
        let destination = URL(string: "https://alice:hunter2@kagi.com/search?q=test&token=\(secret)")!
        let error = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorCannotFindHost,
            localizedDescription: "Could not load https://alice:hunter2@kagi.com/search?token=\(secret)",
            destination: destination,
            addressInput: "https://alice:hunter2@kagi.com/search?token=\(secret)"
        )
        XCTAssertFalse(error.destination?.absoluteString.contains(secret) == true)
        XCTAssertFalse(error.destination?.absoluteString.contains("hunter2") == true)
        XCTAssertFalse(error.rawMessage.contains(secret))
        XCTAssertFalse(error.rawMessage.contains("hunter2"))
        XCTAssertEqual(error.searchQuery, "kagi.com")
        XCTAssertFalse(error.details.contains { $0.value.contains(secret) || $0.value.contains("hunter2") })

        // Host:port and schemeless path/query inputs stay searchable via the sanitized host without leaking paths.
        let hostPort = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorCannotFindHost,
            localizedDescription: "Host not found",
            destination: URL(string: "https://example.test:8080/private?secret=1"),
            addressInput: "example.test:8080/private?secret=1"
        )
        XCTAssertEqual(hostPort.searchQuery, "example.test")

        // Failed search-provider lookups preserve the resolved search query (including punctuation like emails).
        let failedSearch = PageError.classify(
            domain: NSURLErrorDomain,
            code: NSURLErrorCannotFindHost,
            localizedDescription: "Host not found",
            destination: URL(string: "https://duckduckgo.com/?q=user%40example.com"),
            addressInput: "user@example.com",
            explicitSearchQuery: "user@example.com"
        )
        XCTAssertEqual(failedSearch.searchQuery, "user@example.com")
    }

    func testIonDriftGameStartsScoresCollidesAndResetsDeterministically() {
        var game = IonDriftGame(bestScore: 3, seed: 42)
        XCTAssertEqual(game.phase, .idle)

        game.tap(width: 320, height: 232)
        XCTAssertEqual(game.phase, .playing)
        XCTAssertFalse(game.gates.isEmpty)

        // Position a gate and photon directly ahead of the player to verify deterministic scoring.
        game.gates = [IonDriftGame.Gate(x: IonDriftGame.playerX - 18, top: 20, gap: 190, width: 16, passed: false)]
        game.photons = [IonDriftGame.Photon(x: IonDriftGame.playerX + 4, y: game.playerY, collected: false)]
        game.velocityY = 0
        let before = game.score
        let hitBestMidRun = game.step(dt: 1.0 / 60.0, width: 320, height: 232)
        XCTAssertFalse(hitBestMidRun)
        XCTAssertEqual(game.phase, .playing)
        XCTAssertGreaterThanOrEqual(game.score, before + 15)

        // Force a boundary crash and confirm bestScore updates.
        game.playerY = 5
        let recordedNewBest = game.step(dt: 1.0 / 60.0, width: 320, height: 232)
        XCTAssertEqual(game.phase, .gameOver)
        XCTAssertTrue(recordedNewBest)
        XCTAssertEqual(game.bestScore, game.displayScore)
        XCTAssertGreaterThan(game.bestScore, 3)

        // Resetting clears active gameplay while preserving the recorded best score.
        game.resetToIdle(height: 232)
        XCTAssertEqual(game.phase, .idle)
        XCTAssertTrue(game.gates.isEmpty)
        XCTAssertEqual(game.displayScore, 0)
        XCTAssertGreaterThan(game.bestScore, 3)
    }
}
