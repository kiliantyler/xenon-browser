import SwiftUI
import WebKit
import XenonCore

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    /// The status band above the page, which the page takes while the controls are hidden.
    let top: CGFloat
    /// Whether this pane touches the top edge of the window (false for the lower half of a horizontal split).
    let atWindowTop: Bool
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
        let webView = tab.displayWebView()
        DiagnosticLog.record("tab[\(tab.shortID)] BrowserWebView.makeUIView webView.superview=\(webView.superview != nil) win=\(webView.window != nil)")
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = context.coordinator
        let host = PageHost()
        host.tabShortID = tab.shortID
        host.clipsToBounds = true
        host.addSubview(webView)
        if #available(iOS 26, *) { host.addSubview(host.cover) }
        return host
    }

    static func dismantleUIView(_ host: PageHost, coordinator: Coordinator) {
        coordinator.stopBandAnimation()
        DiagnosticLog.record("tab[\(coordinator.tab.shortID)] BrowserWebView.dismantleUIView")
        guard let webView = coordinator.tab.loadedWebView else { return }
        coordinator.tab.capturePagePreview()
        if webView.scrollView.delegate === coordinator { webView.scrollView.delegate = nil }
    }

    func updateUIView(_ host: PageHost, context: Context) {
        guard let webView = tab.loadedWebView else { return }
        context.coordinator.onPinchClosed = onPinchClosed
        context.coordinator.folded = folded
        let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if webView.overrideUserInterfaceStyle != style { webView.overrideUserInterfaceStyle = style }
        if tab.defaultZoom != defaultZoom { tab.defaultZoom = defaultZoom }
        if webView.allowsLinkPreview != linkPreviews { webView.allowsLinkPreview = linkPreviews }
        let scroll = webView.scrollView
        if scroll.bounces != bounces { scroll.bounces = bounces }
        let from = scroll.contentOffset.y
        let layout = BrowserLayout.pageTop(
            top: top,
            atWindowTop: atWindowTop,
            previousShownTop: context.coordinator.shownTop,
            controls: tab.controls,
            dragging: scroll.isDragging,
            keepsBarsBelowTop: keepsBarsBelowTop,
            pinsItsTop: tab.pinsItsTop,
            previousBand: host.band,
            previousInset: scroll.contentInset.top,
            offset: from,
            mounted: host.window != nil,
            usesObscuredInsets: host.usesObscuredInsets
        )
        context.coordinator.shownTop = layout.shownTop
        let bandChanged = host.band != layout.band
        let insetChanged = scroll.contentInset.top != layout.inset
        let animated = host.window != nil && context.environment.browserAnimation != nil
        // A page is cut off at the band only below a bar of its own, which nothing is to show above. One
        // with no bar fills the window and scrolls up through its top inset, behind the status icons.
        if scroll.clipsToBounds != layout.clipsToBounds { scroll.clipsToBounds = layout.clipsToBounds }
        if context.coordinator.slidingTo == nil { host.setBackdrop(tab.bandColour) }
        if animated, layout.clipsToBounds, !insetChanged,
           bandChanged || context.coordinator.slidingTo == layout.band {
            context.coordinator.slideBand(in: host, to: layout.band)
            return
        }
        context.coordinator.stopBandAnimation()
        if bandChanged || insetChanged {
            host.band = layout.band
            // That scroll is the web view's, not the finger's, and is not to hide or show the controls.
            context.coordinator.anchor += layout.offset - from
            let settle = {
                if insetChanged {
                    scroll.contentInset.top = layout.inset
                    scroll.verticalScrollIndicatorInsets.top = layout.inset
                }
                if bandChanged { host.layoutIfNeeded() }
                if scroll.contentOffset.y != layout.offset { scroll.contentOffset.y = layout.offset }
            }
            if animated {
                UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: settle)
            } else {
                settle()
            }
        }
    }

    /// The window a pane's page fills, with the web view held `band` below its top edge.
    final class PageHost: UIView {
        var tabShortID = ""
        var usesObscuredInsets: Bool {
            if #available(iOS 26, *) { return true }
            return false
        }
        let cover = UIView()
        var band: CGFloat = 0 { didSet { if band != oldValue { setNeedsLayout() } } }

        func setBackdrop(_ color: UIColor) {
            if backgroundColor != color { backgroundColor = color }
            if cover.backgroundColor != color { cover.backgroundColor = color }
        }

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
            if #available(iOS 26, *), let page = subviews.first as? WKWebView {
                // WebKit keeps sticky elements below the cover without moving
                // the scroll view or taking over an in-flight gesture.
                if page.frame != bounds { page.frame = bounds }
                cover.frame = CGRect(x: 0, y: 0, width: bounds.width, height: band)
                if page.obscuredContentInsets.top != band { page.obscuredContentInsets.top = band }
                return
            }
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
        private weak var slidingHost: PageHost?
        private var slide: (link: CADisplayLink, start: CFTimeInterval, from: CGFloat, to: CGFloat)?
        var slidingTo: CGFloat? { slide?.to }

        init(tab: BrowserTab) { self.tab = tab }

        // WebKit lays out sticky elements at the model offset immediately, even
        // inside a UIView animation. Move the viewport and offset in lockstep.
        func slideBand(in host: PageHost, to target: CGFloat) {
            guard slide?.to != target else { return }
            stopBandAnimation()
            let link = CADisplayLink(target: self, selector: #selector(stepBand))
            slidingHost = host
            slide = (link, CACurrentMediaTime(), host.band, target)
            link.add(to: .main, forMode: .common)
        }

        func stopBandAnimation() {
            guard slide != nil else { return }
            slide?.link.invalidate()
            slide = nil
            slidingHost = nil
        }

        @objc private func stepBand() {
            guard let slide, let host = slidingHost, let view = tab.loadedWebView,
                  view.superview === host else { return stopBandAnimation() }
            let t = min(1, max(0, (slide.link.targetTimestamp - slide.start) / 0.3))
            // UIScrollView rounds offsets to pixels. Round the absolute position
            // before taking its delta so rounding errors cannot accumulate.
            let scale = host.traitCollection.displayScale
            let position = slide.from + (slide.to - slide.from) * t * t * (3 - 2 * t)
            let band = t == 1 ? slide.to : (position * scale).rounded() / scale
            if host.usesObscuredInsets {
                host.band = band
                host.layoutIfNeeded()
            } else {
                let scroll = view.scrollView
                let from = scroll.contentOffset.y
                let offset = from > 0 ? max(0, from + band - host.band) : from
                anchor += offset - from
                host.band = band
                host.layoutIfNeeded()
                if scroll.contentOffset.y != offset { scroll.contentOffset.y = offset }
            }
            guard t == 1 else { return }
            slide.link.invalidate()
            guard band > 0 else { return stopBandAnimation() }
            // The last sample belongs to the moving viewport. Keep the old
            // backdrop until WebKit has painted and reported the final edge.
            Task { [weak self, weak host, weak view, link = slide.link] in
                _ = try? await view?.callAsyncJavaScript("await globalThis.__xenonSettledBackground?.()",
                                                        contentWorld: .defaultClient)
                guard let self, self.slide?.link === link else { return }
                self.stopBandAnimation()
                host?.setBackdrop(self.tab.bandColour)
            }
        }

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
