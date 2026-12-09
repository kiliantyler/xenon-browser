import CoreGraphics
import Testing
import XenonCore

@Suite("Browser window layout")
struct BrowserLayoutTests {
    @Test(arguments: [(CGSize(width: 466, height: 678), true), (CGSize(width: 669, height: 951), false),
                      (CGSize(width: 385, height: 640), true), (CGSize(width: 834, height: 1210), false)])
    func rotatingTheWindowPreservesItsToolbarMode(_ window: CGSize, compact: Bool) {
        #expect(BrowserLayout.usesCompactToolbar(in: window) == compact)
        #expect(BrowserLayout.usesCompactToolbar(in: CGSize(width: window.height, height: window.width)) == compact)
    }

    @Test func toolbarUsesOnlyTheUnobstructedTopBand() {
        let status = CGRect(x: 817, y: -82, width: 134, height: 82)
        let lane = BrowserLayout.topToolbarLane(width: 951, safeTop: 82, exclusions: [status])
        #expect(lane == CGRect(x: 0, y: -82, width: 817, height: 82))
        let camera = CGRect(x: 400, y: -50, width: 50, height: 30)
        #expect(BrowserLayout.topToolbarLane(width: 951, safeTop: 82, exclusions: [status, camera]) == nil)
    }

    @Test(arguments: [
        (CGSize(width: 382, height: 580), false), (CGSize(width: 594, height: 368), false),
        (CGSize(width: 385, height: 571), false), (CGSize(width: 669, height: 867), true),
        (CGSize(width: 951, height: 585), true), (CGSize(width: 951, height: 190), true),
    ])
    func splitFollowsWindowSize(_ size: CGSize, canSplit: Bool) {
        let single = BrowserLayout(size: size, division: nil, split: false)
        #expect(single.primary.size == size)
        #expect(single.companion == nil)
        let split = BrowserLayout(size: size, division: nil, split: true)
        if canSplit {
            #expect(split.companion?.maxX == size.width)
            #expect(split.primary.maxX == split.companion?.minX)
        } else {
            #expect(split.companion == nil)
            #expect(split.primary.size == size)
        }
    }

    @Test(arguments: [CGRect(x: 309, y: 0, width: 40, height: 860),
                      CGRect(x: 0, y: 376, width: 669, height: 40)])
    func eachPaneFitsBesideTheDivision(_ division: CGRect) throws {
        let layout = BrowserLayout(size: CGSize(width: 669, height: 860), division: division, split: true)
        let companion = try #require(layout.companion)
        #expect(layout.primary.intersection(division).isEmpty)
        #expect(companion.intersection(division).isEmpty)
        #expect(layout.primary.union(companion).size == CGSize(width: 669, height: 860))
    }
}
