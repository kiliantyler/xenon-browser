import Foundation
import Network
import WebKit
import XenonCore

/// One bridge per web view. Only Xenon's isolated scripts can call it. Never share cookies,
/// credentials or caches with other tabs, even for two windows on the same site.
@MainActor
final class DarkPages: NSObject, WKScriptMessageHandlerWithReply {
    // WebKit implements style.colorScheme as a named property, with no setter on the
    // prototype. Rule edits don't mutate a DOM node. Compare the declaration at the
    // end of the page's editing turn, returning the original WebKit object throughout.
    // The page can only request a fresh read. The decision and bridge stay isolated.
    private static let ruleChanges = WKUserScript(source: #"""
    (() => {
      const proto = CSSStyleRule.prototype;
      const style = Object.getOwnPropertyDescriptor(proto, 'style');
      if (!style?.get || !style.configurable) return;
      const pending = new Map();
      function check() {
        let changed = false;
        for (const [declaration, before] of pending) {
          if (declaration.colorScheme !== before) { changed = true; break; }
        }
        pending.clear();
        if (changed) document.dispatchEvent(new Event('__xenonSchemeChanged'));
      }
      function readStyle() {
        const declaration = style.get.call(this);
        if (!pending.size) queueMicrotask(check);
        if (!pending.has(declaration)) pending.set(declaration, declaration.colorScheme);
        return declaration;
      }
      document.addEventListener('__xenonWatchScheme', () => {
        if (Object.getOwnPropertyDescriptor(proto, 'style')?.get === style.get)
          Object.defineProperty(proto, 'style', {...style, get: readStyle});
      });
      document.addEventListener('__xenonUnwatchScheme', () => {
        pending.clear();
        if (Object.getOwnPropertyDescriptor(proto, 'style')?.get === readStyle)
          Object.defineProperty(proto, 'style', style);
      });
      document.dispatchEvent(new Event('__xenonSchemeReady'));
    })();
    """#, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)

    private static let source = Task.detached {
        guard let file = Bundle.main.url(forResource: "darkreader", withExtension: "js"),
              let engine = try? String(contentsOf: file, encoding: .utf8) else { return "" }
        return PageTools.darkPage(engine: engine) + #"""
        ;
        const bridge = webkit.messageHandlers.darkPages;
        // A page-cache restore reuses the original script and its theme, including one-off toggles.
        if (window !== top) {
          const id = crypto.getRandomValues(new Uint32Array(4)).join('-');
          globalThis.__xenonDarkFrame = id;
          // Register before loading subresources so a toggle during load reaches this frame.
          const register = async () => {
            const active = await bridge.postMessage({id, active: true});
            __xenonSetDark(active);
          };
          register();
          addEventListener('pageshow', event => { if (event.persisted) register(); });
          addEventListener('pagehide', () => bridge.postMessage({id, active: false}));
        } else {
          let previous, candidate, changes, reported;
          // Only a vertical gradient with ordinary stops has a single unambiguous top colour.
          const topColor = (element, style, edgeY) => {
            if (style.backgroundImage === 'none') return style.backgroundColor;
            const bounds = element.getBoundingClientRect();
            let top = bounds.top - edgeY;
            // WebKit can move a pinned header past the hit-test line during
            // a viewport change. Its gradient is anchored to the header.
            if (top < -1) {
              for (let node = element; node && node !== document.body; node = node.parentElement) {
                const box = getComputedStyle(node);
                if (box.top === '0px' && (box.position === 'sticky' || box.position === 'fixed')) {
                  top = bounds.top - node.getBoundingClientRect().top;
                  break;
                }
              }
            }
            if (top < -1 || style.backgroundAttachment !== 'scroll') return null;
            const gradient = /^linear-gradient\((?:(to top|to bottom|0deg|180deg), )?(.+)\)$/.exec(style.backgroundImage);
            if (!gradient) return null;
            const dimension = (value, span) => {
              if (value.endsWith('px')) return parseFloat(value);
              if (value.endsWith('%')) return parseFloat(value) * span / 100;
              return NaN;
            };
            const size = style.backgroundSize.split(' ');
            if (size[0] === 'cover' || size[0] === 'contain') return null;
            const height = !size[1] || size[1] === 'auto' ? bounds.height : dimension(size[1], bounds.height);
            const y = top + dimension(style.backgroundPositionY, bounds.height - height);
            if (!Number.isFinite(y)) return null;
            if (style.backgroundRepeat === 'no-repeat') {
              const width = size[0] === 'auto' ? bounds.width : dimension(size[0], bounds.width);
              const x = bounds.left + dimension(style.backgroundPositionX, bounds.width - width);
              if (!Number.isFinite(x)) return null;
              if (y > 1 || y + height <= 1 || x > innerWidth / 2 || x + width <= innerWidth / 2) return style.backgroundColor;
            }
            if (Math.abs(y) > 1 || height <= 1) return null;
            const stops = gradient[2].split(/, (?=rgb\()/);
            const colors = stops.map(stop => /^(rgb\([^)]+\))(?: ([0-9.]+)%)?$/.exec(stop));
            if (colors.length < 2 || colors.some(stop => !stop || Number(stop[2]) > 100)) return null;
            const up = gradient[1] === '0deg' || gradient[1] === 'to top';
            return (up ? colors.at(-1) : colors[0])[1];
          };
          globalThis.__xenonReportBackground = (frame = false) => {
            if (!changes && document.body) {
              changes = new MutationObserver(__xenonReportBackground);
              for (const element of [document.body, document.documentElement]) {
                changes.observe(element, {attributes: true, attributeFilter: ['style', 'class', 'bgcolor']});
              }
              if (document.head) changes.observe(document.head, {childList: true, subtree: true});
            }
            // During a pull-down WebKit reports a negative scroll position. Follow the
            // document edge instead of sampling the empty space above the page.
            const edgeY = Math.max(0, -scrollY);
            const hits = document.elementsFromPoint(innerWidth / 2, edgeY + 1);
            const edge = hits.filter(element =>
              element !== document.body && element !== document.documentElement &&
              element.getBoundingClientRect().width >= innerWidth * 0.85);
            // An image can hide both its own backing colour and the paint of its ancestors.
            // If the edge is ambiguous, use the page, then release the override to WebKit.
            const visibleColor = elements => {
              for (const element of elements) {
                if (!element) continue;
                const color = topColor(element, getComputedStyle(element), edgeY);
                if (color === null || color.startsWith('rgb(')) return color;
              }
              return null;
            };
            // A site's visible header takes precedence in both modes. Without
            // one, leave light pages to WebKit and the site's theme colour.
            const color = visibleColor(edge) ?? (__xenonSetDark.requested
              ? visibleColor([document.body, document.documentElement]) : null);
            // Sticky layout can briefly expose the body underneath the header.
            // Confirm a new colour on the next paint before changing the band.
            if (previous !== undefined && color !== previous && scrollY > 0 &&
                (frame !== true || candidate !== color)) {
              // Native scroll callbacks and mutations can run before the same
              // paint. Only a frame callback can supply a confirming sample.
              if (frame === true) candidate = color;
              refreshEdge();
              return hits;
            }
            candidate = undefined;
            if (color !== previous) {
              previous = color;
              reported = bridge.postMessage(color ? color.match(/[0-9.]+/g).slice(0, 3).map(Number) : []);
            }
            return hits;
          };
          globalThis.__xenonSettledBackground = async () => {
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            previous = candidate = undefined;
            __xenonReportBackground();
            await reported;
          };
          document.addEventListener('DOMContentLoaded', __xenonReportBackground, {once: true});
          // Dark Reader empties its loading placeholder for good once the parsed page is themed. The tab
          // keeps the dark page it left on screen until then. Watching ends when the document is ready.
          const reportThemed = () => {
            if (document.readyState === 'loading') return;
            if (globalThis.DarkReader?.isEnabled() && document.querySelector('.darkreader--fallback')?.textContent) return;
            themed.disconnect();
            document.removeEventListener('readystatechange', reportThemed);
            // A page using its own dark scheme is already ready without a fallback.
            if (__xenonSetDark.requested) bridge.postMessage('themed');
          };
          const themed = new MutationObserver(reportThemed);
          themed.observe(document, {childList: true, subtree: true, characterData: true});
          document.addEventListener('readystatechange', reportThemed);
          // A reload, dark or not, keeps the page it replaces on screen until this one has loaded, grown to
          // most of that page's height, stopped adding or removing elements for 6 frames, and drawn the
          // pictures in view: many sites build their content with scripts after load.
          // ponytail: height and quiet frames stand in for "the scripts are done"; the tab's 1 s deadline
          // shows a page that never gets there.
          (async () => {
            if (document.readyState !== 'complete') await new Promise(loaded => addEventListener('load', loaded, {once: true}));
            const height = await bridge.postMessage('rebuilding');
            if (!height) return;
            let changed = true;
            const changes = new MutationObserver(() => { changed = true; });
            changes.observe(document, {childList: true, subtree: true});
            for (let frames = 0, quiet = 0;
                 frames < 120 && (quiet < 6 || document.documentElement.scrollHeight < height * 0.75); frames++) {
              await new Promise(frame => requestAnimationFrame(frame));
              quiet = changed ? 0 : quiet + 1;
              changed = false;
            }
            changes.disconnect();
            // A carousel's other slides sit beside the view and may never load, so only pictures on screen count.
            const inView = [...document.images].filter(image => {
              const box = image.getBoundingClientRect();
              return box.top < innerHeight && box.bottom > 0 && box.left < innerWidth && box.right > 0;
            });
            await Promise.all(inView.map(image => image.decode().catch(() => {})));
            await new Promise(drawn => requestAnimationFrame(() => requestAnimationFrame(drawn)));
            bridge.postMessage('pictured');
          })();
          addEventListener('pageshow', async event => {
            if (event.persisted) {
              __xenonSetDark(await bridge.postMessage('restored'));
              bridge.postMessage('pictured');
            }
            __xenonReportBackground();
          });
          let scheduled = false;
          const refreshEdge = () => {
            if (scheduled) return;
            scheduled = true;
            requestAnimationFrame(() => {
              scheduled = false;
              __xenonReportBackground(true);
            });
          };
          addEventListener('scroll', refreshEdge, {passive: true});
          for (const event of ['resize', 'focusin', 'focusout', 'transitionend']) {
            addEventListener(event, refreshEdge, true);
          }
          addEventListener('pagehide', () => { candidate = previous = undefined; });
        }
        """#
    }

    var onBackground: (([Double]?) -> Void)?
    /// The main document's dark theme is in place, or with `true`, a reloaded page is rebuilt and its pictures in view are drawn.
    var onThemed: ((_ pictured: Bool) -> Void)?
    /// The height, in CSS pixels, of the page a reload keeps on screen; `nil` when nothing is held.
    var heldHeight: (() -> Double?)?
    private let authorize: @MainActor (String, WKFrameInfo?, WKWebView) async throws -> Bool
    private let session: URLSession
    private var frames: [String: WKFrameInfo] = [:]
    // All frames share one document budget. Never queue excess work. Reserve bytes in
    // bounded chunks as they arrive so pending requests don't starve another frame.
    private static let sheetLimit = 4 * 1024 * 1024
    private static let documentLimit = 4 * sheetLimit
    private var remainingBytes = DarkPages.documentLimit
    private var document = 0
    private var attempts = 0
    private var policyTransition = false
    private var fetches: [UUID: (owner: String?, task: Task<Void, Never>)] = [:]
    private var library: WKUserScript?
    var hasLibrary: Bool { library != nil }
    private(set) var enabled = false
    private(set) var installed: Bool?

    init(configuration: WKWebViewConfiguration, network settings: URLSessionConfiguration,
         authorize: @escaping @MainActor (String, WKFrameInfo?, WKWebView) async throws -> Bool = DarkPages.allowsStylesheet) {
        self.authorize = authorize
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
        controller.addUserScript(Self.ruleChanges)
        controller.addUserScript(library)
        if enabled {
            controller.addUserScript(WKUserScript(source: "__xenonSetDark(true)", injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false, in: .defaultClient))
        }
    }

    func committed() {
        enabled = installed ?? false
        policyTransition = false
        frames.removeAll()
        document += 1
        cancelFetches()
        attempts = 0
        remainingBytes = Self.documentLimit
    }

    private func cancelFetches(for owner: String? = nil) {
        // Release the slots synchronously. An old task cannot debit a subsequent document.
        for (id, entry) in fetches where owner == nil || entry.owner == owner {
            fetches.removeValue(forKey: id)
            entry.task.cancel()
        }
    }

    /// The controller's rule lists are shared by the incoming and outgoing documents.
    /// Neither document may authorize new reads against the other one's exceptions.
    func setPolicyTransition(_ pending: Bool, in view: WKWebView) {
        guard policyTransition != pending else { return }
        policyTransition = pending
        if pending { stopStylesheets(in: view) }
    }

    private func stopStylesheets(in view: WKWebView) {
        cancelFetches()
        evaluate("globalThis.__xenonPreloads?.forEach(cancel => cancel())", in: view)
    }

    func apply(to view: WKWebView, enabled: Bool) {
        self.enabled = enabled
        if !enabled { stopStylesheets(in: view) }
        evaluate("__xenonSetDark(\(enabled)); globalThis.__xenonReportBackground?.()", in: view)
    }

    private func evaluate(_ script: String, in view: WKWebView) {
        view.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
        for frame in frames.values {
            view.evaluateJavaScript(script, in: frame, in: .defaultClient, completionHandler: nil)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        if message.frameInfo.isMainFrame, let rgb = message.body as? [Double], rgb.isEmpty || rgb.count == 3 {
            onBackground?(rgb.isEmpty ? nil : rgb)
            return replyHandler(nil, nil)
        }
        if !message.frameInfo.isMainFrame, let frame = message.body as? [String: Any],
           let id = frame["id"] as? String, let active = frame["active"] as? Bool {
            frames[id] = active ? message.frameInfo : nil
            if !active { cancelFetches(for: id) }
            return replyHandler(enabled, nil)
        }
        if message.frameInfo.isMainFrame, let stage = message.body as? String, stage == "themed" || stage == "pictured" {
            onThemed?(stage == "pictured")
            return replyHandler(nil, nil)
        }
        if message.frameInfo.isMainFrame, message.body as? String == "rebuilding" { return replyHandler(heldHeight?(), nil) }
        // A page-cache restore reports its pictures once it has the current theme again.
        if message.body as? String == "restored" { return replyHandler(enabled, nil) }
        let child = message.body as? [String: String]
        let owner = child?["id"]
        guard message.frameInfo.isMainFrame || owner.flatMap({ frames[$0] }) != nil,
              enabled, !policyTransition, let address = child?["url"] ?? message.body as? String, let url = URL(string: address),
              url.user == nil, url.password == nil, url.host != nil, url.scheme == "https", url.port == nil else {
            return replyHandler(nil, "Unsupported stylesheet URL")
        }
        guard attempts < 32, fetches.count < 4, remainingBytes > 0 else {
            return replyHandler(nil, "Stylesheet limit reached")
        }
        let id = UUID()
        let limit = min(remainingBytes, Self.sheetLimit)
        attempts += 1
        let task = Task { [weak self, session, authorize, document] in
            defer { self?.fetches.removeValue(forKey: id) }
            do {
                try Task.checkCancellation()
                // A document's own stylesheet policy still applies with Xenon's shields off.
                guard let view = message.webView, try await authorize(address, message.frameInfo, view) else {
                    return replyHandler(nil, "Stylesheet not loaded by WebKit")
                }
                guard self?.enabled == true else { return replyHandler(nil, "Dark Pages is off") }
                try Task.checkCancellation()
                let text = try await Self.stylesheet(url, session: session, limit: limit) { [weak self] amount in
                    // A cancelled task can refund only its own document. It cannot reserve more.
                    guard let self, self.document == document, amount <= remainingBytes,
                          amount < 0 || fetches[id] != nil else { return false }
                    remainingBytes -= amount
                    return true
                }
                try Task.checkCancellation()
                replyHandler(text, nil)
            } catch {
                replyHandler(nil, "Could not read stylesheet")
            }
        }
        fetches[id] = (owner, task)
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
            if (!opaque || !document.head || new URL(address).origin === location.origin) return false;
            return new Promise(resolve => {
              const link = document.createElement('link');
              link.rel = 'preload';
              link.as = 'style';
              link.crossOrigin = 'anonymous';
              link.referrerPolicy = 'no-referrer';
              link.href = address;
              const pending = globalThis.__xenonPreloads ??= new Set();
              const changed = new MutationObserver(() => finish(false));
              function finish(allowed) {
                if (!pending.delete(cancel)) return;
                changed.disconnect();
                removeEventListener('pagehide', cancel);
                link.onload = link.onerror = null;
                link.removeAttribute('href');
                link.remove();
                resolve(allowed);
              }
              const cancel = () => finish(false);
              pending.add(cancel);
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

    nonisolated static func stylesheet(
        _ url: URL, session: URLSession, limit: Int, reserve: @MainActor @Sendable (Int) -> Bool
    ) async throws -> String {
        let (bytes, response) = try await session.bytes(from: url, delegate: StylesheetRedirect())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.mimeType == "text/css", http.expectedContentLength <= limit else { throw URLError(.badServerResponse) }
        var data = Data()
        var reserved = 0
        // Settle the last partial chunk even if the stream fails or its frame goes away.
        var failure: Error?
        do {
            for try await byte in bytes {
                if data.count == reserved {
                    try Task.checkCancellation()
                    let amount = min(16 * 1024, limit - reserved)
                    guard amount > 0, await reserve(amount) else { throw URLError(.dataLengthExceedsMaximum) }
                    reserved += amount
                }
                data.append(byte)
            }
        } catch {
            failure = error
        }
        if reserved > data.count { _ = await reserve(data.count - reserved) }
        if let failure { throw failure }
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
