import SwiftUI
import WebKit
import XenonCore

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    /// The status band above the page, which the page takes while the controls are hidden.
    let top: CGFloat
    /// Whether the page stays below that band, with its own fixed bars clear of the status icons, or fills
    /// the window and starts inset, so that it scrolls up under them.
    let keepsBarsBelowTop: Bool
    /// The Website Settings zoom for this display, which a tab follows until it is given its own.
    let defaultZoom: Double
    /// Which display's Hide Toolbars choice applies.
    let folded: Bool
    @AppStorage(BrowserWebView.bounceKey) private var bounces = true
    @AppStorage(BrowserWebView.linkPreviewsKey) private var linkPreviews = true

    static let bounceKey = "xenon.site.scrollBounce"
    static let linkPreviewsKey = "xenon.features.linkPreviews"
    /// Pinching a page smaller than it goes spreads the tabs out.
    let onPinchClosed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(tab: tab) }

    func makeUIView(context: Context) -> PageHost {
        let webView = tab.webView
        DiagnosticLog.record("tab[\(tab.shortID)] BrowserWebView.makeUIView webView.superview=\(webView.superview != nil) win=\(webView.window != nil)")
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator
        let host = PageHost()
        host.tabShortID = tab.shortID
        host.clipsToBounds = true
        host.addSubview(webView)
        return host
    }

    static func dismantleUIView(_ host: PageHost, coordinator: Coordinator) {
        DiagnosticLog.record("tab[\(coordinator.tab.shortID)] BrowserWebView.dismantleUIView")
        let webView = coordinator.tab.webView
        coordinator.tab.capturePagePreview()
        if webView.scrollView.delegate === coordinator { webView.scrollView.delegate = nil }
    }

    func updateUIView(_ host: PageHost, context: Context) {
        let webView = tab.webView
        context.coordinator.onPinchClosed = onPinchClosed
        context.coordinator.folded = folded
        let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if webView.overrideUserInterfaceStyle != style { webView.overrideUserInterfaceStyle = style }
        if tab.defaultZoom != defaultZoom { tab.defaultZoom = defaultZoom }
        if webView.allowsLinkPreview != linkPreviews { webView.allowsLinkPreview = linkPreviews }
        let scroll = webView.scrollView
        if scroll.bounces != bounces { scroll.bounces = bounces }
        // Hiding the controls hides the status bar. A page with a bar of its own then takes the band, so that
        // the bar slides to the top of the screen, and gives it back when the controls return. Any other page
        // shows through the band as it is, and is never moved.
        let band = tab.controls == .shown ? top : 0
        // The band's height as last shown: on a screen with no camera in it the window reports none once
        // the status bar hides, and a page that is not to move keeps the room it had.
        if tab.controls == .shown { context.coordinator.shownTop = top }
        // A page below the band is as tall as the room there, which is what `vh` measures. One that slides
        // its bars under the band fills the window and starts inset.
        let room = !keepsBarsBelowTop ? 0 : tab.pinsItsTop ? band : context.coordinator.shownTop
        if host.band != room {
            // What the page shows stays where it is on the screen: it scrolls by as much as its web view
            // moves. A page at its top stays at its top, and a tab coming back to the screen is where it was
            // left: its web view has not moved, only joined a new host.
            let from = scroll.contentOffset.y
            let offset = from <= 0 || host.window == nil ? from : max(0, from + room - host.band)
            host.band = room
            // That scroll is the web view's, not the finger's, and is not to hide or show the controls.
            context.coordinator.anchor += offset - from
            let settle = {
                host.layoutIfNeeded()
                if scroll.contentOffset.y != offset { scroll.contentOffset.y = offset }
            }
            if host.window != nil, context.environment.browserAnimation != nil {
                UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: settle)
            } else {
                settle()
            }
        }
        // A page is cut off at the band only below a bar of its own, which nothing is to show above. One
        // with no bar scrolls up through the band, behind the status icons.
        if scroll.clipsToBounds != tab.pinsItsTop { scroll.clipsToBounds = tab.pinsItsTop }
        let backdrop = tab.bandColour
        if host.backgroundColor != backdrop { host.backgroundColor = backdrop }
        let inset = keepsBarsBelowTop ? 0 : band
        guard scroll.contentInset.top != inset else { return }
        let atTop = scroll.contentOffset.y <= -scroll.contentInset.top
        scroll.contentInset.top = inset
        scroll.verticalScrollIndicatorInsets.top = inset
        if atTop { scroll.contentOffset.y = -inset }
    }

    /// The window a pane's page fills, with the web view held `band` below its top edge.
    final class PageHost: UIView {
        var tabShortID = ""
        var band: CGFloat = 0 { didSet { if band != oldValue { setNeedsLayout() } } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            DiagnosticLog.record("tab[\(tabShortID)] PageHost.didMoveToWindow win=\(window != nil) bounds=\(NSCoder.string(for: bounds))")
            if window != nil { layoutPageIfReady() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layoutPageIfReady()
        }

        private func layoutPageIfReady() {
            guard bounds.width > 0, bounds.height > band else { return }
            let frame = CGRect(x: bounds.minX, y: bounds.minY + band,
                               width: bounds.width, height: bounds.height - band)
            for page in subviews where page.frame != frame {
                DiagnosticLog.record("tab[\(tabShortID)] PageHost.layoutSubviews frame=\(NSCoder.string(for: frame)) win=\(window != nil)")
                page.frame = frame
            }
        }

        /// A page that shows through the band takes the touches that land on it there.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let hit = super.hitTest(point, with: event)
            guard hit === self, let scroll = (subviews.first as? WKWebView)?.scrollView, !scroll.clipsToBounds else {
                return hit
            }
            return scroll.subviews.lazy.compactMap { $0.hitTest(self.convert(point, to: $0), with: event) }.first ?? hit
        }
    }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        let tab: BrowserTab
        var onPinchClosed: () -> Void = {}
        var folded = true
        var shownTop: CGFloat = 0
        /// Where the scroll that hides and shows the controls is measured from.
        var anchor: CGFloat = 0
        private var pinchedClosed = false

        init(tab: BrowserTab) { self.tab = tab }

        func scrollViewWillBeginDragging(_ scroll: UIScrollView) { anchor = scroll.contentOffset.y }

        func scrollViewDidZoom(_ scroll: UIScrollView) {
            guard scroll.isZooming, !pinchedClosed, scroll.zoomScale < scroll.minimumZoomScale * 0.8 else { return }
            pinchedClosed = true
            onPinchClosed()
        }

        func scrollViewDidEndZooming(_ scroll: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            pinchedClosed = false
        }

        func scrollViewDidScroll(_ scroll: UIScrollView) {
            tab.notePinnedTop()
            guard scroll.isDragging else { return }
            let offset = scroll.contentOffset.y
            let top = -scroll.contentInset.top
            let end = scroll.contentSize.height + scroll.contentInset.bottom - scroll.bounds.height
            guard let next = ToolbarHiding.current(folded: folded)
                .dragged(tab.controls, from: anchor, to: offset, within: top...max(top, end)) else { return }
            anchor = offset
            if tab.controls != next { tab.controls = next }
        }
    }
}
