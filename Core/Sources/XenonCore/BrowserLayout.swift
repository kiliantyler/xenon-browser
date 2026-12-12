import CoreGraphics
import Foundation

/// Rectangles are in the browser window's safe content coordinates.
public struct BrowserLayout {
    /// Classify the whole window, before bars, split panes or the keyboard reduce its usable space.
    public static func usesCompactToolbar(in window: CGSize) -> Bool {
        min(window.width, window.height) < 550
    }

    /// A tall top safe area holds only a corner status cluster. Return the widest free run of that
    /// band between `span`'s edges, in window coordinates. The status row sits low in the band.
    public static func topToolbarLane(span: ClosedRange<CGFloat>, width: CGFloat, safeTop: CGFloat,
                                      exclusions: [CGRect]) -> CGRect? {
        guard safeTop >= 44 else { return nil }
        let band = CGRect(x: 0, y: -safeTop, width: width, height: safeTop)
        var runs = [(span.lowerBound, span.upperBound)]
        var obstructed = false
        for exclusion in exclusions {
            let overlap = band.intersection(exclusion)
            guard !overlap.isEmpty else { continue }
            obstructed = true
            runs = runs.flatMap { [($0.0, min($0.1, overlap.minX)), (max($0.0, overlap.maxX), $0.1)] }
                .filter { $0.1 > $0.0 }
        }
        guard obstructed, let lane = runs.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }), lane.1 - lane.0 >= 200 else {
            return nil
        }
        return CGRect(x: lane.0, y: 14 - safeTop, width: lane.1 - lane.0, height: safeTop - 14)
    }

    public static let addressHeight: CGFloat = 46
    /// The button pill holds `buttons` buttons, and a grab handle while it has one, one 44pt slot each.
    public static func pillSize(buttons: Int = 3, handle: Bool = true) -> CGSize {
        CGSize(width: 46, height: CGFloat(buttons + (handle ? 1 : 0)) * 44 + 2)
    }

    /// The address pill in a pane's safe content coordinates. `lane` is the pane's free status band.
    /// While its text is edited, a pill inside the pane takes the pane's width. At rest at the bottom
    /// it dips into a home-indicator safe area (`safeBottom`), stopping clear of the indicator.
    public static func addressFrame(pane: CGSize, lane: CGRect?, atTop: Bool, editing: Bool = false,
                                    safeBottom: CGFloat = 0) -> CGRect {
        if atTop, let lane {
            let width = min(360, lane.width - 32)
            let x = min(max((pane.width - width) / 2, lane.minX + 16), lane.maxX - 16 - width)
            return CGRect(x: x, y: lane.midY - addressHeight / 2, width: width, height: addressHeight)
        }
        let width = editing ? pane.width - 32 : min(360, pane.width * 0.72)
        // A larger bottom inset is the keyboard, which the pill stays above.
        let dip = editing || !(24...40).contains(safeBottom) ? 0 : min(10, safeBottom - 24)
        return CGRect(x: (pane.width - width) / 2, y: atTop ? 8 : pane.height - addressHeight - 2 + dip,
                      width: width, height: addressHeight)
    }

    /// The run of a side edge the button pill may stand in: the pane less its margins, and less the row of
    /// an address pill inside the pane.
    private static func pillRun(pane: CGSize, address: CGRect) -> (top: CGFloat, bottom: CGFloat) {
        guard address.minY >= 0 else { return (8, pane.height - 8) }
        return address.midY > pane.height / 2 ? (8, address.minY - 10) : (address.maxY + 10, pane.height - 8)
    }

    /// How many button slots a pill on a side edge has room for, beside its handle while it has one.
    public static func pillRoom(pane: CGSize, address: CGRect, handle: Bool = true) -> Int {
        let run = pillRun(pane: pane, address: address)
        return max(0, Int((run.bottom - run.top - 2) / 44) - (handle ? 1 : 0))
    }

    /// How many button slots a bar along the bottom edge has room for.
    public static func barRoom(pane: CGSize) -> Int { max(0, Int((pane.width - 34) / 44)) }

    /// The button pill against a side edge. `fraction` runs from the top of its free travel to the
    /// bottom, and an address pill inside the pane keeps its own row.
    public static func pillFrame(onRight: Bool, fraction: CGFloat, pane: CGSize, address: CGRect,
                                 buttons: Int = 3, handle: Bool = true) -> CGRect {
        let pillSize = pillSize(buttons: buttons, handle: handle)
        let run = pillRun(pane: pane, address: address)
        let top = run.top, bottom = run.bottom - pillSize.height
        let y = top + min(max(fraction, 0), 1) * max(0, bottom - top)
        return CGRect(origin: CGPoint(x: onRight ? pane.width - pillSize.width - 21 : 21, y: y), size: pillSize)
    }

    /// Where a pill dropped with its centre at `point` comes to rest: the nearer side, at that height.
    public static func pillRest(droppedAt point: CGPoint, pane: CGSize, address: CGRect,
                                buttons: Int = 3, handle: Bool = true) -> (onRight: Bool, fraction: CGFloat) {
        let onRight = point.x > pane.width / 2
        let frame = { pillFrame(onRight: onRight, fraction: $0, pane: pane, address: address, buttons: buttons,
                                handle: handle) }
        let top = frame(0).midY, bottom = frame(1).midY
        return (onRight, bottom > top ? min(max((point.y - top) / (bottom - top), 0), 1) : 1)
    }

    /// The button bar along the bottom edge, with the address pill it shares that edge with. An address at
    /// the bottom sits beside the bar where `beside` is set and both fit in one row, and above it otherwise.
    public static func bottomBar(pane: CGSize, slots: Int, address: CGRect, beside: Bool,
                                 safeBottom: CGFloat = 0) -> (bar: CGRect, address: CGRect) {
        let size = CGSize(width: CGFloat(slots) * 44 + 2, height: addressHeight)
        let atBottom = address.minY >= 0 && address.midY > pane.height / 2
        guard atBottom else {
            let dip = (24...40).contains(safeBottom) ? min(10, safeBottom - 24) : 0
            return (CGRect(x: (pane.width - size.width) / 2, y: pane.height - size.height - 2 + dip,
                           width: size.width, height: size.height), address)
        }
        let row = address.width + 10 + size.width
        if beside, row <= pane.width - 32 {
            let x = (pane.width - row) / 2
            return (CGRect(x: x + address.width + 10, y: address.minY, width: size.width, height: size.height),
                    CGRect(x: x, y: address.minY, width: address.width, height: address.height))
        }
        return (CGRect(x: (pane.width - size.width) / 2, y: address.minY, width: size.width, height: size.height),
                address.offsetBy(dx: 0, dy: -size.height - 8))
    }

    /// How a page sits under the top status band and where its scroll lands after a change.
    ///
    /// Only a page with a fixed or sticky bar of its own (`pinsItsTop`) is held below the band when
    /// `keepsBarsBelowTop` is on. Every other page fills the window and starts inset by `shownTop`, so
    /// `100vh`/`100svh` keeps the full height and scrolls cleanly into the band without jumping when
    /// the toolbars hide or return.
    public struct PageTop: Equatable, Sendable {
        public let band: CGFloat
        public let inset: CGFloat
        public let shownTop: CGFloat
        public let clipsToBounds: Bool
        public let offset: CGFloat

        public init(band: CGFloat, inset: CGFloat, shownTop: CGFloat, clipsToBounds: Bool, offset: CGFloat) {
            self.band = band
            self.inset = inset
            self.shownTop = shownTop
            self.clipsToBounds = clipsToBounds
            self.offset = offset
        }
    }

    public static func pageTop(
        top: CGFloat,
        atWindowTop: Bool = true,
        previousShownTop: CGFloat,
        controls: ControlsVisibility,
        dragging: Bool = false,
        keepsBarsBelowTop: Bool,
        pinsItsTop: Bool,
        previousBand: CGFloat,
        previousInset: CGFloat,
        offset: CGFloat,
        mounted: Bool
    ) -> PageTop {
        let controlsShown = controls == .shown
        // When the controls return after hiding the status bar, UIKit can report `top == 0` for a frame
        // before the status bar's safe area comes back. Keep the last non-zero top band while the pane
        // still touches the top edge so `contentInset.top` never dips to 0 and jumps the scroll.
        let shownTop = !atWindowTop ? 0 : (controlsShown && top > 0 ? top : previousShownTop)
        let clearsTop = keepsBarsBelowTop && pinsItsTop
        let band = clearsTop && controlsShown ? shownTop : 0
        // Hiding the controls explicitly (`.away`, when not mid-drag) drops the top inset so the page
        // glides up to fill the freed status band, and restores it smoothly when controls return.
        let inset = clearsTop ? 0 : (controls == .away && !dragging ? 0 : shownTop)
        let atTop = offset <= -previousInset
        let nextOffset: CGFloat
        if !mounted {
            // A tab joining a fresh host keeps its scroll; a brand-new tab at its top seats at `-inset`.
            nextOffset = previousInset != inset && atTop ? -inset : offset
        } else if atTop {
            nextOffset = -inset
        } else {
            // Keep the visible document fixed on screen when the web view's own frame moves.
            nextOffset = max(-inset, offset + band - previousBand)
        }
        return PageTop(band: band, inset: inset, shownTop: shownTop, clipsToBounds: clearsTop, offset: nextOffset)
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

/// Whether a pane's floating controls are on screen. Hidden, the address is a small domain pill.
public enum ControlsVisibility: Equatable, Sendable {
    case shown
    /// Hidden until the page scrolls back up.
    case tucked
    /// Hidden until the domain pill is tapped.
    case away

    public var scrolledUp: ControlsVisibility { self == .tucked ? .shown : self }
}

/// The Hide Toolbars setting. Raw values are both the stored and the displayed choice.
public enum ToolbarHiding: String, CaseIterable, Sendable {
    case never = "Never"
    case onScroll = "When scrolling down"
    case untilTapped = "Until tapped"

    /// The folded display's choice, and the open display's.
    public static let key = "xenon.toolbars.hide"
    public static let openKey = "xenon.toolbars.hide.open"

    public static func current(folded: Bool) -> ToolbarHiding {
        UserDefaults.standard.string(forKey: folded ? key : openKey).flatMap(ToolbarHiding.init) ?? .onScroll
    }

    public func scrolledDown(from visibility: ControlsVisibility) -> ControlsVisibility {
        guard visibility == .shown else { return visibility }
        switch self {
        case .never: return .shown
        case .onScroll: return .tucked
        case .untilTapped: return .away
        }
    }

    /// Where a drag that took the page from `anchor` to `offset` leaves the controls, or nil while it has
    /// not gone far enough to say. Hiding takes travel inside `range`, the offsets the page rests at:
    /// pulling a page past its end is not scrolling it.
    public func dragged(_ visibility: ControlsVisibility, from anchor: CGFloat, to offset: CGFloat,
                        within range: ClosedRange<CGFloat>) -> ControlsVisibility? {
        let travel = min(max(offset, range.lowerBound), range.upperBound)
            - min(max(anchor, range.lowerBound), range.upperBound)
        if travel > 30 { return scrolledDown(from: visibility) }
        if offset - anchor < -16 { return visibility.scrolledUp }
        return nil
    }
}

/// A setting that is a choice of items in an order, stored as their names with commas between.
public protocol StoredOrder: RawRepresentable, CaseIterable, Equatable where RawValue == String {}

extension StoredOrder {
    /// The stored items in their order: each once, unknown names dropped.
    public static func named(_ raw: String) -> [Self] {
        raw.split(separator: ",").reduce(into: []) { shown, name in
            if let item = Self(rawValue: String(name)), !shown.contains(item) { shown.append(item) }
        }
    }

    public static func store(_ shown: [Self]) -> String {
        shown.map(\.rawValue).joined(separator: ",")
    }
}

/// What the movable button pill can hold. The stored setting is the shown buttons, top to bottom.
public enum ToolbarButton: String, StoredOrder, Identifiable, Sendable {
    case backForward, handle, share, tabs, search, bookmarks, newTab, reload, history, reader, find,
         addBookmark, addReadingList, newPrivateTab, closeTab, copyLink, translate, darkPage, desktopSite,
         contentBlockers, hideToolbars, settings, pageMenu, favorites, downloads, siteSettings

    public static let key = "xenon.pill.buttons"
    public static let standard = "backForward,handle,share,tabs"
    /// The most buttons the pill holds, Back and Forward counting as two.
    public static let limit = 8

    public var id: Self { self }

    /// The room a button takes against `limit`. The handle is no button and takes none.
    public var weight: Int { self == .backForward ? 2 : self == .handle ? 0 : 1 }

    /// The shown buttons in their stored order: each once, unknown names dropped, and nothing past the limit
    /// or past the `room` a short or narrow pane has. The handle is shown where it was put, or not at all: any
    /// button moves the pill.
    public static func stored(_ raw: String, room: Int = limit) -> [ToolbarButton] {
        var shown: [ToolbarButton] = []
        for button in named(raw) where shown.reduce(0, { $0 + $1.weight }) + button.weight <= min(room, limit) {
            shown.append(button)
        }
        return shown
    }
}

/// A section of the start page. The stored setting is the shown sections, top to bottom.
public enum StartSection: String, StoredOrder, Identifiable, Sendable {
    case favorites, recent, recentlyClosed, readingList, bookmarks

    public static let key = "xenon.start.sections"
    public static let standard = "favorites,recent,recentlyClosed"
    /// Whether the start page's ground carries its glow.
    public static let glowKey = "xenon.start.glow"

    public var id: Self { self }
}
