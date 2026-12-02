import SwiftUI

enum XenonTheme {
    static let window = Color(uiColor: .systemGroupedBackground)
    static let selected = Color.accentColor.opacity(0.12)
    static let accent = Color.accentColor
}

struct BrowserControl: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

extension View {
    func floatingBrowserControl() -> some View {
        background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
    }
}
