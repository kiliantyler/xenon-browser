import CoreGraphics
import Foundation

/// Rectangles are in the browser window's safe content coordinates.
public struct BrowserLayout {
    /// Classify the whole window, before bars, split panes or the keyboard reduce its usable space.
    public static func usesCompactToolbar(in window: CGSize) -> Bool {
        min(window.width, window.height) < 550
    }

    /// A tall top safe area can contain only a corner status cluster. Put
    /// the toolbar in the free part of that band while the tab strip stays below.
    public static func topToolbarLane(width: CGFloat, safeTop: CGFloat, exclusions: [CGRect]) -> CGRect? {
        guard safeTop >= 44 else { return nil }
        let band = CGRect(x: 0, y: -safeTop, width: width, height: safeTop)
        var leading = band.minX
        var trailing = band.maxX
        for exclusion in exclusions {
            let overlap = band.intersection(exclusion)
            guard !overlap.isEmpty else { continue }
            if overlap.minX <= band.minX {
                leading = max(leading, overlap.maxX)
            } else if overlap.maxX >= band.maxX {
                trailing = min(trailing, overlap.minX)
            } else {
                return nil
            }
        }
        guard trailing - leading >= 460, leading > 0 || trailing < width else { return nil }
        return CGRect(x: leading, y: -safeTop, width: trailing - leading, height: safeTop)
    }

    public let primary: CGRect
    public let companion: CGRect?
    public let supportsSplit: Bool

    public init(size: CGSize, division: CGRect?, split: Bool) {
        let bounds = CGRect(origin: .zero, size: size)
        let gap = division.map { bounds.intersection($0) }
        if let gap, !gap.isEmpty {
            let vertical = gap.height > gap.width
            let first = vertical
                ? CGRect(x: 0, y: 0, width: gap.minX, height: bounds.height)
                : CGRect(x: 0, y: 0, width: bounds.width, height: gap.minY)
            let second = vertical
                ? CGRect(x: gap.maxX, y: 0, width: bounds.maxX - gap.maxX, height: bounds.height)
                : CGRect(x: 0, y: gap.maxY, width: bounds.width, height: bounds.maxY - gap.maxY)
            if !first.isEmpty && !second.isEmpty {
                primary = first
                companion = second
                supportsSplit = true
                return
            }
        }
        supportsSplit = size.width >= 640
        if split && supportsSplit {
            let width = floor(size.width / 2)
            primary = CGRect(x: 0, y: 0, width: width, height: size.height)
            companion = CGRect(x: width, y: 0, width: size.width - width, height: size.height)
        } else {
            primary = bounds
            companion = nil
        }
    }
}
