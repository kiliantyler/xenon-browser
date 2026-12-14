import Combine
import FeedbackIntakeClient
import SwiftUI
import XenonCore

@main
struct XenonApp: App {
    @UIApplicationDelegateAdaptor(BrowserApplication.self) private var application
    static let windowID = "browser"

    @AppStorage(SettingsView.appearanceKey) private var appearance = SettingsView.appearances[0]

    @Environment(\.scenePhase) private var phase
    // Hosted tests own their StoreKit session, including its listener and catalog.
    private static let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init() {
        FeedbackDiagnosticStore.startCollection()
        if !Self.testing { SupportStore.shared.start() }
    }

    var body: some Scene {
        WindowGroup(id: Self.windowID) {
            BrowserSceneRoot()
                .task(id: phase) {
                    if phase == .active, !Self.testing { await SupportStore.shared.refresh() }
                }
                .preferredColorScheme(appearance == "Dark" ? .dark : appearance == "Light" ? .light : nil)
        }
        .commands { BrowserCommands() }
    }
}

/// UIKit owns the persistent identifier, including when a disconnected scene returns.
final class BrowserApplication: NSObject, UIApplicationDelegate {
    static let profile = BrowserStore.Profile(supportsMultipleScenes: UIApplication.shared.supportsMultipleScenes)

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Self.profile.downloads.reconnect()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Self.profile.downloads.backgroundCompletion = completionHandler
    }

    static var deferredEntry: URL?

    static func route(_ url: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let target = scenes.first { $0.keyWindow != nil && $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundActive }
        if let browser = (target?.delegate as? BrowserScene)?.browser {
            browser.pendingEntry = url
        } else {
            deferredEntry = url
        }
    }

    func application(_ application: UIApplication, didDiscardSceneSessions sessions: Set<UISceneSession>) {
        for session in sessions where session.role == .windowApplication {
            BrowserScene.disconnected.removeValue(forKey: session.persistentIdentifier)
            Self.profile.discard(sceneID: session.persistentIdentifier)
        }
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowApplication { configuration.delegateClass = BrowserScene.self }
        return configuration
    }
}

private final class BrowserScene: NSObject, UIWindowSceneDelegate, ObservableObject {
    private(set) weak var windowScene: UIWindowScene?
    /// Keep the workspace, including private panes, in memory only while UIKit has no scene for it.
    static var disconnected: [String: BrowserStore] = [:]
    @Published private(set) var browser: BrowserStore?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        windowScene = scene as? UIWindowScene
        let connected = BrowserApplication.profile.connect(session.persistentIdentifier)
        if scene.activationState == .background { connected.noteBackgrounding() }
        if let item = options.shortcutItem { connected.pendingEntry = BrowserEntry.link(item.type) }
        browser = connected
        Self.disconnected.removeValue(forKey: session.persistentIdentifier)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        if let url = BrowserApplication.deferredEntry, let browser {
            BrowserApplication.deferredEntry = nil
            browser.pendingEntry = url
        }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        browser?.pendingEntry = BrowserEntry.link(shortcutItem.type)
        completionHandler(browser != nil)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        guard let browser, browser.profile.windows.contains(browser) else { return }
        browser.noteBackgrounding()
        Self.disconnected[scene.session.persistentIdentifier] = browser
        self.browser = nil
    }
}

private struct BrowserSceneRoot: View {
    @EnvironmentObject private var scene: BrowserScene
    @Environment(\.scenePhase) private var phase
    @Environment(\.browserAnimation) private var motion
    @AppStorage(XenonTheme.Collection.themeKey) private var theme = XenonTheme.Collection.standard
    @AppStorage(XenonTheme.Collection.privateKey) private var privateTheme: XenonTheme.Collection?
    @AppStorage(XenonTheme.Collection.groundKey) private var background: XenonTheme.Collection?
    @State private var previousAppearance: UIView?

    var body: some View {
        if let browser = scene.browser {
            BrowserRootView(windowScene: scene.windowScene)
                .environmentObject(browser)
                .focusedSceneObject(browser)
                .browserPalette(theme.available.palette)
                .environment(\.privateBrowserTheme, SupportStore.shared.privatePalette(matching: theme, selection: privateTheme))
                .onChange(of: [theme, privateTheme, background]) { blendAppearance() }
                .onChange(of: phase) { if phase != .active { endBlend() } }
                .onReceive(browser.$selectedTabID.combineLatest(browser.$splitTabID, browser.$privateUnlocked)
                    .dropFirst()) { _ in endBlend() }
                .onDisappear { endBlend() }
        }
    }

    /// A single rendered view keeps glass controls, presented sheets and the page in sync.
    /// Never wait for a redraw or block touches while the live window takes over.
    private func blendAppearance() {
        guard phase == .active, motion != nil, let window = scene.windowScene?.keyWindow,
              let previous = window.snapshotView(afterScreenUpdates: false) else { return }
        endBlend()
        previous.isUserInteractionEnabled = false
        previous.accessibilityElementsHidden = true
        window.addSubview(previous)
        previousAppearance = previous
        UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            previous.alpha = 0
        } completion: { _ in
            if previousAppearance === previous { endBlend() }
        }
    }

    private func endBlend() {
        guard let previousAppearance else { return }
        previousAppearance.removeFromSuperview()
        self.previousAppearance = nil
    }
}

/// The browser's commands for a hardware keyboard, run on the tab in front by the code the page menu runs.
private struct BrowserCommands: Commands {
    @FocusedObject private var browser: BrowserStore?
    @FocusedValue(\.browserTab) private var tab

    var body: some Commands {
        CommandMenu("Browse") {
            ForEach(BrowserCommand.allCases) { command in
                Button(command.title) { if let tab { browser?.perform(command, in: tab) } }
                    .keyboardShortcut(KeyEquivalent(command.shortcut.key),
                                      modifiers: command.shortcut.shift ? [.command, .shift] : .command)
                    .disabled(browser == nil || tab == nil)
            }
        }
    }
}

struct FocusedBrowserTab: FocusedValueKey {
    typealias Value = BrowserTab
}

extension FocusedValues {
    /// The tab in front, whose pane the keyboard's commands act on.
    var browserTab: BrowserTab? {
        get { self[FocusedBrowserTab.self] }
        set { self[FocusedBrowserTab.self] = newValue }
    }
}
