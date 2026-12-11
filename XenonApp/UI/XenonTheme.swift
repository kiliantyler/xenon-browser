import SwiftUI
import XenonCore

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
    var menuAction: UIAction?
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
        .overlay {
            if let menuAction {
                BrowserControlMenu(item: menuAction, tap: action)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Hosts the context interaction on its own UIKit view, inside the SwiftUI hierarchy.
private struct BrowserControlMenu: UIViewRepresentable {
    let item: UIAction
    let tap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let coordinator = context.coordinator
        view.addInteraction(UIContextMenuInteraction(delegate: coordinator))
        view.addGestureRecognizer(UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.item = item
        context.coordinator.tap = tap
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var item: UIAction?
        var tap: (() -> Void)?

        @objc func tapped() { tap?() }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let item else { return nil }
            return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(children: [item]) })
        }
    }
}

/// A site's or an app's icon from the web, or an initial while there is none.
struct IconTile: View {
    let url: URL?
    /// The site whose kept icon this shows. `url` is then where to ask for one while none is kept.
    var site: String?
    let initial: String
    let size: CGFloat
    /// The icon a fetch brought back, and the site it is for: the tile is reused as the site changes.
    @State private var fetched: (site: String, icon: UIImage)?

    /// Where a site keeps the icon it offers for a home screen. Asking for it tells the site it was asked.
    static func siteIcon(host: String?) -> URL? {
        host.flatMap { URL(string: "https://\($0)/apple-touch-icon.png") }
    }

    var body: some View {
        Group {
            if let icon = SiteIcons.kept(for: site) ?? (fetched?.site == site ? fetched?.icon : nil) {
                Image(uiImage: icon).resizable().scaledToFill()
            } else {
                AsyncImage(url: site == nil ? url : nil) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(initial)
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.tint.opacity(0.1))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23))
        .accessibilityHidden(true)
        .task(id: url) {
            guard let site, let url, SiteIcons.kept(for: site) == nil else { return }
            fetched = await SiteIcons.keep(from: url, for: site).map { (site, $0) }
        }
    }
}

/// Site icons kept on the device, so that a tile shows one at once and asks the site for it once.
@MainActor enum SiteIcons {
    private static let store = SiteIconStore(directory: URL.cachesDirectory.appending(path: "SiteIcons"))
    private static let shown = NSCache<NSString, UIImage>()
    /// How many times the icons have been cleared, so that an answer still on its way then is not kept.
    private static var clears = 0

    static func kept(for site: String?) -> UIImage? {
        guard let site else { return nil }
        if let icon = shown.object(forKey: site as NSString) { return icon }
        guard let icon = store.data(for: site).flatMap(UIImage.init(data:)) else { return nil }
        shown.setObject(icon, forKey: site as NSString)
        return icon
    }

    // ponytail: an icon is kept until the history is cleared and never asked for again. Ask again by age
    // if sites changing their icons matters.
    /// Asks `url` for a site's icon and keeps what comes back, if it is a picture.
    @discardableResult static func keep(from url: URL, for site: String) async -> UIImage? {
        let clears = clears
        guard let data = await picture(from: url), clears == Self.clears, let icon = UIImage(data: data) else {
            return nil
        }
        store.keep(data, for: site)
        shown.setObject(icon, forKey: site as NSString)
        return icon
    }

    /// What `url` answers with, given up on once it is larger than an icon has reason to be.
    private nonisolated static func picture(from url: URL, limit: Int = 1_000_000) async -> Data? {
        guard let (bytes, answer) = try? await URLSession.shared.bytes(from: url),
              answer.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
        } catch { return nil }
        return data
    }

    static func clear() {
        clears += 1
        store.clear()
        shown.removeAllObjects()
    }
}

struct BrowserIconButtonStyle: ButtonStyle {
    var symbolSize: CGFloat = 17
    /// The room the icon stands in, all of which takes the tap.
    var size = CGSize(width: 44, height: 44)

    func makeBody(configuration: Configuration) -> some View {
        Icon(configuration: configuration, symbolSize: symbolSize, size: size)
    }

    private struct Icon: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let symbolSize: CGFloat
        let size: CGSize

        var body: some View {
            configuration.label
                .font(.system(size: symbolSize, weight: .medium))
                .frame(width: size.width, height: size.height)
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
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        scene.windows.forEach(UIViewController.turnRailOff)
                    }
                }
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

extension UIViewController {
    /// UIKit's own windows answer for themselves whether the rail keeps its strip, and the keyboard's says yes,
    /// which stops the bar above the keyboard short of an edge Xenon has cleared. Their root view controllers
    /// are UIKit's classes, so the answer is replaced at runtime.
    @available(iOS 27.1, *)
    static func turnRailOff(in window: UIWindow?) {
        guard let controller = window?.rootViewController, controller.traitCollection.verticalBarEdge != .unspecified,
              controller.preferredVerticalBarBehavior != .disabled else { return }
        let owner: AnyClass = type(of: controller)
        let selector = #selector(getter: preferredVerticalBarBehavior)
        guard owner != UIViewController.self, Bundle(for: owner) == Bundle(for: UIViewController.self),
              let method = class_getInstanceMethod(owner, selector) else { return }
        let disabled: @convention(block) (UIViewController) -> Int = { _ in UIVerticalBarBehavior.disabled.rawValue }
        class_replaceMethod(owner, selector, imp_implementationWithBlock(disabled), method_getTypeEncoding(method))
        controller.setNeedsUpdateOfVerticalBarConfiguration()
    }
}
