import SwiftUI

@main
struct XenonApp: App {
    @StateObject private var browser = BrowserStore()

    @AppStorage(SettingsView.appearanceKey) private var appearance = SettingsView.appearances[0]

    var body: some Scene {
        WindowGroup {
            BrowserRootView()
                .environmentObject(browser)
                .tint(XenonTheme.accent)
                .preferredColorScheme(appearance == "Dark" ? .dark : appearance == "Light" ? .light : nil)
        }
    }
}
