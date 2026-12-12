/// A colour a page shows or names, as red, green and blue from 0 to 1.
public struct PageColour: Equatable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    var isLight: Bool { 0.299 * red + 0.587 * green + 0.114 * blue >= 0.5 }

    /// Dark Reader already supplies the rendered background. A site's unmodified theme colour
    /// is useful only when it agrees with the appearance of an unthemed page.
    public static func band(named: PageColour?, own: PageColour, dark: Bool) -> PageColour {
        guard !dark, let named, named.isLight == own.isLight else { return own }
        return named
    }
}
