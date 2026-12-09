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

/// A site's or an app's icon from the web, or an initial while there is none.
struct IconTile: View {
    let url: URL?
    let initial: String
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(initial)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.tint.opacity(0.1))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23))
        .accessibilityHidden(true)
    }
}

struct BrowserIconButtonStyle: ButtonStyle {
    var symbolSize: CGFloat = 17

    func makeBody(configuration: Configuration) -> some View {
        Icon(configuration: configuration, symbolSize: symbolSize)
    }

    private struct Icon: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let symbolSize: CGFloat

        var body: some View {
            configuration.label
                .font(.system(size: symbolSize, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.65 : 1)
        }
    }
}

extension View {
    /// Xenon draws its own controls, so the status cluster keeps to its corner instead of a side rail.
    @ViewBuilder func statusClusterInCorner() -> some View {
        if #available(iOS 27.1, *) {
            toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
    }

    func floatingBrowserControl() -> some View {
        background {
            if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular, in: Capsule())
            } else {
                Capsule().fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
            }
        }
    }
}
