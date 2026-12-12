import FeedbackIntakeClient
import SwiftUI
import XenonCore

@main
struct XenonApp: App {
    @UIApplicationDelegateAdaptor(BrowserApplication.self) private var application
    static let windowID = "browser"

    @AppStorage(SettingsView.appearanceKey) private var appearance = SettingsView.appearances[0]

    init() {
        FeedbackDiagnosticStore.startCollection()
    }

    var body: some Scene {
        WindowGroup(id: Self.windowID) {
            BrowserSceneRoot()
                .tint(XenonTheme.accent)
                .preferredColorScheme(appearance == "Dark" ? .dark : appearance == "Light" ? .light : nil)
        }
        .commands { BrowserCommands() }
    }
}

/// UIKit owns the persistent identifier, including when a disconnected scene returns.
private final class BrowserApplication: NSObject, UIApplicationDelegate {
    static let profile = BrowserStore.Profile(supportsMultipleScenes: UIApplication.shared.supportsMultipleScenes)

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
    private static let connected = NSHashTable<BrowserScene>.weakObjects()
    private weak var windowScene: UIWindowScene?
    @Published private(set) var overviewPadding: CGFloat = 0
    /// Keep the workspace, including private panes, in memory only while UIKit has no scene for it.
    static var disconnected: [String: BrowserStore] = [:]
    @Published private(set) var browser: BrowserStore?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        windowScene = scene as? UIWindowScene
        Self.connected.add(self)
        browser = BrowserApplication.profile.connect(session.persistentIdentifier)
        Self.disconnected.removeValue(forKey: session.persistentIdentifier)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        Self.connected.remove(self)
        Self.alignOverviews()
        guard let browser, browser.profile.windows.contains(browser) else { return }
        browser.noteBackgrounding()
        Self.disconnected[scene.session.persistentIdentifier] = browser
        self.browser = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) { Self.alignOverviews() }
    func sceneDidEnterBackground(_ scene: UIScene) { Self.alignOverviews() }

    @available(iOS 26.0, *)
    func windowScene(_ windowScene: UIWindowScene, didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry) {
        Self.alignOverviews()
    }

    static func alignOverviews() {
        let visible = connected.allObjects.compactMap { owner -> (BrowserScene, UIScreen, CGSize, CGFloat)? in
            guard let scene = owner.windowScene,
                  scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive,
                  let window = scene.windows.first(where: { !$0.isHidden && $0.windowLevel == .normal }) else { return nil }
            return (owner, scene.screen, window.bounds.size, window.safeAreaInsets.top)
        }
        for (owner, screen, size, top) in visible {
            let others = visible.filter { $0.0 !== owner && $0.1 === screen }.map { ($0.2, $0.3) }
            let padding = BrowserLayout.overviewTop(in: size, screen: screen.bounds.size, safeTop: top, alongside: others) - top
            if owner.overviewPadding != padding { owner.overviewPadding = padding }
        }
    }
}

private struct BrowserSceneRoot: View {
    @EnvironmentObject private var scene: BrowserScene

    var body: some View {
        if let browser = scene.browser {
            BrowserRootView(overviewPadding: scene.overviewPadding)
                .environmentObject(browser)
                .focusedSceneObject(browser)
                .onGeometryChange(for: EdgeInsets.self, of: { $0.safeAreaInsets }) { _ in BrowserScene.alignOverviews() }
        }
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
