import CoreGraphics
import Testing
import XenonCore

@Suite("Browser window layout")
struct BrowserLayoutTests {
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
