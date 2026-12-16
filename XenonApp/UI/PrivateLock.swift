import LocalAuthentication
import SwiftUI
import XenonCore

/// Stands in for private tabs while Private Browsing is locked.
struct PrivateLock: View {
    @Environment(\.privateBrowserTheme) private var theme
    @EnvironmentObject private var browser: BrowserStore
    /// The way out to the other tabs, where the lock covers a page and its controls.
    var showTabs: (() -> Void)?

    /// What the device asks with, for the setting's name and the unlock button.
    static var method: (name: String, symbol: String) {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        switch context.biometryType {
        case .touchID: return ("Touch ID", "touchid")
        case .faceID: return ("Face ID", "faceid")
        case .opticID: return ("Optic ID", "opticid")
        default: return ("Passcode", "lock.open")
        }
    }

    var body: some View {
        ContentUnavailableView {
            Label("Private Browsing Is Locked", systemImage: "lock")
        } actions: {
            HStack(spacing: 16) {
                BrowserControl(title: "Unlock with " + Self.method.name, symbol: Self.method.symbol, feedback: .silent) {
                    Task { await browser.unlockPrivate() }
                }
                .frame(width: 52, height: 52)
                .floatingBrowserControl()
                if let showTabs {
                    BrowserControl(title: ToolbarButton.tabs.title, symbol: ToolbarButton.tabs.symbol, action: showTabs)
                        .frame(width: 52, height: 52)
                        .floatingBrowserControl()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { theme.settingsCanvas }
        .browserPalette(theme)
    }
}
