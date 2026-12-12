import Foundation
import Network
import WebKit
import XenonCore

/// One bridge per web view. Only Xenon's isolated scripts can call it. Never share cookies,
/// credentials or caches with other tabs, even for two windows on the same site.
@MainActor
final class DarkPages: NSObject, WKScriptMessageHandlerWithReply {
    private static let source = Task.detached {
        guard let file = Bundle.main.url(forResource: "darkreader", withExtension: "js"),
              let engine = try? String(contentsOf: file, encoding: .utf8) else { return "" }
        return PageTools.darkPage(engine: engine) + """
        ;
        const bridge = webkit.messageHandlers.darkPages;
        if (window !== top) {
          const id = crypto.getRandomValues(new Uint32Array(4)).join('-');
          addEventListener('pageshow', () => bridge.postMessage({id, active: true}));
          addEventListener('pagehide', () => bridge.postMessage({id, active: false}));
        } else {
          let previous, changes;
          globalThis.__xenonReportBackground = () => {
            if (!globalThis.DarkReader?.isEnabled()) {
              changes?.disconnect();
              changes = previous = null;
              return;
            }
            if (!changes && document.body) {
              changes = new MutationObserver(__xenonReportBackground);
              for (const element of [document.body, document.documentElement]) {
                changes.observe(element, {attributes: true, attributeFilter: ['style', 'class', 'bgcolor']});
              }
              if (document.head) changes.observe(document.head, {childList: true, subtree: true});
            }
            for (const element of [document.body, document.documentElement]) {
              if (!element) continue;
              const color = getComputedStyle(element).backgroundColor;
              if (color === 'rgba(0, 0, 0, 0)') continue;
              if (color !== previous) {
                previous = color;
                bridge.postMessage(color.match(/[0-9.]+/g).slice(0, 3).map(Number));
              }
              break;
            }
          };
          document.addEventListener('DOMContentLoaded', __xenonReportBackground, {once: true});
          addEventListener('pageshow', () => { previous = null; __xenonReportBackground(); });
        }
        """
    }

    var onBackground: (([Double]) -> Void)?
    private let session: URLSession
    private var frames: [String: WKFrameInfo] = [:]
    private var library: WKUserScript?
    private(set) var enabled = false
    private(set) var installed = false

    init(configuration: WKWebViewConfiguration, network settings: URLSessionConfiguration) {
        settings.proxyConfigurations = configuration.websiteDataStore.proxyConfigurations
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        session = URLSession(configuration: settings)
        super.init()
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .defaultClient, name: "darkPages")
    }

    deinit { session.invalidateAndCancel() }

    /// Called by navigation policy, outside view construction. Privacy refreshes reinstall the same scripts.
    func prepare() async {
        if library == nil {
            let script = await Self.source.value
            library = WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)
        }
    }

    func install(on controller: WKUserContentController, enabled: Bool) {
        guard let library else { return }
        installed = true
        self.enabled = enabled
        controller.addUserScript(library)
        if enabled {
            controller.addUserScript(WKUserScript(source: "__xenonSetDark(true)", injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false, in: .defaultClient))
        }
    }

    func committed() { frames.removeAll() }

    func apply(to view: WKWebView, enabled: Bool) {
        let script = "__xenonSetDark(\(enabled))"
        view.evaluateJavaScript(script + "; __xenonReportBackground()", in: nil, in: .defaultClient, completionHandler: nil)
        for frame in frames.values {
            view.evaluateJavaScript(script, in: frame, in: .defaultClient, completionHandler: nil)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        if message.frameInfo.isMainFrame, let rgb = message.body as? [Double], rgb.count == 3 {
            if enabled { onBackground?(rgb) }
            return replyHandler(nil, nil)
        }
        if !message.frameInfo.isMainFrame, let frame = message.body as? [String: Any],
           let id = frame["id"] as? String, let active = frame["active"] as? Bool {
            frames[id] = active ? message.frameInfo : nil
            return replyHandler(nil, nil)
        }
        guard enabled, let address = message.body as? String, let url = URL(string: address),
              url.user == nil, url.password == nil, url.host != nil, url.scheme == "https", url.port == nil else {
            return replyHandler(nil, "Unsupported stylesheet URL")
        }
        Task { [weak self, session] in
            do {
                let text = try await Self.stylesheet(url, session: session)
                guard self?.enabled == true else { return replyHandler(nil, "Dark Pages is off") }
                replyHandler(text, nil)
            } catch {
                replyHandler(nil, "Could not read stylesheet")
            }
        }
    }

    /// Keep requests on the HTTPS origin that Dark Reader approved, including redirects.
    private final class StylesheetRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
                  url.host == task.originalRequest?.url?.host else { return nil }
            return request
        }
    }

    nonisolated private static func stylesheet(_ url: URL, session: URLSession) async throws -> String {
        let (bytes, response) = try await session.bytes(from: url, delegate: StylesheetRedirect())
        let limit = 4 * 1024 * 1024
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.mimeType == "text/css", http.expectedContentLength <= limit else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
