import Testing
@testable import XenonCore

@Suite("Page colours")
struct PageColourTests {
    @Test func theStatusBandTakesTheNamedColourUnlessThePageShowsItsOpposite() {
        let white = PageColour(red: 1, green: 1, blue: 1), black = PageColour(red: 0, green: 0, blue: 0)
        let brand = PageColour(red: 0.7, green: 0.1, blue: 0.1)
        // A dark brand colour over a dark page stays; white named over a dark page gives way to the page.
        #expect(PageColour.band(named: brand, own: black, dark: false) == brand)
        #expect(PageColour.band(named: white, own: black, dark: false) == black)
        #expect(PageColour.band(named: nil, own: white, dark: false) == white)
        let themed = PageColour(red: 0.09, green: 0.1, blue: 0.11)
        #expect(PageColour.band(named: brand, own: themed, dark: true) == themed)
    }
}
