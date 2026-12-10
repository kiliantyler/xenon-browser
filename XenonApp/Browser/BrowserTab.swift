import Combine
import Foundation
import Translation
import UIKit
import WebKit
import XenonCore

@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id: UUID
    let isPrivate: Bool
    /// The tab group a regular tab belongs to; `nil` is the ungrouped set.
    var group: UUID?
    let webView: WKWebView

    @Published var title: String
    @Published var url: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var estimatedProgress = 0.0
    @Published var controls = ControlsVisibility.shown
    @Published var isLoading = false
    @Published var lastError: String?
    @Published var faviconURL: URL?
    /// Set when the user opens a fresh tab, so its address takes the keyboard.
    @Published var wantsAddressFocus = false
    @Published private(set) var isReader = false
    @Published private(set) var isDarkPage = false
    /// Whether the page holds something of its own at the top of the screen, such as a site's bar.
    @Published private(set) var pinsItsTop = false
    private var pinCheck: Task<Void, Never>?
    private var pinIsStale = false
    /// This tab's own request for the desktop or mobile layout; nil follows the site's stored choice.
    @Published private var desktopRequest: Bool?
    var isDesktopSite: Bool { desktopSite(for: url) }
    /// This tab's own zoom; `nil` follows the Website Settings default for the display.
    @Published var zoom: Double? { didSet { applyZoom() } }
    var defaultZoom = 1.0 { didSet { if zoom == nil, defaultZoom != oldValue { applyZoom() } } }
    /// Bumped by the page menu; the chrome owns the translation session that answers it.
    /// Whether the page is being shown translated, new text and all, until this is turned off or the page goes.
    @Published private(set) var isTranslated = false
    nonisolated static let previewSettingKey = "xenon.appearance.showTabPreviews"
    @Published private(set) var pagePreview: UIImage?
    /// Whether the web view has drawn a page. Until it has it is blank white, whatever the page or the
    /// appearance, so its pane shows `launchPicture` or the window's colour over it.
    @Published private(set) var hasDrawn = false
    /// The page as it was when the app was last left, which the pane shows from a cold start until the page is back.
    @Published private(set) var launchPicture: UIImage?
    /// How far down that page was scrolled.
    private var launchScroll = 0.0
    private var previewRequest: UUID?

    var onNavigation: ((BrowserTab, URL, String) -> Void)?
    /// A link asked for a tab of its own; the question it raised, if any, goes along.
    var onOpenWindow: ((URL, LinkPrompt?) -> Void)?
    /// Where a followed link goes; the store answers from Open Links in Apps.
    var linkVerdict: (URL) -> LinkVerdict = { _ in .stay }
    /// A site with no known app was taken by one.
    var onAppFound: ((URL) -> Void)?
    /// The question shown over the page: whether a link opens in another app.
    @Published var linkPrompt: LinkPrompt?
    /// A tapped link is still on its way, through redirects, to the page it ends on.
    private var followsTap = false
    /// The link this tab loaded again as its own, which iOS hands to no app.
    private var ownLoad: URL?
    /// The stored choices for a page's site; the store answers.
    var siteSettings: (URL?) -> SiteSettings = { _ in SiteSettings() }
    weak var downloads: DownloadStore?
    /// The saved Kagi login token, if there is one; the store answers.
    var kagiToken: () -> String? = { nil }
    /// Whether the reader has turned blocking off for the site at an address; the store answers.
    var isExcepted: (URL) -> Bool = { _ in false }
    /// The built-in rule list, and the maintained filter lists that block beside it.
    private var ruleList: WKContentRuleList?
    private var filters: [WKContentRuleList] = []
    private var filtersOn = true

    private var observations: [NSKeyValueObservation] = []
    private var privacyConfigured = false
    private var pendingURL: URL?

    init(
        id: UUID = UUID(),
        url: URL? = nil,
        title: String = BrowserTab.startTitle,
        isPrivate: Bool = false,
        group: UUID? = nil
    ) {
        self.id = id
        self.group = isPrivate ? nil : group
        self.url = url
        self.title = title
        self.isPrivate = isPrivate

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        configuration.preferences.isElementFullscreenEnabled = true
        // Off on iPhone unless asked for, and a video that may only play full screen never starts by itself.
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.upgradeKnownHostsToHTTPS = true
        self.webView = WKWebView(frame: .zero, configuration: configuration)

        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        webView.isFindInteractionEnabled = true
        observeWebView()

        pendingURL = url
    }

    deinit {
        observations.forEach { $0.invalidate() }
    }

    /// Show `picture` of this tab's page, scrolled to `top`, until the page has loaded again.
    func showAtLaunch(_ picture: UIImage, scrolledTo top: Double) {
        launchPicture = picture
        launchScroll = top
    }

    /// The pane's cover goes once the page has its elements and a frame or two to draw them in, scrolled to
    /// where the launch picture shows it; at once with `waiting` false, for a page that will not come.
    private func uncover(waiting: Bool) {
        guard !hasDrawn else { return }
        Task {
            if waiting {
                await drawn()
                let scroll = webView.scrollView
                let most = max(0, scroll.contentSize.height - scroll.bounds.height)
                if launchPicture != nil, launchScroll > 0, most > 0 {
                    scroll.contentOffset.y = min(launchScroll, most) - scroll.contentInset.top
                    await drawn()
                }
            }
            hasDrawn = true
            launchPicture = nil
        }
    }

    private func drawn() async {
        _ = try? await webView.callAsyncJavaScript("""
        await new Promise(done => {
          const drawn = () => {
            requestAnimationFrame(() => requestAnimationFrame(done));
            // A page that is not on the screen gets no frames.
            setTimeout(done, 300);
          };
          // A page held up by a slow script or a long stream has drawn what it has by now.
          setTimeout(done, 2000);
          document.readyState === "loading" ? addEventListener("DOMContentLoaded", drawn, { once: true }) : drawn();
        });
        """, contentWorld: .defaultClient)
    }

    func load(_ url: URL) {
        followsTap = false
        clearPagePreview()
        // The launch picture is of the page the tab was left on, and of no other.
        if Kagi.withoutToken(url) != self.url { launchPicture = nil }
        controls = .shown
        self.url = Kagi.withoutToken(url)
        faviconURL = nil
        lastError = nil
        guard privacyConfigured else {
            pendingURL = url
            return
        }
        pendingURL = nil
        // A private tab has no Kagi cookie of its own; the Session Link's token signs its searches in.
        let url = isPrivate ? Kagi.signedIn(url, token: kagiToken()) : url
        webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy))
    }

    /// The host as the address pill shows it.
    var displayHost: String? {
        guard let host = url?.host(percentEncoded: false) else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Keep a small image of the page as its pane shows it with this tab, in memory only. `shown` gets that
    /// image at full size, of a page still loading too, to stand in for the page as the tab overview opens.
    func capturePagePreview(shown: (@MainActor (UIImage?) -> Void)? = nil) {
        // The page hangs below its pane's status band, which shows the page's colour.
        let band = webView.frame.minY
        let pane = webView.bounds.inset(by: UIEdgeInsets(top: -band, left: 0, bottom: 0, right: 0))
        guard UserDefaults.standard.object(forKey: Self.previewSettingKey) as? Bool != false,
              let url = webView.url, url == self.url, webView.window != nil,
              shown != nil || !webView.isLoading, pane.width > 1, pane.height > 1 else {
            shown?(nil)
            return
        }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = pane
        let scale = max(1, webView.traitCollection.displayScale)
        let small = min(540 / scale, pane.width)
        configuration.snapshotWidth = shown == nil ? NSNumber(value: Double(small)) : nil
        configuration.afterScreenUpdates = false
        let request = UUID()
        previewRequest = request
        // The picture holds what a scrolled page draws above the web view. Below a bar of the page's own the
        // screen never shows that: the band there is this colour.
        let backdrop = bandColour
        let covered = pinsItsTop ? band : 0
        webView.takeSnapshot(with: configuration) { [weak self] snapshot, _ in
            guard let self, previewRequest == request, self.url == url, let snapshot else {
                shown?(nil)
                return
            }
            let image = snapshot.over(backdrop, band: covered * snapshot.size.width / pane.width)
            let card = CGSize(width: small, height: small * pane.height / pane.width)
            pagePreview = shown == nil ? image : image.preparingThumbnail(of: card) ?? image
            shown?(image)
        }
    }

    /// The colour of the status band above the page, which the tab's preview shows too.
    var bandColour: UIColor {
        func page(_ colour: UIColor) -> PageColour {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            colour.resolvedColor(with: webView.traitCollection).getRed(&red, green: &green, blue: &blue, alpha: nil)
            return PageColour(red: red, green: green, blue: blue)
        }
        // Left alone, WebKit reports the page's own background here.
        let band = PageColour.band(named: webView.themeColor.map(page),
                                   own: page(webView.underPageBackgroundColor ?? .systemBackground), dark: isDarkPage)
        return UIColor(red: band.red, green: band.green, blue: band.blue, alpha: 1)
    }

    func clearPagePreview() {
        previewRequest = nil
        pagePreview = nil
    }

    func reloadOrStop() {
        if webView.isLoading {
            webView.stopLoading()
        } else if webView.url != nil {
            webView.reload()
        } else if let url = url {
            load(url)
        }
    }

    nonisolated static let startTitle = "Start Page"
    nonisolated static let zoomSteps = [0.5, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2, 3]
    nonisolated static let zoomFoldedKey = "xenon.site.zoom.folded"
    nonisolated static let zoomOpenKey = "xenon.site.zoom.open"
    nonisolated static let darkPagesKey = "xenon.site.darkPages"
    nonisolated static let darkPagesChoices = ["Off", "On", "Match System"]
    nonisolated static let translateIntoKey = "xenon.features.translateInto"
    nonisolated static let privateDarkPagesKey = "xenon.private.darkPages"
    nonisolated static let cookiePopupsKey = "xenon.privacy.cookiePopups"

    /// A site's stored choice changed while this tab shows it.
    func siteSettingsChanged(from old: SiteSettings) {
        let new = siteSettings(url)
        if new.desktop != old.desktop {
            desktopRequest = nil
            webView.reload()
        }
        if new.zoom != old.zoom { applyZoom() }
        if new.darkPage != old.darkPage, (new.darkPage ?? isDarkPage) != isDarkPage { toggleDarkPage() }
    }

    /// The language pages are translated into: the stored choice, or the device's own.
    nonisolated static func translationTarget(_ stored: String) -> Locale.Language {
        stored.isEmpty ? Locale.current.language : Locale.Language(identifier: stored)
    }

    private func desktopSite(for page: URL?) -> Bool { desktopRequest ?? (siteSettings(page).desktop == true) }

    func toggleDesktopSite() {
        desktopRequest = !isDesktopSite
        webView.reload()
    }

    func findOnPage() {
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func toggleTranslation() {
        isTranslated.toggle()
        if !isTranslated { Task { _ = await run(PageTools.endTranslation) } }
    }

    func toggleReader() {
        Task {
            // The reader copies the page's text, so it copies the page's own words; a page shown translated
            // is translated again from there, and Show Original still has the words to put back.
            if isTranslated { _ = await run(PageTools.endTranslation) }
            isReader = await run(PageTools.reader) as? Bool ?? false
        }
    }

    /// Zooms the page through its viewport: a page at 125% is laid out four fifths as wide and shown at 1.25,
    /// so text wraps and `vh` still measures the screen. CSS `zoom` and `WKWebView.pageZoom` both leave a
    /// `100vh` page taller than the screen.
    private func applyZoom() {
        let zoom = zoom ?? siteSettings(url).zoom ?? defaultZoom
        Task { _ = await run("(\(Self.zoomScript))(\(zoom))") }
    }

    /// Rewrites `<meta name=viewport>` for the zoom and keeps it rewritten as the page loads or changes it.
    private static let zoomScript = """
    zoom => {
      const state = globalThis.xenonZoom ??= { pages: new Map() };
      state.zoom = zoom;
      const scaled = content => {
        const pairs = new Map(content.split(/[,;]/).map(pair => pair.split('=').map(part => part.trim().toLowerCase())));
        const times = (key, by) => pairs.has(key) && pairs.set(key, parseFloat(pairs.get(key)) * by);
        const width = pairs.get('width') ?? (pairs.has('initial-scale') ? 'device-width' : '980');
        if (width === 'device-width') {
          // With no width, WebKit lays the page out at the device's width over the initial scale.
          pairs.delete('width');
          pairs.set('initial-scale', (parseFloat(pairs.get('initial-scale')) || 1) * state.zoom);
        } else {
          pairs.set('width', width);
          times('width', 1 / state.zoom);
          times('initial-scale', state.zoom);
        }
        times('minimum-scale', state.zoom);
        times('maximum-scale', state.zoom);
        return [...pairs].filter(pair => pair[0]).map(pair => pair.join('=')).join(', ');
      };
      const apply = () => {
        const metas = [...document.querySelectorAll('meta[name=viewport]')];
        // ponytail: a page with no viewport of its own is zoomed once it has loaded, so it lays out twice.
        if (!metas.length && state.zoom !== 1 && document.head && document.readyState !== 'loading') {
          metas.push(document.head.appendChild(Object.assign(document.createElement('meta'), { name: 'viewport' })));
        }
        for (const meta of metas) {
          const page = state.pages.get(meta);
          // Anything but what was written here last is the page's own.
          const own = page && meta.content === page.written ? page.own : meta.content;
          const written = state.zoom === 1 ? own : scaled(own);
          state.pages.set(meta, { own, written });
          if (meta.content !== written) meta.content = written;
        }
      };
      apply();
      if (state.observer) return;
      state.observer = new MutationObserver(apply);
      const watch = node => {
        state.observer.disconnect();
        state.observer.observe(node, { subtree: true, childList: true, attributeFilter: ['content'] });
      };
      // The head is all that is watched once the page has one for good.
      if (document.readyState !== 'loading') return watch(document.head ?? document);
      watch(document);
      addEventListener('DOMContentLoaded', () => { apply(); watch(document.head ?? document); }, { once: true });
    }
    """

    func toggleDarkPage() {
        Task { isDarkPage = await run(Self.darkPageScript(onlyIfBright: false)) as? Bool ?? false }
    }

    /// Bright pages turn dark as they load where the site, private browsing or Website Settings says so.
    private func applyDarkPagesSetting() {
        let defaults = UserDefaults.standard
        let choice = defaults.string(forKey: Self.darkPagesKey) ?? Self.darkPagesChoices[0]
        let systemIsDark = webView.traitCollection.userInterfaceStyle == .dark
        let wanted = siteSettings(url).darkPage
            ?? (isPrivate && defaults.bool(forKey: Self.privateDarkPagesKey)
                || choice == Self.darkPagesChoices[1] || (choice == Self.darkPagesChoices[2] && systemIsDark))
        guard wanted, !isDarkPage else { return }
        Task { isDarkPage = await run(Self.darkPageScript(onlyIfBright: true)) as? Bool ?? false }
    }

    // ponytail: cookie popups are answered by pressing a button whose words decline, inside something
    // that names cookies or consent, for the first ten seconds of a page. Popups in a frame or with
    // other wording stay; a rule list per consent platform is the upgrade.
    private static let cookiePopupScript = """
    (() => {
      if (globalThis.__xenonCookies) return;
      globalThis.__xenonCookies = true;
      const decline = /^(reject|decline|deny|refuse|disagree|only (necessary|essential|required)|(necessary|essential|required)( cookies)? only|use (necessary|essential) cookies only|continue without (accepting|agreeing)|alle ablehnen|ablehnen|nur notwendige|tout refuser|refuser|continuer sans accepter|rechazar|rechazar todo|rifiuta|rifiuta tutto|weigeren|alles weigeren)( all| all cookies| cookies| optional cookies| non-essential cookies)?$/i;
      const banner = /cookie|consent|gdpr|privacy|cmp|onetrust|didomi|trustarc|usercentrics/i;
      const answer = () => {
        for (const button of document.querySelectorAll('button, [role=button], a, input[type=button]')) {
          const words = (button.innerText || button.value || '').trim();
          if (!words || words.length > 60 || !decline.test(words) || !button.getClientRects().length) continue;
          for (let box = button.parentElement; box && box !== document.body; box = box.parentElement) {
            if (banner.test(box.id + ' ' + box.className + ' ' + (box.getAttribute('aria-label') || ''))) {
              button.click();
              return true;
            }
          }
        }
        return false;
      };
      if (answer()) return;
      const watch = new MutationObserver(() => { if (answer()) watch.disconnect(); });
      watch.observe(document.documentElement, { childList: true, subtree: true });
      setTimeout(() => watch.disconnect(), 10000);
    })()
    """

    /// Shows the page's text translated, a batch at a time, and goes on to what the page adds, until cancelled.
    @available(iOS 18.0, *)
    func translate(with session: TranslationSession) async {
        do {
            while !Task.isCancelled {
                guard let texts = await run(PageTools.textsToTranslate) as? [[String]], !texts.isEmpty else {
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                var answers: [[String]] = []
                for try await answer in session.translate(batch: texts.map({
                    TranslationSession.Request(sourceText: $0[1], clientIdentifier: $0[0])
                })) {
                    answers.append([answer.clientIdentifier ?? "", answer.targetText])
                }
                _ = try? await webView.callAsyncJavaScript(
                    PageTools.putTranslations, arguments: ["answers": answers], contentWorld: .defaultClient)
            }
        } catch is CancellationError {
        } catch {
            lastError = error.localizedDescription
            if isTranslated { toggleTranslation() }
        }
    }

    // ponytail: the page is asked on load and at most five times a second while it scrolls, so a bar that
    // pins without a scroll goes unseen until the next one. A script that reports the change is the upgrade.
    /// Looks again at whether the page holds a bar at its top.
    func notePinnedTop() {
        pinIsStale = true
        guard pinCheck == nil else { return }
        pinCheck = Task {
            while pinIsStale {
                pinIsStale = false
                let pinned = await run(Self.pinnedTopScript) as? Bool ?? false
                if pinsItsTop != pinned { pinsItsTop = pinned }
                try? await Task.sleep(for: .milliseconds(200))
            }
            pinCheck = nil
        }
    }

    /// Whether a bar is fixed or sticky under the top edge of the page's window. Something pinned that fills
    /// the window, such as a backdrop, is no bar.
    private static let pinnedTopScript = """
    document.elementsFromPoint(innerWidth / 2, 1).some(hit => {
      for (let element = hit; element && element !== document.documentElement; element = element.parentElement) {
        if (['fixed', 'sticky'].includes(getComputedStyle(element).position)) {
          return element.getBoundingClientRect().height < innerHeight / 2;
        }
      }
      return false;
    })
    """

    /// Xenon's page tools run apart from the page's own scripts.
    private func run(_ script: String) async -> Any? {
        try? await webView.evaluateJavaScript(script, contentWorld: .defaultClient)
    }

    func goBack() {
        guard webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard webView.canGoForward else { return }
        webView.goForward()
    }

    /// Put this tab's rule lists on its web view for a page at `page`. The built-in list carries the reader's
    /// exceptions in itself. A filter list is compiled once for every site, so the lists come off for a site
    /// that is an exception.
    private func attachRuleLists(for page: URL?) {
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        if let ruleList { controller.add(ruleList) }
        filtersOn = page.map(isExcepted) != true
        if filtersOn { filters.forEach(controller.add) }
    }

    func configurePrivacy(
        ruleList: WKContentRuleList?,
        filters: [WKContentRuleList],
        blockScripts: Bool,
        fingerprintProtection: Bool,
        sendGlobalPrivacyControl: Bool,
        sendDoNotTrack: Bool
    ) {
        let controller = webView.configuration.userContentController
        self.ruleList = ruleList
        self.filters = filters
        attachRuleLists(for: pendingURL ?? webView.url ?? url)
        controller.removeAllUserScripts()
        if fingerprintProtection || sendGlobalPrivacyControl || sendDoNotTrack {
            controller.addUserScript(
                WKUserScript(
                    source: Self.privacyScript(
                        fingerprintProtection: fingerprintProtection,
                        sendGlobalPrivacyControl: sendGlobalPrivacyControl,
                        sendDoNotTrack: sendDoNotTrack
                    ),
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: false
                )
            )
        }
        webView.configuration.defaultWebpagePreferences.allowsContentJavaScript = !blockScripts
        privacyConfigured = true
        if let pendingURL {
            load(pendingURL)
        }
    }

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                        ?? webView.url?.host
                        ?? BrowserTab.startTitle
                }
            },
            webView.observe(\.url, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in
                    // A login token never reaches the address field, the share sheet or a saved session.
                    self?.url = webView.url.map(Kagi.withoutToken)
                }
            },
            // The band above the page is redrawn when the colour the page names for browser chrome changes.
            webView.observe(\.themeColor) { [weak self] _, _ in
                Task { @MainActor in self?.objectWillChange.send() }
            },
            webView.observe(\.underPageBackgroundColor) { [weak self] _, _ in
                Task { @MainActor in self?.objectWillChange.send() }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in self?.canGoForward = webView.canGoForward }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in self?.estimatedProgress = webView.estimatedProgress }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] webView, _ in
                Task { @MainActor in self?.isLoading = webView.isLoading }
            }
        ]
    }

    // ponytail: a dark page is the page inverted, with its pictures inverted back. It lasts until the
    // next navigation; remember it per site if that is wanted.
    private static func darkPageScript(onlyIfBright: Bool) -> String { """
    (() => {
      const shown = globalThis.__xenonDark;
      if (shown) {
        document.adoptedStyleSheets = document.adoptedStyleSheets.filter(sheet => sheet !== shown);
        globalThis.__xenonDark = null;
        return false;
      }
      if (\(onlyIfBright)) {
        // A page with a dark background of its own is left alone; no background at all reads as white.
        const paint = [document.body, document.documentElement].map(e => getComputedStyle(e).backgroundColor)
          .map(c => c.match(/[\\d.]+/g).map(Number)).find(c => c.length < 4 || c[3] > 0) || [255, 255, 255];
        if (0.299 * paint[0] + 0.587 * paint[1] + 0.114 * paint[2] < 128) return false;
      }
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(`html{filter:invert(1) hue-rotate(180deg);background:#fff}
        img,video,picture,canvas,iframe{filter:invert(1) hue-rotate(180deg)}`);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      globalThis.__xenonDark = sheet;
      return true;
    })()
    """ }

    private static func privacyScript(
        fingerprintProtection: Bool,
        sendGlobalPrivacyControl: Bool,
        sendDoNotTrack: Bool
    ) -> String {
        """
    (() => {
      const define = (object, key, getter) => {
        try { Object.defineProperty(object, key, { get: getter, configurable: true }); } catch (_) {}
      };
      if (\(fingerprintProtection ? "true" : "false")) {
        define(Navigator.prototype, 'hardwareConcurrency', () => 4);
        define(Navigator.prototype, 'deviceMemory', () => 4);
        define(Navigator.prototype, 'webdriver', () => undefined);
        const original = HTMLCanvasElement.prototype.toDataURL;
        HTMLCanvasElement.prototype.toDataURL = function(...args) {
          try {
            const context = this.getContext('2d');
            if (context && this.width && this.height) {
              const pixel = context.getImageData(0, 0, 1, 1);
            const originalPixel = new Uint8ClampedArray(pixel.data);
            pixel.data[0] ^= 1;
            context.putImageData(pixel, 0, 0);
            const result = original.apply(this, args);
            pixel.data.set(originalPixel);
            context.putImageData(pixel, 0, 0);
            return result;
          }
        } catch (_) {}
        return original.apply(this, args);
        };
      }
      if (\(sendGlobalPrivacyControl ? "true" : "false")) {
        define(Navigator.prototype, 'globalPrivacyControl', () => true);
      }
      if (\(sendDoNotTrack ? "true" : "false")) {
        define(Navigator.prototype, 'doNotTrack', () => '1');
      }
    })();
    """
    }
}

extension BrowserTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        clearPagePreview()
        uncover(waiting: true)
        followsTap = false
        if linkPrompt?.concerns(webView.url) == false { linkPrompt = nil }
        controls = .shown
        isReader = false
        isTranslated = false
        isDarkPage = false
        pinsItsTop = false
        applyZoom()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lastError = nil
        guard let url = webView.url else { return }
        let resolvedTitle = webView.title?.nilIfEmpty ?? url.host ?? url.absoluteString
        onNavigation?(self, url, resolvedTitle)
        applyDarkPagesSetting()
        notePinnedTop()
        if UserDefaults.standard.bool(forKey: Self.cookiePopupsKey) { Task { _ = await run(Self.cookiePopupScript) } }
        capturePagePreview()
        Task {
            // The icon a site offers for a home screen, and the one it shows in a tab.
            let script = """
            [document.querySelector('link[rel~=apple-touch-icon][href]'),
             Array.from(document.querySelectorAll('link[rel~=icon][href]')).pop()].map(link => link ? link.href : '')
            """
            let links = ((try? await webView.evaluateJavaScript(script)) as? [String] ?? []).map { link in
                URL(string: link).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            }
            let large = links.first ?? nil, small = links.last ?? nil
            if let small { faviconURL = small }
            // A visit keeps the site's icon for the start page and the suggestions, the largest it can
            // find. A private one keeps nothing.
            guard !isPrivate, let site = AddressSuggestions.site(of: url),
                  SiteIcons.kept(for: site) == nil else { return }
            for icon in [large, IconTile.siteIcon(host: url.host), small].compactMap({ $0 }) {
                if await SiteIcons.keep(from: icon, for: site) != nil { break }
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        // A link that became a download interrupts its page load (WebKit error 102); the page stays.
        let error = error as NSError
        guard error.code != NSURLErrorCancelled, !(error.domain == "WebKitErrorDomain" && error.code == 102)
        else { return }
        lastError = error.localizedDescription
        uncover(waiting: false)
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: any Error
    ) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        lastError = error.localizedDescription
        uncover(waiting: false)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        let page = navigationAction.targetFrame?.isMainFrame == false ? webView.url : navigationAction.request.url
        preferences.preferredContentMode = desktopSite(for: page) ? .desktop : .recommended
        guard let url = navigationAction.request.url else {
            return (.cancel, preferences)
        }
        let scheme = url.scheme?.lowercased() ?? ""
        guard ["http", "https", "about", "data", "blob"].contains(scheme) else {
            linkPrompt = await route(url).prompt
            return (.cancel, preferences)
        }
        if navigationAction.targetFrame?.isMainFrame == true, scheme.hasPrefix("http") {
            if isExcepted(url) == filtersOn { attachRuleLists(for: url) }
            switch navigationAction.navigationType {
            case .linkActivated: followsTap = true
            case .other: break // a redirect of the tap, or a load Xenon started
            default: followsTap = false
            }
            // iOS hands a tapped link to another site's app when one claims it, without asking. A load
            // Xenon starts itself is never handed over, so a link that stays is loaded again as one.
            // ponytail: the second load drops the tap's user-gesture state, and a script that follows a
            // tap on its own is not seen as a link; WebKit's switch for both is private API.
            if url == ownLoad {
                ownLoad = nil
            } else if followsTap, !navigationAction.shouldPerformDownload, url.host != webView.url?.host {
                let (handed, prompt) = await route(url)
                if !handed {
                    linkPrompt = prompt
                    ownLoad = url
                    webView.load(navigationAction.request)
                }
                return (.cancel, preferences)
            }
        }
        return (navigationAction.shouldPerformDownload ? .download : .allow, preferences)
    }

    /// Sends a followed link to another app when Open Links in Apps says so. One that stays may
    /// come back with the question to show over its page.
    private func route(_ url: URL) async -> (handed: Bool, prompt: LinkPrompt?) {
        switch linkVerdict(url) {
        case .stay:
            return (false, nil)
        case .ask(let prompt):
            return (false, prompt)
        case .open(let app):
            guard await LinkApp.hand(url, to: app) else { return (false, nil) }
            if app == nil { onAppFound?(url) }
            return (true, nil)
        }
    }
}

extension BrowserTab {
    /// What WebKit cannot show, and what a server marks as an attachment, is downloaded.
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        return !navigationResponse.canShowMIMEType || disposition.hasPrefix("attachment") ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        downloads?.track(download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        downloads?.track(download)
    }
}

extension BrowserTab: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            let sameSite = url.host == webView.url?.host
            Task {
                let (handed, prompt) = sameSite ? (false, nil) : await route(url)
                if !handed { onOpenWindow?(url, prompt) }
            }
        }
        return nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension UIImage {
    /// The image drawn over `colour`, which shows wherever the image is clear and across its top `band`.
    func over(_ colour: UIColor, band: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            colour.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            draw(at: .zero)
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: band))
        }
    }
}
