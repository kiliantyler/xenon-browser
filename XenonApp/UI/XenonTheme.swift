import SwiftUI
import XenonCore

enum XenonTheme {
    // The same collection is selectable independently in Appearance and Start Page.
    enum Collection: String, CaseIterable {
        case standard = "Default", aurora = "Aurora", ember = "Ember"

        static let themeKey = "xenon.support.theme"
        static let groundKey = "xenon.support.background"

        var accent: Color {
            switch self {
            case .standard: XenonTheme.accent
            case .aurora, .ember:
                Color(uiColor: UIColor { traits in
                    if traits.userInterfaceStyle == .dark {
                        return self == .aurora ? .systemMint : .systemPink
                    }
                    return self == .aurora ? UIColor(red: 0, green: 0.42, blue: 0.42, alpha: 1)
                        : UIColor(red: 0.72, green: 0.12, blue: 0.28, alpha: 1)
                })
            }
        }

        var sky: [Color] {
            switch self {
            case .standard: []
            case .aurora: [.mint, .cyan, .indigo, .purple]
            case .ember: [.orange, .pink, .purple, .indigo]
            }
        }

        @MainActor var available: Self { SupportStore.shared.active ? self : .standard }
    }

    static let window = Color(uiColor: .systemGroupedBackground)
    static let selected = Color.accentColor.opacity(0.12)
    static let accent = Color.accentColor
    /// Controls and notices rise from their resting edge and settle as one piece.
    @MainActor static let rise = AnyTransition.scale(scale: 0.9, anchor: .bottom)
        .combined(with: .offset(y: 16)).combined(with: .opacity)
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
    @State private var fetched: (site: String, icon: UIImage, generation: Int)?
    @ObservedObject private var icons = SiteIcons.shared

    /// Where a site keeps the icon it offers for a home screen. Asking for it tells the site it was asked.
    static func siteIcon(host: String?) -> URL? {
        host.flatMap { URL(string: "https://\($0)/apple-touch-icon.png") }
    }

    var body: some View {
        Group {
            let shown = fetched?.site == site && fetched?.generation == icons.generation ? fetched?.icon : nil
            if let icon = icons.kept(for: site) ?? shown {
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
        .task(id: [site, url?.absoluteString]) {
            guard let site, icons.kept(for: site) == nil else { return }
            let generation = icons.generation
            let image = await icons.keep(from: url, for: site, since: generation)
            guard !Task.isCancelled, generation == icons.generation else { return }
            fetched = image.map { (site, $0, generation) }
        }
    }
}

/// Site icons kept on the device, so that a tile shows one at once and asks the site for it once.
@MainActor final class SiteIcons: ObservableObject {
    static let shared = SiteIcons(directory: URL.cachesDirectory.appending(path: "SiteIcons"))
    // Reads, writes and clears stay ordered, even across instances using the same directory.
    private static let files = DispatchQueue(label: "Xenon.SiteIcons", qos: .utility)
    private var diskReads: [String: Task<UIImage?, Never>] = [:]
    private var downloads: [String: Task<UIImage?, Never>] = [:]
    private let store: SiteIconStore
    private let shown = NSCache<NSString, UIImage>()
    private let fetch: (URL) async -> Data?
    /// An answer that arrives after its history was cleared is discarded.
    @Published private(set) var generation = 0

    init(directory: URL, fetch: @escaping (URL) async -> Data? = { await SiteIcons.picture(from: $0) }) {
        self.store = SiteIconStore(directory: directory)
        self.fetch = fetch
    }

    func kept(for site: String?) -> UIImage? {
        guard let site else { return nil }
        return shown.object(forKey: site as NSString)
    }

    private func onDisk<T: Sendable>(_ work: @escaping @Sendable (SiteIconStore) -> T) async -> T {
        await withCheckedContinuation { continuation in
            Self.files.async { [store] in continuation.resume(returning: work(store)) }
        }
    }

    private func restore(_ site: String, since started: Int) async -> UIImage? {
        if let task = diskReads[site] { return await task.value }
        let task = Task<UIImage?, Never> {
            defer { if generation == started { diskReads[site] = nil } }
            guard let data = await onDisk({ $0.data(for: site) }), generation == started,
                  let image = UIImage(data: data) else { return nil }
            shown.setObject(image, forKey: site as NSString)
            return image
        }
        diskReads[site] = task
        return await task.value
    }

    /// Private tiles may share a disk lookup but never start or join a download.
    @discardableResult func keep(from url: URL?, for site: String, since started: Int) async -> UIImage? {
        guard started == generation, !Task.isCancelled else { return nil }
        if let icon = kept(for: site) { return icon }
        if url != nil, let task = downloads[site] { return await task.value }
        let cached = await restore(site, since: started)
        guard generation == started, !Task.isCancelled else { return nil }
        if let cached { return cached }
        guard let url else { return nil }
        if let task = downloads[site] { return await task.value }
        let task = Task<UIImage?, Never> {
            defer { if generation == started { downloads[site] = nil } }
            guard generation == started, let data = await fetch(url), generation == started,
                  let image = UIImage(data: data) else { return nil }
            await onDisk { $0.keep(data, for: site) }
            guard generation == started else { return nil }
            shown.setObject(image, forKey: site as NSString)
            return image
        }
        downloads[site] = task
        return await task.value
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

    func clear() {
        generation += 1
        diskReads.values.forEach { $0.cancel() }
        diskReads.removeAll()
        downloads.values.forEach { $0.cancel() }
        downloads.removeAll()
        Self.files.async { [store] in store.clear() }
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
        @Environment(\.browserAnimation) private var motion
        let configuration: Configuration
        let symbolSize: CGFloat
        let size: CGSize

        var body: some View {
            configuration.label
                .font(.system(size: symbolSize, weight: .medium))
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .scaleEffect(motion != nil && configuration.isPressed ? 0.9 : 1)
                .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.65 : 1)
                .animation(configuration.isPressed ? motion?.speed(3) : motion, value: configuration.isPressed)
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
