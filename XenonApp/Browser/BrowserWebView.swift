import SwiftUI
import WebKit
import XenonCore

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    /// The status band the web view reaches under. A page at rest starts below it and scrolls beneath it.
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

    func makeUIView(context: Context) -> WKWebView {
        let webView = tab.webView
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator
        return webView
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.tab.capturePagePreview()
        if webView.scrollView.delegate === coordinator { webView.scrollView.delegate = nil }
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onPinchClosed = onPinchClosed
        context.coordinator.folded = folded
        let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if webView.overrideUserInterfaceStyle != style { webView.overrideUserInterfaceStyle = style }
        if tab.defaultZoom != defaultZoom { tab.defaultZoom = defaultZoom }
        if webView.allowsLinkPreview != linkPreviews { webView.allowsLinkPreview = linkPreviews }
        // The controls float over the page and take no room from it; only the band is inset.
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
        let band = coordinator.band
        obscure(webView, by: band)
        guard scroll.contentInset.top != band else { return }
        let atTop = scroll.contentOffset.y <= -scroll.contentInset.top
        scroll.contentInset.top = band
        scroll.verticalScrollIndicatorInsets.top = band
        if atTop { scroll.contentOffset.y = -band }
    }

    /// WebKit lays fixed and sticky bars out below an obscured edge, while the page scrolls beneath it.
    private func obscure(_ webView: WKWebView, by band: CGFloat) {
        guard #available(iOS 26.0, *) else { return }
        let inset = keepsBarsBelowTop ? band : 0
        if webView.obscuredContentInsets.top != inset { webView.obscuredContentInsets.top = inset }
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
            let next: ControlsVisibility
            if offset - anchor > 30, offset > -scroll.contentInset.top {
                next = ToolbarHiding.current(folded: folded).scrolledDown(from: tab.controls)
            } else if offset - anchor < -16 {
                next = tab.controls.scrolledUp
            } else {
                return
            }
            anchor = offset
            if tab.controls != next { tab.controls = next }
        }
    }
}
