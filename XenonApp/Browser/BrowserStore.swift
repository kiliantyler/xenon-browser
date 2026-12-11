import Combine
import Foundation
import LocalAuthentication
import UIKit
import XenonCore
import WebKit

@MainActor
final class BrowserStore: ObservableObject {
    @Published private(set) var tabs: [BrowserTab] = []
    /// The tab in front. None when the last tab of the page that was up has been closed: the overview is up then.
    @Published var selectedTabID: UUID? {
        didSet { if selectedTabID == nil { splitTabID = nil } }
    }
    @Published var splitTabID: UUID?
    @Published var preferences: BrowserPreferences {
        didSet {
            persist(preferences, key: Keys.preferences)
            schedulePrivacyUpdate()
        }
    }
    @Published private(set) var bookmarks: [Bookmark]
    @Published private(set) var shortcuts: [QuickLink]
    @Published private(set) var history: [HistoryEntry]
    @Published private(set) var readingList: [Bookmark]
    @Published private(set) var recentlyClosed: [Bookmark]
    @Published private(set) var groups: [TabGroup]
    /// The tab group the overview and new regular tabs use; `nil` is the ungrouped set.
    @Published private(set) var currentGroup: UUID?
    @Published private(set) var shieldExceptions: Set<String>
    @Published private(set) var privacyError: String?
    /// What was searched for from regular tabs, newest first.
    @Published private(set) var pastSearches: [String]
    /// Per-site choices, by host without its "www.".
    @Published private(set) var siteSettings: [String: SiteSettings]
    /// Whether a locked private side has been opened since the app last left the screen.
    @Published var privateUnlocked = false
    /// The login token of the saved Kagi Session Link. Private tabs sign in to Kagi with it.
    @Published private(set) var kagiToken = KagiSession.token
    /// The answers behind Open Links in Apps.
    @Published var linkRules: LinkRules { didSet { persist(linkRules, key: Keys.links) } }
    /// The version of Xenon that is running.
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    /// Whether what changed in the running version is still on offer: from the first launch after an update
    /// until the notes are opened or the offer is closed.
    @Published var owesNotes: Bool { didSet { UserDefaults.standard.set(owesNotes, forKey: Keys.owesNotes) } }
    /// The catalog apps iOS reports installed.
    @Published private(set) var installedApps: Set<String> = []
    let downloads = DownloadStore()

    static let privateLockKey = "xenon.private.lock"
    static let privateBlockingKey = "xenon.private.block"

    private var privacyUpdateTask: Task<Void, Never>?
    private var currentRuleList: WKContentRuleList?
    /// The maintained filter lists as compiled, which block beside the built-in rules.
    private var filters: [FilterLists.Source: [WKContentRuleList]] = [:]
    private var filterTask: Task<Void, Never>?

    var selectedTab: BrowserTab? {
        guard let selectedTabID else { return nil }
        return tabs.first { $0.id == selectedTabID } ?? tabs.first
    }

    var splitTab: BrowserTab? {
        guard let splitTabID else { return nil }
        return tabs.first { $0.id == splitTabID }
    }

    init() {
        preferences = Self.read(BrowserPreferences.self, key: Keys.preferences) ?? BrowserPreferences()
        bookmarks = Self.read([Bookmark].self, key: Keys.bookmarks) ?? []
        // A first launch starts with Xenon's own site as a favorite, under the site's icon from the app itself
        // so that it shows before the site was ever asked. Favorites that were ever kept, even none of them,
        // are left as they are, so one that was removed stays gone.
        shortcuts = UserDefaults.standard.object(forKey: Keys.shortcuts) == nil
            ? [QuickLink(title: "Xenon", address: "https://xenonbrowser.com",
                         icon: UIImage(named: "AppIconPreview")?.pngData().map(QuickLink.Icon.picture))]
            : Self.read([QuickLink].self, key: Keys.shortcuts) ?? []
        history = Self.read([HistoryEntry].self, key: Keys.history) ?? []
        shieldExceptions = Set(Self.read([String].self, key: Keys.shieldExceptions) ?? [])
        readingList = Self.read([Bookmark].self, key: Keys.readingList) ?? []
        recentlyClosed = Self.read([Bookmark].self, key: Keys.recentlyClosed) ?? []
        groups = Self.read([TabGroup].self, key: Keys.groups) ?? []
        pastSearches = Self.read([String].self, key: Keys.searches) ?? []
        siteSettings = Self.read([String: SiteSettings].self, key: Keys.sites) ?? [:]
        linkRules = Self.read(LinkRules.self, key: Keys.links) ?? LinkRules()
        // Nothing is kept before the first launch ends, so anything kept at all means Xenon ran before.
        let defaults = UserDefaults.standard
        let kept = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        if ReleaseNotes.owed(running: Self.version, last: defaults.string(forKey: Keys.version),
                             usedBefore: kept?.isEmpty == false) {
            defaults.set(true, forKey: Keys.owesNotes)
        }
        defaults.set(Self.version, forKey: Keys.version)
        owesNotes = defaults.bool(forKey: Keys.owesNotes)

        let session = Self.read([SavedTab].self, key: Keys.session) ?? []
        let restored = session.prefix(20).map { saved in
            makeTab(url: saved.url, title: saved.title, isPrivate: false,
                    group: groups.contains { $0.id == saved.group } ? saved.group : nil,
                    prefersBundled: true)
        }
        tabs = restored.isEmpty ? [makeTab()] : restored
        let front = zip(session, restored).first { $0.0.selected == true }?.1 ?? tabs.first
        selectedTabID = front?.id
        currentGroup = front?.group
        if let picture = Self.read(LaunchPicture.self, key: Keys.launchPicture), let front, front.url == picture.url,
           let image = UIImage(contentsOfFile: Self.launchPictureFile.path) {
            front.showAtLaunch(image, scrolledTo: picture.top)
        }
        filterTask = Task {
            // The filter lists compiled on an earlier launch are at hand at once, and the first pages load
            // with them. Compiling them the first time takes seconds, which no page waits for.
            await loadFilters(compiling: false)
            schedulePrivacyUpdate()
            await loadFilters(compiling: true)
        }
        refreshFilters()
    }

    /// Fetch newer filter lists if a day has passed, after whatever is compiling now. The app asks each time
    /// it comes to the front, since it can stay open for days.
    func refreshFilters() {
        filterTask = Task { [filterTask] in
            await filterTask?.value
            if await FilterLists.refresh() { await loadFilters(compiling: true) }
        }
    }

    /// Put the filter lists on every tab that has its rules.
    private func loadFilters(compiling: Bool) async {
        var changed = false
        for source in FilterLists.Source.allCases where compiling || filters[source] == nil {
            let lists = await FilterLists.lists(source, compiling: compiling)
            changed = changed || lists != filters[source] ?? []
            filters[source] = lists
        }
        guard changed, let currentRuleList else { return }
        for tab in tabs { configure(tab, ruleList: currentRuleList, preferences: preferences) }
    }

    deinit {
        privacyUpdateTask?.cancel()
    }

    @discardableResult
    func newTab(isPrivate: Bool = false, select: Bool = true, url: URL? = nil) -> BrowserTab {
        let tab = makeTab(url: url, isPrivate: isPrivate, group: currentGroup)
        tabs.append(tab)
        if select {
            selectedTabID = tab.id
            tab.wantsAddressFocus = url == nil
        }
        persistSession()
        if currentRuleList == nil { schedulePrivacyUpdate() }
        return tab
    }

    /// A new tab on `set`'s page of the tab overview, whichever page the selected tab is on.
    func newTab(in set: TabSet) {
        if !set.isPrivate { currentGroup = set.group }
        newTab(isPrivate: set.isPrivate)
    }

    func select(_ tab: BrowserTab) {
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        if splitTabID == tab.id { splitTabID = selectedTabID }
        selectedTabID = tab.id
        if !tab.isPrivate { currentGroup = tab.group }
    }

    /// The tabs `tab` shares its overview page and swipe order with, itself included.
    func siblings(of tab: BrowserTab) -> [BrowserTab] { tabs.filter { $0.set == tab.set } }

    func tabs(inGroup group: UUID?) -> [BrowserTab] { tabs.filter { !$0.isPrivate && $0.group == group } }

    /// The tabs a tab view lists: one side at a time, and none of the private side while it is locked, so
    /// their titles reach neither the screen nor VoiceOver.
    func listedTabs(private showsPrivate: Bool) -> [BrowserTab] {
        guard showsPrivate else { return tabs(inGroup: currentGroup) }
        return privateIsLocked ? [] : tabs.filter(\.isPrivate)
    }

    func newGroup(named name: String) {
        let group = TabGroup(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !group.name.isEmpty else { return }
        groups.append(group)
        persist(groups, key: Keys.groups)
        // A new group starts with a start page.
        currentGroup = group.id
        newTab().wantsAddressFocus = false
    }

    /// Switch the overview to a group. One with no tabs has none in front.
    func show(group: UUID?) {
        currentGroup = group
        if let tab = tabs(inGroup: group).first { select(tab) } else { selectedTabID = nil }
    }

    func deleteGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        persist(groups, key: Keys.groups)
        let members = Set(tabs(inGroup: id).map(\.id))
        tabs.removeAll { members.contains($0.id) }
        if splitTabID.map(members.contains) == true { splitTabID = nil }
        if currentGroup == id || selectedTabID.map(members.contains) == true { show(group: nil) }
        persistSession()
    }

    func move(_ ids: Set<UUID>, toGroup group: UUID?) {
        for tab in tabs where ids.contains(tab.id) && !tab.isPrivate { tab.group = group }
        objectWillChange.send()
        // The overview stays on its group, which the move may have emptied.
        if selectedTab?.isPrivate == false, selectedTab?.group != currentGroup { show(group: currentGroup) }
        persistSession()
    }

    func close(_ ids: Set<UUID>) {
        tabs.filter { ids.contains($0.id) }.forEach(close)
    }

    func reopen(_ closed: Bookmark, in tab: BrowserTab) {
        recentlyClosed.removeAll { $0.id == closed.id }
        persist(recentlyClosed, key: Keys.recentlyClosed)
        tab.load(closed.url, prefersBundled: true)
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let wasSelected = selectedTabID == tab.id
        let successor = TabSet.successor(closing: index, in: tabs.map(\.set)).map { tabs[$0] }
        if !tab.isPrivate, let url = tab.url {
            recentlyClosed.insert(Bookmark(title: tab.title, url: url), at: 0)
            recentlyClosed = Array(recentlyClosed.prefix(10))
            persist(recentlyClosed, key: Keys.recentlyClosed)
        }
        tabs.remove(at: index)
        if splitTabID == tab.id { splitTabID = nil }

        if let successor {
            if wasSelected { selectedTabID = successor.id }
        } else if wasSelected {
            // The last private tab hands over to a regular one. The last tab of a group, or of the window, hands
            // over to none: no tab is opened that nobody asked for.
            let next = tab.isPrivate && !tabs.isEmpty ? tabs[min(index, tabs.count - 1)] : nil
            selectedTabID = next?.id
            if let next { currentGroup = next.group }
        }
        if splitTabID == selectedTabID { splitTabID = nil }
        persistSession()
    }

    func isFavorite(_ url: URL) -> Bool { shortcuts.contains { $0.address == url.absoluteString } }

    func toggleFavorite(for tab: BrowserTab) {
        if let url = tab.url { toggleFavorite(tab.title, url) }
    }

    func toggleFavorite(_ title: String, _ url: URL) {
        if isFavorite(url) {
            shortcuts.removeAll { $0.address == url.absoluteString }
            persist(shortcuts, key: Keys.shortcuts)
        } else {
            addShortcut(name: title, address: url.absoluteString)
        }
    }

    /// Keeps a favorite: where it stands, or last when it is new.
    func keepShortcut(_ shortcut: QuickLink) {
        if let place = shortcuts.firstIndex(where: { $0.id == shortcut.id }) {
            shortcuts[place] = shortcut
        } else {
            shortcuts.append(shortcut)
        }
        persist(shortcuts, key: Keys.shortcuts)
    }

    /// Pages a new favorite can be filled in from, under the heading each comes from: what is open, the sites
    /// visited most, then bookmarks. A page is offered once, leaving out pages already in Favorites.
    func favoriteOffers(in tab: BrowserTab) -> [FavoriteOffers] {
        var taken = Set(shortcuts.compactMap { AddressResolver.resolve($0.address).map(normalizedURL) })
        func fresh(_ title: String, _ pages: [Bookmark]) -> FavoriteOffers {
            FavoriteOffers(title: title, pages: pages.filter { taken.insert(normalizedURL($0.url)).inserted })
        }
        let open = suggestedTabs(in: tab).compactMap { tab in tab.url.map { Bookmark(title: tab.title, url: $0) } }
        let most = AddressSuggestions.mostVisited(suggestedActivity(in: tab).visits, limit: 8)
            .map { Bookmark(title: $0.name, url: $0.url) }
        let offers = [fresh("Open Tabs", open), fresh("Visited Most", most),
                      fresh("Bookmarks", Array(bookmarks.prefix(20)))]
        return offers.filter { !$0.pages.isEmpty }
    }

    func removeShortcut(_ shortcut: QuickLink) {
        shortcuts.removeAll { $0.id == shortcut.id }
        persist(shortcuts, key: Keys.shortcuts)
    }

    func isInReadingList(_ url: URL) -> Bool {
        readingList.contains { normalizedURL($0.url) == normalizedURL(url) }
    }

    func toggleReadingList(for tab: BrowserTab) {
        guard let url = tab.url else { return }
        if isInReadingList(url) {
            readingList.removeAll { normalizedURL($0.url) == normalizedURL(url) }
        } else {
            readingList.insert(Bookmark(title: tab.title, url: url), at: 0)
        }
        persist(readingList, key: Keys.readingList)
    }

    func deleteReadingList(at offsets: IndexSet) {
        for offset in offsets.sorted(by: >) where readingList.indices.contains(offset) {
            readingList.remove(at: offset)
        }
        persist(readingList, key: Keys.readingList)
    }

    func addShortcut(name: String, address: String) {
        keepShortcut(QuickLink(title: name, address: address))
    }

    /// The sites a typed start points at: the user's own, then well-known ones. The address field fills in the
    /// first, and its suggestions list them.
    func sites(for typed: String, in tab: BrowserTab, limit: Int) -> [SiteSuggestion] {
        let saved = bookmarks.map(\.url) + shortcuts.compactMap { AddressResolver.resolve($0.address) }
        return AddressSuggestions.sites(typed, visited: suggestedActivity(in: tab).visits, saved: saved, limit: limit)
    }

    /// Regular activity is never suggested to a private tab. Bookmarks and favorites are explicitly saved.
    func suggestedActivity(in tab: BrowserTab) -> (visits: [HistoryEntry], closed: [Bookmark], searches: [String]) {
        tab.isPrivate ? ([], [], []) : (history, recentlyClosed, pastSearches)
    }

    func suggestedTabs(in tab: BrowserTab) -> [BrowserTab] {
        tabs.filter { $0.id != tab.id && $0.isPrivate == tab.isPrivate && $0.url != nil && !isLocked($0) }
    }

    func navigate(_ input: String, in tab: BrowserTab) {
        let resolver = BrowserAddressResolver(searchEngine: preferences.searchEngine)
        guard let resolved = resolver.resolveDetailed(input) else { return }
        if case .search(let query, _) = resolved.kind { rememberSearch(query, in: tab) }
        tab.load(resolved.url, prefersBundled: true, addressInput: input)
    }

    func search(_ input: String, in tab: BrowserTab) {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let url = preferences.searchEngine.searchURL(for: query) else { return }
        rememberSearch(query, in: tab)
        tab.load(url, addressInput: query)
    }

    private func rememberSearch(_ query: String, in tab: BrowserTab) {
        guard !tab.isPrivate else { return }
        pastSearches.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        pastSearches = Array(([query] + pastSearches).prefix(30))
        persist(pastSearches, key: Keys.searches)
    }

    func removePastSearch(_ query: String) {
        pastSearches.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        persist(pastSearches, key: Keys.searches)
    }

    /// Opens what changed in the running version offline-first from the bundled changelog when present,
    /// settling the offer: in `tab` when taken up on that tab's start page, which in a split view need not be
    /// the tab in front. Kept separate from `open(_:)` so incoming system links always load directly from the site.
    func showReleaseNotes(in tab: BrowserTab? = nil) {
        owesNotes = false
        let page = ReleaseNotes.page(Self.version)
        let target: BrowserTab
        let source: String
        if let tab {
            target = tab
            source = "explicitTab"
        } else if let selected = selectedTab, selected.url == nil, !selected.isPrivate {
            target = selected
            source = "reusedStartTab"
        } else {
            target = newTab()
            source = "newTab"
        }
        let privacy = preferences.privacy
        let darkChoice = UserDefaults.standard.string(forKey: BrowserTab.darkPagesKey) ?? "Off"
        let clearCameraFolded = UserDefaults.standard.object(forKey: ToolbarOptions.clearCameraKey) as? Bool
            ?? ToolbarOptions.clearCameraFoldedDefault
        let clearCameraOpen = UserDefaults.standard.object(forKey: ToolbarOptions.clearCameraOpenKey) as? Bool
            ?? ToolbarOptions.clearCameraOpenDefault
        DiagnosticLog.record("showReleaseNotes source=\(source) tab[\(target.shortID)] tabs=\(tabs.count) split=\(splitTabID != nil) shields=\(privacy.shieldLevel.rawValue) blockScripts=\(privacy.blockScripts) darkPages=\(darkChoice) clearCamera=\(clearCameraFolded)/\(clearCameraOpen) excepted=\(isExcepted("xenonbrowser.com")) siteSettings=\(site(for: page))")
        target.wantsAddressFocus = false
        target.load(page, prefersBundled: true)
    }

    /// A web link handed to Xenon by the system opens in a regular tab, in place of an empty start page.
    func open(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        if let tab = selectedTab, tab.url == nil, !tab.isPrivate {
            tab.wantsAddressFocus = false
            tab.load(url)
        } else {
            newTab(url: url)
        }
    }

    func site(for url: URL?) -> SiteSettings {
        normalizedHost(url?.host).flatMap { siteSettings[$0] } ?? SiteSettings()
    }

    /// Change a site's settings and bring its open tabs in line. A site back on the defaults is forgotten.
    func updateSite(for url: URL?, _ change: (inout SiteSettings) -> Void) {
        guard let host = normalizedHost(url?.host) else { return }
        var settings = siteSettings[host] ?? SiteSettings()
        let before = settings
        change(&settings)
        siteSettings[host] = settings == SiteSettings() ? nil : settings
        persist(siteSettings, key: Keys.sites)
        for tab in tabs where normalizedHost(tab.url?.host) == host { tab.siteSettingsChanged(from: before) }
    }

    /// Keeps the token of a pasted Session Link; `false` when the paste holds none. `nil` forgets it.
    @discardableResult
    func setKagiSession(_ pasted: String?) -> Bool {
        let token = pasted.flatMap(Kagi.token(from:))
        guard pasted == nil || token != nil else { return false }
        KagiSession.token = token
        kagiToken = token
        return true
    }

    /// Apps come and go while Xenon is away.
    func findInstalledApps() { installedApps = LinkApp.installed() }

    /// Opens the link a tab asked about, and with `always` every later link like it. False when
    /// no app took it.
    func open(_ prompt: LinkPrompt, in app: LinkApp?, always: Bool) async -> Bool {
        guard await LinkApp.hand(prompt.url, to: app) else { return false }
        if always { linkRules.remember(opens: true, in: app, for: prompt) }
        return true
    }

    func forgetSite(_ host: String) {
        updateSite(for: URL(string: "https://\(host)/")) { $0 = SiteSettings() }
    }

    /// Adds the bookmarks that are not saved yet and returns how many that was.
    @discardableResult
    func importBookmarks(_ imported: [Bookmark]) -> Int {
        var known = Set(bookmarks.map { normalizedURL($0.url) })
        let new = imported.filter { known.insert(normalizedURL($0.url)).inserted }
        bookmarks.append(contentsOf: new)
        persist(bookmarks, key: Keys.bookmarks)
        return new.count
    }

    /// Ask for the device owner before showing private tabs. A device with no way to ask opens them.
    /// Private tabs stay behind the lock until the device's owner is confirmed. The setting's switch
    /// publishes `privateUnlocked`, so views reading this follow it.
    var privateIsLocked: Bool {
        !privateUnlocked && UserDefaults.standard.bool(forKey: Self.privateLockKey)
    }

    /// Whether `tab` is a private tab whose page and title stay out of sight until the owner is confirmed.
    func isLocked(_ tab: BrowserTab) -> Bool { tab.isPrivate && privateIsLocked }

    func unlockPrivate() async {
        if await confirmOwner("Show your private tabs") { privateUnlocked = true }
    }

    /// Whether the device's owner is at the device. A device with no way to ask answers yes.
    func confirmOwner(_ reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }

    func toggleSplitView() {
        if splitTabID != nil {
            splitTabID = nil
            return
        }
        if let alternative = tabs.first(where: { $0.id != selectedTabID }) {
            splitTabID = alternative.id
        } else {
            splitTabID = newTab(select: false).id
        }
    }

    func openInSplitView(_ tab: BrowserTab) {
        guard selectedTab != nil else { return select(tab) }
        if tab.id == selectedTabID {
            splitTabID = newTab(select: false).id
        } else {
            splitTabID = tab.id
        }
    }

    func shieldsAreEnabled(for url: URL?) -> Bool {
        guard preferences.privacy.shieldLevel != .off else { return false }
        guard let host = normalizedHost(url?.host) else { return true }
        return !isExcepted(host)
    }

    func toggleShields(for tab: BrowserTab) {
        guard let host = normalizedHost(tab.url?.host) else { return }
        if shieldExceptions.contains(host) {
            shieldExceptions.remove(host)
        } else {
            shieldExceptions.insert(host)
        }
        persist(Array(shieldExceptions).sorted(), key: Keys.shieldExceptions)
        tab.webView.stopLoading()
        schedulePrivacyUpdate(reload: tab)
    }

    func refreshPrivacy() {
        schedulePrivacyUpdate(reload: selectedTab)
    }

    func isBookmarked(_ url: URL) -> Bool {
        bookmarks.contains { normalizedURL($0.url) == normalizedURL(url) }
    }

    func toggleBookmark(for tab: BrowserTab) {
        guard let url = tab.url else { return }
        if let index = bookmarks.firstIndex(where: { normalizedURL($0.url) == normalizedURL(url) }) {
            bookmarks.remove(at: index)
        } else {
            bookmarks.insert(Bookmark(title: tab.title, url: url), at: 0)
        }
        persist(bookmarks, key: Keys.bookmarks)
    }

    func deleteBookmarks(at offsets: IndexSet) {
        for offset in offsets.sorted(by: >) where bookmarks.indices.contains(offset) {
            bookmarks.remove(at: offset)
        }
        persist(bookmarks, key: Keys.bookmarks)
    }

    func deleteHistory(at offsets: IndexSet) {
        for offset in offsets.sorted(by: >) where history.indices.contains(offset) {
            history.remove(at: offset)
        }
        persist(history, key: Keys.history)
    }

    /// Keep, for the next cold start, which tab is in front and a picture of its page to show until that page
    /// has loaded again. A private tab leaves none, and neither does a tab with Tab Previews off.
    func noteLeaving() {
        persistSession()
        forgetLaunchPicture()
        guard let tab = selectedTab, !tab.isPrivate, let url = tab.url else { return }
        let scroll = tab.webView.scrollView
        let top = scroll.contentOffset.y + scroll.contentInset.top
        tab.capturePagePreview { [weak self] image in
            guard let data = image?.jpegData(compressionQuality: 0.8),
                  (try? data.write(to: Self.launchPictureFile,
                                   options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
            else { return }
            self?.persist(LaunchPicture(url: url, top: top), key: Keys.launchPicture)
        }
    }

    private func forgetLaunchPicture() {
        UserDefaults.standard.removeObject(forKey: Keys.launchPicture)
        try? FileManager.default.removeItem(at: Self.launchPictureFile)
    }

    private static let launchPictureFile = URL.cachesDirectory.appending(path: "LaunchPicture.jpg")

    private struct LaunchPicture: Codable {
        let url: URL
        let top: Double
    }

    func clearHistory() {
        forgetLaunchPicture()
        history.removeAll()
        persist(history, key: Keys.history)
        pastSearches.removeAll()
        persist(pastSearches, key: Keys.searches)
        SiteIcons.clear()
    }

    func clearWebsiteData() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { continuation in
            store.removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    private func makeTab(
        url: URL? = nil,
        title: String = BrowserTab.startTitle,
        isPrivate: Bool = false,
        group: UUID? = nil,
        prefersBundled: Bool = false
    ) -> BrowserTab {
        let tab = BrowserTab(url: url, title: title, isPrivate: isPrivate, group: group,
                             prefersBundled: prefersBundled)
        tab.onNavigation = { [weak self] tab, url, title in
            self?.recordNavigation(tab: tab, url: url, title: title)
        }
        tab.onOpenWindow = { [weak self] url, prompt in
            self?.newTab(isPrivate: isPrivate, url: url).linkPrompt = prompt
        }
        tab.linkVerdict = { [weak self] url in
            guard let self else { return .stay }
            return linkRules.verdict(for: url, catalog: LinkApp.catalog, installed: installedApps)
        }
        tab.onAppFound = { [weak self] url in
            // With other links allowed, a site whose app took a link is listed so it can be turned off.
            guard !isPrivate, url.scheme?.hasPrefix("http") == true, let host = self?.normalizedHost(url.host)
            else { return }
            self?.linkRules.sites[host] = LinkRule(opens: true)
        }
        tab.siteSettings = { [weak self] url in self?.site(for: url) ?? SiteSettings() }
        tab.downloads = downloads
        tab.kagiToken = { [weak self] in self?.kagiToken }
        tab.isExcepted = { [weak self] url in
            guard let self, let host = normalizedHost(url.host) else { return false }
            return isExcepted(host)
        }
        if let currentRuleList {
            configure(tab, ruleList: currentRuleList, preferences: preferences)
        }
        return tab
    }

    private func recordNavigation(tab: BrowserTab, url: URL, title: String) {
        persistSession()
        let url = Kagi.withoutToken(url)
        guard !tab.isPrivate, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }

        if let index = history.firstIndex(where: { normalizedURL($0.url) == normalizedURL(url) }) {
            history[index].recordVisit(title: title)
            let entry = history.remove(at: index)
            history.insert(entry, at: 0)
        } else {
            history.insert(HistoryEntry(title: title, url: url), at: 0)
            if history.count > 1_000 { history.removeLast(history.count - 1_000) }
        }
        persist(history, key: Keys.history)
    }

    private func schedulePrivacyUpdate(reload tabToReload: BrowserTab? = nil) {
        privacyUpdateTask?.cancel()
        let preferences = preferences
        let exceptions = Array(shieldExceptions)
        privacyUpdateTask = Task { [weak self] in
            do {
                let json = try ContentBlockerRuleGenerator.makeJSON(
                    preferences: preferences,
                    exceptions: exceptions
                )
                let list = try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "dev.kil.xenon.shields",
                    encodedContentRuleList: json
                )
                guard !Task.isCancelled, let self else { return }
                self.currentRuleList = list
                for tab in self.tabs {
                    self.configure(tab, ruleList: list, preferences: preferences)
                }
                self.privacyError = nil
                tabToReload?.reload()
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.currentRuleList = nil
                self.privacyError = error.localizedDescription
                for tab in self.tabs {
                    self.configure(tab, ruleList: nil, preferences: preferences)
                }
            }
        }
    }

    private func configure(
        _ tab: BrowserTab,
        ruleList: WKContentRuleList?,
        preferences: BrowserPreferences
    ) {
        // Private tabs can browse without the content blocker.
        let blocksInPrivate = UserDefaults.standard.object(forKey: Self.privateBlockingKey) as? Bool ?? true
        let blocks = !(tab.isPrivate && !blocksInPrivate)
        let privacy = preferences.privacy
        tab.configurePrivacy(
            ruleList: blocks ? ruleList : nil,
            filters: !blocks || privacy.shieldLevel == .off ? []
                : (privacy.blockAds ? filters[.ads] ?? [] : []) + (privacy.blockTrackers ? filters[.trackers] ?? [] : []),
            blockScripts: preferences.privacy.blockScripts,
            fingerprintProtection: preferences.privacy.blockFingerprinting,
            sendGlobalPrivacyControl: preferences.privacy.sendGlobalPrivacyControl,
            sendDoNotTrack: preferences.privacy.sendDoNotTrack
        )
    }

    private func persistSession() {
        let saved = tabs.compactMap { tab -> SavedTab? in
            guard !tab.isPrivate else { return nil }
            return SavedTab(title: tab.title, url: tab.url, group: tab.group,
                            selected: tab.id == selectedTabID ? true : nil)
        }
        persist(saved, key: Keys.session)
    }

    private func normalizedURL(_ url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return components?.string ?? url.absoluteString
    }

    private func normalizedHost(_ host: String?) -> String? {
        guard var host = host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    private func isExcepted(_ host: String) -> Bool {
        shieldExceptions.contains { exception in
            host == exception || host.hasSuffix(".\(exception)")
        }
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    nonisolated private static func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private struct SavedTab: Codable {
        let title: String
        let url: URL?
        var group: UUID?
        /// Set on the tab in front, which a cold start opens on.
        var selected: Bool?
    }

    private enum Keys {
        static let preferences = "browser.preferences.v1"
        static let bookmarks = "browser.bookmarks.v1"
        static let history = "browser.history.v1"
        static let shieldExceptions = "browser.shieldExceptions.v1"
        static let shortcuts = "browser.shortcuts.v1"
        static let session = "browser.session.v1"
        static let launchPicture = "browser.launchPicture.v1"
        static let readingList = "browser.readingList.v1"
        static let recentlyClosed = "browser.recentlyClosed.v1"
        static let groups = "browser.groups.v1"
        static let searches = "browser.searches.v1"
        static let sites = "browser.sites.v1"
        static let links = "browser.links.v1"
        static let version = "xenon.version"
        static let owesNotes = "xenon.notes.owed"
    }
}

/// What a site is shown with, where it differs from the Website Settings defaults.
struct SiteSettings: Codable, Equatable {
    var zoom: Double?
    var darkPage: Bool?
    var desktop: Bool?
    /// Whether the site's own bars stay below the camera; `nil` follows the Toolbars setting.
    var clearCamera: Bool?
}

/// Pages offered as favorites, under the heading they come from.
struct FavoriteOffers: Identifiable {
    let title: String
    let pages: [Bookmark]
    var id: String { title }
}

extension BrowserTab {
    var set: TabSet { TabSet(isPrivate: isPrivate, group: group) }
}
