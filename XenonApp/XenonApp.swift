import SwiftUI

@main
struct XenonApp: App {
    @StateObject private var browser = BrowserStore()

    var body: some Scene {
        WindowGroup {
            BrowserRootView()
                .environmentObject(browser)
                .tint(XenonTheme.accent)
                .preferredColorScheme(.dark)
        }
    }
}
