import Foundation

extension ReleaseNotes {
    /// Ordered, compiled into the app. The previous shipping tag is known even before the
    /// release containing a feature has a number. A rebuild of that tag is not an upgrade.
    public static let highlights: [Highlight] = [
        Highlight(id: "side-toolbar-editor", after: firstBatch, title: "Make the toolbar yours",
                  detail: "Hold the handle and drag buttons to rearrange them. Try it here without changing your toolbar.",
                  preview: .toolbarEditor),
        Highlight(id: "hidden-toolbars", after: firstBatch, title: "Choose what stays visible",
                  detail: "When toolbars hide, keep the address visible or resize the edge tab.",
                  preview: .hiddenToolbars, control: .hiddenToolbars),
        Highlight(id: "clean-tracking-links", after: firstBatch, title: "Cleaner links",
                  detail: "Xenon removes common tracking codes from links you open, copy and share. Change this in Privacy & Security.",
                  preview: .trackingLinks, control: .trackingLinks),
        Highlight(id: "reader-appearance", after: boundary("1.6.0"), title: "Read articles your way",
                  detail: "Pick a color here. In Reader, tap Reader Appearance in the page menu for fonts and text size. Turn on Use Reader Automatically in Website Settings.",
                  preview: .readerAppearance),
        Highlight(id: "toolbar-overflow", after: boundary("1.6.0"), title: "Keep shortcuts in More",
                  detail: "Extra buttons move to More when you listen. Pick shortcuts to keep there, or hold the toolbar handle and choose More.",
                  preview: .toolbarOverflow),
        Highlight(id: "contextual-buttons", after: boundary("1.6.0"), title: "Buttons for the moment",
                  detail: "Reader and Listen to Page add controls to the side toolbar while you use them. Choose each button in Settings → Toolbars → Contextual Buttons.",
                  preview: .contextualButtons)
    ]

    private static let firstBatch = boundary("1.5.0")

    // Xcode's simulator scheme uses a placeholder marketing version, before any shipping tag.
    private static func boundary(_ shipped: String) -> String {
        #if DEBUG && targetEnvironment(simulator)
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "0.1.0" {
            return "0.0.0"
        }
        #endif
        return shipped
    }

    public struct Highlight: Hashable, Identifiable, Sendable {
        public enum Preview: Sendable {
            case toolbarEditor, hiddenToolbars, trackingLinks, readerAppearance, toolbarOverflow, contextualButtons
        }
        public enum Control: Sendable { case hiddenToolbars, trackingLinks }

        public let id: String
        let after: String
        public let title: String
        public let detail: String
        public let preview: Preview
        public var control: Control? = nil

        fileprivate static func version(_ text: String) -> [Int]? {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            let values = parts.compactMap { Int($0) }
            guard values.count == 3, values.allSatisfy({ $0 >= 0 }),
                  values.map(String.init).joined(separator: ".") == text else { return nil }
            return values
        }

        public static func validated(_ entries: [Self], running: String) -> [Self] {
            guard let current = version(running) else { return [] }
            var ids = Set<String>()
            return entries.filter { entry in
                guard let boundary = version(entry.after), boundary.lexicographicallyPrecedes(current),
                      [entry.id, entry.title, entry.detail].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                else { return false }
                return ids.insert(entry.id).inserted
            }
        }
    }

    /// An interruption leaves pending IDs intact. Remember acknowledged IDs independently
    /// of the last version so rolling back and then upgrading cannot introduce them twice.
    public struct HighlightHistory {
        public private(set) var seen: Set<String>
        public private(set) var pending: Set<String>
        private var offered: Set<String> = []

        public init(seen: [String] = [], pending: [String] = []) {
            self.seen = Set(seen)
            self.pending = Set(pending).subtracting(seen)
        }

        public mutating func update(_ catalog: [Highlight], running: String, last: String?, usedBefore: Bool) -> [Highlight] {
            let available = Highlight.validated(catalog, running: running)
            let previous = last.flatMap(Highlight.version)
            let changed = ReleaseNotes.owed(running: running, last: last, usedBefore: usedBefore)
            for item in available where !seen.contains(item.id) && !pending.contains(item.id) {
                if changed, let boundary = Highlight.version(item.after),
                   previous.map({ !boundary.lexicographicallyPrecedes($0) }) ?? (last == nil && usedBefore) {
                    pending.insert(item.id)
                } else {
                    seen.insert(item.id)
                }
            }
            let pages = available.filter { pending.contains($0.id) }
            offered = Set(pages.map(\.id))
            return pages
        }

        public mutating func dismiss() {
            // An older build can only acknowledge the pages it could actually offer.
            seen.formUnion(offered)
            pending.subtract(offered)
            offered.removeAll()
        }
    }
}
