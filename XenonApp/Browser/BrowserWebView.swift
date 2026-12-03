import SwiftUI
import WebKit

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat
    let bleed: EdgeInsets

    func makeCoordinator() -> Coordinator { Coordinator(tab: tab) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = tab.webView
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26, *) { webView.obscuredContentInsets = .zero }
        webView.scrollView.panGestureRecognizer.addTarget(context.coordinator, action: #selector(Coordinator.pan(_:)))
        return webView
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.tab.capturePagePreview()
        webView.scrollView.panGestureRecognizer.removeTarget(coordinator, action: #selector(Coordinator.pan(_:)))
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if webView.overrideUserInterfaceStyle != style { webView.overrideUserInterfaceStyle = style }
        // The controls overlay the page. Insetting WebKit's scroll content would
        // also shorten visualViewport and every fixed-position website element.
        let indicators = UIEdgeInsets(top: bleed.top + (controlsEdge == .top ? controlsHeight : 0), left: 0,
                                      bottom: bleed.bottom + (controlsEdge == .bottom ? controlsHeight : 0), right: 0)
        if webView.scrollView.verticalScrollIndicatorInsets != indicators {
            webView.scrollView.verticalScrollIndicatorInsets = indicators
        }
    }

    @MainActor final class Coordinator: NSObject {
        let tab: BrowserTab
        private var anchor: CGFloat = 0

        init(tab: BrowserTab) { self.tab = tab }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            let scroll = tab.webView.scrollView
            let translation = gesture.translation(in: scroll)
            switch gesture.state {
            case .began: anchor = translation.y
            case .changed:
                guard abs(translation.y) > abs(translation.x),
                      scroll.contentSize.height > scroll.bounds.height else { return }
                let downPage = anchor - translation.y
                if downPage > 30 && scroll.contentOffset.y > -scroll.adjustedContentInset.top {
                    if !tab.isReading { tab.isReading = true }
                    anchor = translation.y
                } else if downPage < -16 {
                    if tab.isReading { tab.isReading = false }
                    anchor = translation.y
                }
            default: break
            }
        }
    }
}
