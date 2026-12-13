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
        // A page-cache restore reuses the original script and its theme, including one-off toggles.
        if (window !== top) {
          const id = crypto.getRandomValues(new Uint32Array(4)).join('-');
          // Register before loading subresources so a toggle during load reaches this frame.
          const register = () => bridge.postMessage({id, active: true});
          register();
          addEventListener('pageshow', async event => {
            if (event.persisted) __xenonSetDark(await register());
          });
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
            // Match the strip touching the status icons, skipping narrow foreground controls.
            const edge = document.elementsFromPoint(innerWidth / 2, 1).filter(element =>
              element !== document.body && element !== document.documentElement &&
              element.getBoundingClientRect().width >= innerWidth * 0.85);
            for (const element of [...edge, document.body, document.documentElement]) {
              if (!element) continue;
              const style = getComputedStyle(element);
              const color = style.backgroundImage.match(/^linear-gradient[(].*?(rgb[(][^)]+[)])/i)?.[1]
                ?? style.backgroundColor;
              if (!color.startsWith('rgb(')) continue;
              if (color !== previous) {
                previous = color;
                bridge.postMessage(color.match(/[0-9.]+/g).slice(0, 3).map(Number));
              }
              break;
            }
          };
          document.addEventListener('DOMContentLoaded', __xenonReportBackground, {once: true});
          addEventListener('pageshow', async event => {
            if (event.persisted) __xenonSetDark(await bridge.postMessage('restored'));
            __xenonReportBackground();
          });
          addEventListener('resize', __xenonReportBackground);
          addEventListener('pagehide', () => { previous = null; });
        }
        """
    }

    var onBackground: (([Double]) -> Void)?
    var requiresLoadedSheet = true
    private let session: URLSession
    private var frames: [String: WKFrameInfo] = [:]
    // All frames share one document budget. Reserve before starting work so simultaneous
    // responses cannot each consume the remaining allowance. Never queue excess requests.
    private static let sheetLimit = 4 * 1024 * 1024
    private static let documentLimit = 4 * sheetLimit
    private var remainingBytes = DarkPages.documentLimit
    private var attempts = 0
    private var fetches: [UUID: Task<Void, Never>] = [:]
    private var library: WKUserScript?
    private(set) var enabled = false
    private(set) var installed: Bool?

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
        // Navigation policy can still become a download or fail. Only commit changes the active bridge.
        installed = enabled
        controller.addUserScript(library)
        if enabled {
            controller.addUserScript(WKUserScript(source: "__xenonSetDark(true)", injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false, in: .defaultClient))
        }
    }

    func committed() {
        enabled = installed ?? false
        frames.removeAll()
        cancelFetches()
        fetches.removeAll()
        attempts = 0
        remainingBytes = Self.documentLimit
    }

    private func cancelFetches() {
        // Keep same-document entries until cleanup refunds their unconsumed reservations.
        for task in fetches.values { task.cancel() }
    }

    func apply(to view: WKWebView, enabled: Bool) {
        self.enabled = enabled
        if !enabled { cancelFetches() }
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
            return replyHandler(enabled, nil)
        }
        if message.body as? String == "restored" { return replyHandler(enabled, nil) }
        guard enabled, let address = message.body as? String, let url = URL(string: address),
              url.user == nil, url.password == nil, url.host != nil, url.scheme == "https", url.port == nil else {
            return replyHandler(nil, "Unsupported stylesheet URL")
        }
        guard attempts < 32, fetches.count < 4, remainingBytes > 0 else {
            return replyHandler(nil, "Stylesheet limit reached")
        }
        let id = UUID()
        let limit = min(remainingBytes, Self.sheetLimit)
        remainingBytes -= limit
        attempts += 1
        fetches[id] = Task { [weak self, session] in
            var unused = limit
            defer {
                if self?.fetches.removeValue(forKey: id) != nil { self?.remainingBytes += unused }
            }
            do {
                try Task.checkCancellation()
                if self?.requiresLoadedSheet != false {
                    guard let view = message.webView,
                          try await Self.allowsStylesheet(address, in: message.frameInfo, of: view) else {
                        return replyHandler(nil, "Stylesheet not loaded by WebKit")
                    }
                }
                guard self?.enabled == true else { return replyHandler(nil, "Dark Pages is off") }
                try Task.checkCancellation()
                let text = try await Self.stylesheet(url, session: session, remaining: &unused)
                try Task.checkCancellation()
                replyHandler(text, nil)
            } catch {
                replyHandler(nil, "Could not read stylesheet")
            }
        }
    }

    /// WebKit exposes no standalone rule matcher. A parent sheet on another origin hides
    /// its imports, so ask WebKit to preload the child as CSS in the requesting frame.
    /// The preload uses that frame's rules without applying a second copy of the stylesheet.
    static func allowsStylesheet(_ address: String, in frame: WKFrameInfo?, of view: WKWebView) async throws -> Bool {
        try await view.callAsyncJavaScript("""
            const seen = new Set();
            let opaque = false;
            function loaded(sheet) {
              if (!sheet || seen.has(sheet)) return false;
              seen.add(sheet);
              if (sheet.href === address) return true;
              try {
                for (const rule of sheet.cssRules) {
                  if (rule instanceof CSSImportRule && loaded(rule.styleSheet)) return true;
                  if (rule instanceof CSSStyleRule) break;
                }
              } catch (error) {
                if (error.name === 'SecurityError') opaque = true;
              }
              return false;
            }
            if ([...document.styleSheets].some(loaded)) return true;
            if (!opaque || !document.head) return false;
            return new Promise(resolve => {
              const link = document.createElement('link');
              link.rel = 'preload';
              link.as = 'style';
              link.href = address;
              const changed = new MutationObserver(() => finish(false));
              function finish(allowed) {
                changed.disconnect();
                removeEventListener('pagehide', cancel);
                link.remove();
                resolve(allowed);
              }
              const cancel = () => finish(false);
              link.onload = event => finish(event.isTrusted && link.href === address);
              link.onerror = cancel;
              addEventListener('pagehide', cancel, {once: true});
              changed.observe(link, {attributes: true});
              document.head.append(link);
            });
            """, arguments: ["address": address], in: frame, contentWorld: .defaultClient) as? Bool == true
    }

    /// A redirect target, even on the same host, has not passed WebKit's path rules.
    private final class StylesheetRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    nonisolated private static func stylesheet(_ url: URL, session: URLSession, remaining: inout Int) async throws -> String {
        let (bytes, response) = try await session.bytes(from: url, delegate: StylesheetRedirect())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.mimeType == "text/css", http.expectedContentLength <= remaining else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard remaining > 0 else { throw URLError(.dataLengthExceedsMaximum) }
            remaining -= 1
            data.append(byte)
        }
        // A byte-order mark wins over the HTTP charset, then CSS's leading @charset.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]),
           let text = String(data: data, encoding: .utf16) { return text }
        let prefix = String(decoding: data.prefix(1024), as: UTF8.self)
        let declaration = prefix.hasPrefix("@charset \"") ? prefix.dropFirst(10).components(separatedBy: "\";").first : nil
        if let charset = http.textEncodingName ?? declaration {
            let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }
}
