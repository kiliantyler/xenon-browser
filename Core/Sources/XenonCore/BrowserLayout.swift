import CoreGraphics
import Foundation

/// Rectangles are in the browser window's safe content coordinates.
public struct BrowserLayout {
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
