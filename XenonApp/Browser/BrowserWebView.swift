import SwiftUI
import WebKit
import XenonCore

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    /// The status band above the page. A page at rest starts below it and scrolls up into it.
    let top: CGFloat
    /// Whether the page's own fixed bars stay below that band, clear of the camera, or slide under it.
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
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator
        // The page draws on into the band above its own frame as it scrolls.
        webView.scrollView.clipsToBounds = false
        let host = PageHost()
        host.clipsToBounds = true
        host.addSubview(webView)
        return host
    }

    static func dismantleUIView(_ host: PageHost, coordinator: Coordinator) {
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
        // Hiding the controls hides the status bar, and the band goes with it. The page keeps the room it
        // had, or it would jump under the camera and back.
        // ponytail: a band that shrinks while the controls are hidden is taken up when they next show.
        let coordinator = context.coordinator
        if top != coordinator.top {
            coordinator.top = top
            if tab.controls == .shown || top > coordinator.band { coordinator.band = top }
        }
        // A page whose bars stay clear of the camera is as tall as the room below the band, which is what
        // `vh` measures. One that slides its bars under the band fills the window and starts inset.
        let band = coordinator.band
        host.band = keepsBarsBelowTop ? band : 0
        // ponytail: the band takes the page's backdrop when the tab next reports a change, not as it repaints.
        let backdrop = webView.underPageBackgroundColor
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
        var band: CGFloat = 0 { didSet { if band != oldValue { setNeedsLayout() } } }

        override func layoutSubviews() {
            super.layoutSubviews()
            let frame = bounds.inset(by: UIEdgeInsets(top: band, left: 0, bottom: 0, right: 0))
            for page in subviews where page.frame != frame { page.frame = frame }
        }

        /// The page shows in the band once it has scrolled, so it takes the touches that land on it there.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let hit = super.hitTest(point, with: event)
            guard hit === self, let scroll = (subviews.first as? WKWebView)?.scrollView else { return hit }
            let page = scroll.subviews.lazy.compactMap { $0.hitTest(self.convert(point, to: $0), with: event) }.first
            return page ?? hit
        }
    }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        let tab: BrowserTab
        var onPinchClosed: () -> Void = {}
        var folded = true
        /// The status band last reported, and the room the page keeps for it.
        var top: CGFloat?
        var band: CGFloat = 0
        private var anchor: CGFloat = 0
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
