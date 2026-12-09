import LocalAuthentication
import SwiftUI

/// Stands in for private tabs while Private Browsing is locked.
struct PrivateLock: View {
    @EnvironmentObject private var browser: BrowserStore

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
            BrowserControl(title: "Unlock with " + Self.method.name, symbol: Self.method.symbol) {
                Task { await browser.unlockPrivate() }
            }
            .frame(width: 52, height: 52)
            .floatingBrowserControl()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(XenonTheme.window)
    }
}
