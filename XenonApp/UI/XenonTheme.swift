import SwiftUI

enum XenonTheme {
    static let window = Color(uiColor: .systemGroupedBackground)
    static let selected = Color.accentColor.opacity(0.12)
    static let accent = Color.accentColor
}

extension EnvironmentValues {
    var browserAnimation: Animation? {
        accessibilityReduceMotion ? nil : .smooth(duration: 0.3)
    }
}

struct BrowserControl: View {
    @Environment(\.browserAnimation) private var motion
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(motion == nil ? .identity : .symbolEffect(.replace))
                .animation(motion, value: symbol)
        }
        .buttonStyle(BrowserIconButtonStyle())
        .accessibilityLabel(title)
        .help(title)
    }
}

struct BrowserIconButtonStyle: ButtonStyle {
    var floating = false
    var symbolSize: CGFloat = 17

    func makeBody(configuration: Configuration) -> some View {
        let icon = configuration.label
            .font(.system(size: symbolSize, weight: .medium))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        Group {
            if floating { icon.floatingBrowserControl() } else { icon }
        }
        .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

extension View {
    func floatingBrowserControl(verticalInset: CGFloat = 0, enabled: Bool = true) -> some View {
        background {
            if enabled {
                if #available(iOS 26, *) {
                    Color.clear.glassEffect(.regular, in: Capsule())
                        .padding(.vertical, verticalInset)
                } else {
                    Capsule().fill(.regularMaterial)
                        .padding(.vertical, verticalInset)
                        .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
                }
            }
        }
    }
}
