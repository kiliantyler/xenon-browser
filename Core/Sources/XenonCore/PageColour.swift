/// A colour a page shows or names, as red, green and blue from 0 to 1.
public struct PageColour: Equatable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    var isLight: Bool { 0.299 * red + 0.587 * green + 0.114 * blue >= 0.5 }

    /// The colour as a page Xenon turned dark shows it: inverted, with its hue turned back.
    var turnedDark: PageColour {
        let (r, g, b) = (1 - red, 1 - green, 1 - blue)
        func kept(_ part: Double) -> Double { min(max(part, 0), 1) }
        // CSS `hue-rotate(180deg)`.
        return PageColour(red: kept(-0.574 * r + 1.43 * g + 0.144 * b), green: kept(0.426 * r + 0.43 * g + 0.144 * b),
                          blue: kept(0.426 * r + 1.43 * g - 0.856 * b))
    }

    /// The status band above a page: the colour the page names for browser chrome, or the page's `own`
    /// background where it names none, or names a light one over a dark page or the reverse. `dark` is a
    /// page Xenon turned dark, which shows every colour turned with it.
    public static func band(named: PageColour?, own: PageColour, dark: Bool) -> PageColour {
        let colour = named.flatMap { $0.isLight == own.isLight ? $0 : nil } ?? own
        return dark ? colour.turnedDark : colour
    }
}
