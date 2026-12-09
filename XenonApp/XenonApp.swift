import SwiftUI

@main
struct XenonApp: App {
    @StateObject private var browser = BrowserStore()

    @AppStorage("xenon.appearance.theme") private var theme = "System"

    var body: some Scene {
        WindowGroup {
            BrowserRootView()
                .environmentObject(browser)
                .tint(XenonTheme.accent)
                .preferredColorScheme(theme == "System" ? nil : theme == "Dark" ? .dark : .light)
        }
    }
}
