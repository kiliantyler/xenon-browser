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
        // A page Xenon turned dark shows its white as black, and keeps a colour's hue.
        #expect(PageColour.band(named: white, own: white, dark: true) == black)
        let turned = PageColour.band(named: nil, own: PageColour(red: 1, green: 0.8, blue: 0.8), dark: true)
        #expect(turned.red > turned.green && abs(turned.green - turned.blue) < 0.001 && !turned.isLight)
    }
}
