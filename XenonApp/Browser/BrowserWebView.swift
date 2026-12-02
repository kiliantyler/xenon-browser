import SwiftUI
import WebKit

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    let controlsEdge: VerticalEdge
    let controlsHeight: CGFloat

    func makeUIView(context: Context) -> WKWebView { tab.webView }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let insets = UIEdgeInsets(top: controlsEdge == .top ? controlsHeight : 0, left: 0,
                                  bottom: controlsEdge == .bottom ? controlsHeight : 0, right: 0)
        let scroll = webView.scrollView
        guard scroll.contentInset != insets else { return }
        let wasAtTop = scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset = insets
        scroll.verticalScrollIndicatorInsets = insets
        if #available(iOS 26, *) {
            webView.obscuredContentInsets = insets
        }
        if wasAtTop {
            scroll.contentOffset.y = -insets.top
        }
    }
}
