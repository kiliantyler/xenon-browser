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
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator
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
        // Hiding the controls hides the status bar, and the page takes its band: a site's own bar slides to
        // the top of the screen, and back down when the controls return.
        let band = tab.controls == .shown ? top : 0
        // A page below the band is as tall as the room there, which is what `vh` measures. One that slides
        // its bars under the band fills the window and starts inset.
        let room = keepsBarsBelowTop ? band : 0
        if host.band != room {
            host.band = room
            if host.window != nil, context.environment.browserAnimation != nil {
                UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    host.layoutIfNeeded()
                }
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
        var band: CGFloat = 0 { didSet { if band != oldValue { setNeedsLayout() } } }

        override func layoutSubviews() {
            super.layoutSubviews()
            let frame = bounds.inset(by: UIEdgeInsets(top: band, left: 0, bottom: 0, right: 0))
            for page in subviews where page.frame != frame { page.frame = frame }
        }
    }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        let tab: BrowserTab
        var onPinchClosed: () -> Void = {}
        var folded = true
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
