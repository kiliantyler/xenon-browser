import Foundation
import Testing
@testable import XenonCore

@Suite("Site icons")
struct SiteIconsTests {
    @Test func anIconIsKeptForItsSiteAloneUntilTheIconsAreCleared() {
        let store = SiteIconStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let icon = Data([1, 2, 3])
        store.keep(icon, for: "example.com:8080")
        #expect(store.data(for: "example.com:8080") == icon)
        #expect(store.data(for: "example.com") == nil)
        // A name with a path in it stays a file in the store's own directory.
        store.keep(icon, for: "../outside")
        #expect(store.data(for: "../outside") == icon)
        #expect(!FileManager.default.fileExists(atPath: store.directory.deletingLastPathComponent().appending(path: "outside").path))
        store.clear()
        #expect(store.data(for: "example.com:8080") == nil)
    }
}
