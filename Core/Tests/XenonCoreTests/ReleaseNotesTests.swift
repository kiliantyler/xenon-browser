import Foundation
import Testing
@testable import XenonCore

@Suite("Release notes")
struct ReleaseNotesTests {
    @Test func theNotesOfAVersionAreOwedAfterAnUpdateAndNotOnAFirstLaunch() {
        #expect(ReleaseNotes.owed(running: "0.3.0", last: "0.2.0", usedBefore: true))
        #expect(!ReleaseNotes.owed(running: "0.3.0", last: "0.3.0", usedBefore: true))
        // A Xenon that never wrote its version down was either updated from one that could not, or is new.
        #expect(ReleaseNotes.owed(running: "0.3.0", last: nil, usedBefore: true))
        #expect(!ReleaseNotes.owed(running: "0.3.0", last: nil, usedBefore: false))
    }

    @Test func aVersionsNotesAreAtItsOwnPageOfTheSite() {
        #expect(ReleaseNotes.page("0.3.0").absoluteString == "https://xenonbrowser.com/changelog/0.3.0")
    }
}
