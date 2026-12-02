import SwiftUI
import XenonCore

struct SettingsView: View {
    @EnvironmentObject private var browser: BrowserStore

    @State private var searchText = ""
    @State private var showingClearConfirmation = false
    @State private var showingResetConfirmation = false
    @State private var isClearing = false

    @AppStorage("xenon.appearance.theme") private var theme = "System"
    @AppStorage("xenon.appearance.browserLayout") private var browserLayout = "Vertical"
    @AppStorage("xenon.appearance.verticalTabsRight") private var verticalTabsRight = false
    @AppStorage("xenon.appearance.centerAddressBar") private var centerAddressBar = false
    @AppStorage("xenon.appearance.minimalAddressBar") private var minimalAddressBar = false
    @AppStorage("xenon.appearance.framelessMode") private var framelessMode = false
    @AppStorage("xenon.appearance.roundedWebContent") private var roundedWebContent = true
    @AppStorage("xenon.appearance.showHomeButton") private var showHomeButton = false
    @AppStorage("xenon.appearance.bookmarksBar") private var bookmarksBar = "Only show on New Tab page"
    @AppStorage("xenon.appearance.showBookmarkGroups") private var showBookmarkGroups = false
    @AppStorage("xenon.appearance.sidePanel") private var sidePanel = "Right"
    @AppStorage("xenon.appearance.showTabPreviews") private var showTabPreviews = true
    @AppStorage("xenon.performance.memorySaver") private var memorySaver = true
    @AppStorage("xenon.performance.preloadPages") private var preloadPages = false
    @AppStorage("xenon.startup.behavior") private var startupBehavior = "Continue where you left off"
    @AppStorage("xenon.accessibility.fullKeyboardAccess") private var fullKeyboardAccess = true
    @AppStorage("xenon.system.backgroundActivity") private var backgroundActivity = true

    var body: some View {
        NavigationStack {
            List(filteredCategories) { category in
                NavigationLink(value: category) {
                    Label(category.rawValue, systemImage: category.symbol)
                }
                .listRowSeparator(.hidden)
            }
            .navigationTitle("Settings")
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search settings")
            .navigationDestination(for: SettingsCategory.self) { category in
                Form {
                    detail(for: category)
                        .listRowSeparator(.hidden)
                        .listSectionSeparator(.hidden)
                }
                    .navigationTitle(category.rawValue)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .confirmationDialog(
            "Clear history, cookies, caches, and website storage?",
            isPresented: $showingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Browsing Data", role: .destructive, action: clearBrowsingData)
        }
        .confirmationDialog(
            "Restore Xenon appearance settings to their defaults?",
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Restore Defaults", role: .destructive, action: restoreAppearanceDefaults)
        }
    }

    @ViewBuilder
    private func detail(for category: SettingsCategory) -> some View {
        switch category {
        case .profiles:
            informationalSection(
                rows: [
                    ("Personal profile", "Bookmarks, history, and preferences are stored on this device."),
                    ("Private browsing", "Private tabs use a non-persistent WebKit data store.")
                ]
            )
        case .appearance:
            appearanceSection
        case .privacy:
            PrivacyControls()
        case .performance:
            performanceSection
        case .searchEngine:
            searchEngineSection
        case .defaultBrowser:
            informationalSection(
                rows: [("Make Xenon your default", "This preview does not have the default-browser entitlement.")]
            )
        case .onStartup:
            startupSection
        case .languages:
            informationalSection(
                rows: [("App language", "Xenon currently follows your system language and region settings.")]
            )
        case .downloads:
            informationalSection(
                rows: [("Download location", "Downloads are managed through the iOS share and Files interfaces.")]
            )
        case .accessibility:
            accessibilitySection
        case .system:
            systemSection
        case .reset:
            resetSection
        case .extensions:
            informationalSection(
                rows: [("Browser extensions", "Xenon Shields is built in.")]
            )
        case .about:
            aboutSection
        }
    }

    private var appearanceSection: some View {
        Group {
            Section("Appearance") {
                picker("Theme", $theme, ["System", "Light", "Dark"])
                picker("Browser layout", $browserLayout, ["Vertical", "Horizontal"])
                Toggle("Show vertical tabs on right side", isOn: $verticalTabsRight)
                Toggle("Center the address bar", isOn: $centerAddressBar)
                Toggle("Minimal address bar", isOn: $minimalAddressBar)
                Toggle("Frameless mode", isOn: $framelessMode)
                Toggle("Round web content", isOn: $roundedWebContent)
                Toggle("Show home button", isOn: $showHomeButton)
            }
            Section("Bookmarks and panels") {
                picker("Bookmarks bar", $bookmarksBar, ["Always", "Only show on New Tab page", "Never"])
                Toggle("Show tab groups in bookmarks bar", isOn: $showBookmarkGroups)
                picker("Panel position", $sidePanel, ["Right", "Left"])
                Toggle("Show tab previews", isOn: $showTabPreviews)
            }
        }
    }

    private func picker(_ title: String, _ selection: Binding<String>, _ options: [String]) -> some View {
        Picker(title, selection: selection) {
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
    }

    private var performanceSection: some View {
        Section {
            Toggle("Memory Saver", isOn: $memorySaver)
            Toggle("Preload pages", isOn: $preloadPages)
        }
    }

    private var searchEngineSection: some View {
        Picker("Search engine", selection: $browser.preferences.searchEngine) {
            ForEach(SearchEngine.allCases) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.inline)
    }

    private var startupSection: some View {
        picker("When Xenon starts", $startupBehavior, ["Open the New Tab page", "Continue where you left off"])
    }

    private var accessibilitySection: some View {
        Section {
            Toggle("Full keyboard access", isOn: $fullKeyboardAccess)
            LabeledContent("Text size", value: "Managed by iOS")
        }
    }

    private var systemSection: some View {
        Section {
            Toggle("Allow background activity", isOn: $backgroundActivity)
            LabeledContent("Browser engine", value: "Apple WebKit")
        }
    }

    private var resetSection: some View {
        Section {
            Button("Restore appearance settings") { showingResetConfirmation = true }
            Button("Clear browsing data", role: .destructive) { showingClearConfirmation = true }
                .disabled(isClearing)
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Engine", value: "Apple WebKit")
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                LabeledContent("Version", value: version)
            }
            Link("Xenon Browser source code", destination: URL(string: "https://github.com/kiliantyler/xenon-browser")!)
        }
    }

    private func informationalSection(rows: [(title: String, detail: String)]) -> some View {
        Section {
            ForEach(rows, id: \.title) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                    Text(row.detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var filteredCategories: [SettingsCategory] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return SettingsCategory.allCases }
        return SettingsCategory.allCases.filter {
            $0.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    private func clearBrowsingData() {
        isClearing = true
        Task {
            browser.clearHistory()
            await browser.clearWebsiteData()
            isClearing = false
        }
    }

    private func restoreAppearanceDefaults() {
        theme = "System"
        browserLayout = "Vertical"
        verticalTabsRight = false
        centerAddressBar = false
        minimalAddressBar = false
        framelessMode = false
        roundedWebContent = true
        showHomeButton = false
        bookmarksBar = "Only show on New Tab page"
        showBookmarkGroups = false
        sidePanel = "Right"
        showTabPreviews = true
    }

}

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case profiles = "Profiles"
    case appearance = "Appearance and behavior"
    case privacy = "Privacy and security"
    case performance = "Performance"
    case searchEngine = "Search engine"
    case defaultBrowser = "Default browser"
    case onStartup = "On startup"
    case languages = "Languages"
    case downloads = "Downloads"
    case accessibility = "Accessibility"
    case system = "System"
    case reset = "Reset settings"
    case extensions = "Extensions"
    case about = "About Xenon Browser"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .profiles: "person.crop.circle"
        case .appearance: "paintbrush"
        case .privacy: "shield.lefthalf.filled"
        case .performance: "speedometer"
        case .searchEngine: "magnifyingglass"
        case .defaultBrowser: "app.badge.checkmark"
        case .onStartup: "power"
        case .languages: "character.book.closed"
        case .downloads: "arrow.down.circle"
        case .accessibility: "figure.arms.open"
        case .system: "laptopcomputer"
        case .reset: "arrow.counterclockwise"
        case .extensions: "puzzlepiece.extension"
        case .about: "info.circle"
        }
    }
}
