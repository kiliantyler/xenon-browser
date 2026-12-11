#if !SWIFT_PACKAGE && os(iOS)
import Foundation
import XCTest
@testable import Xenon

@MainActor
final class DownloadStoreTests: XCTestCase {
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
