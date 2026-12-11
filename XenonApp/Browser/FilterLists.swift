import WebKit
import XenonCore

/// The maintained lists behind ad and tracker blocking, as WebKit rule lists: compiled from the copy in the
/// app, and from a newer one fetched at most once a day.
@MainActor
enum FilterLists {
    enum Source: String, CaseIterable {
        /// EasyList, for ads.
        case ads = "easylist"
        /// EasyPrivacy, for trackers.
        case trackers = "easyprivacy"

        fileprivate var address: URL { URL(string: "https://easylist.to/easylist/\(rawValue).txt")! }
        /// The newest copy fetched; the app's own copy serves until there is one.
        fileprivate var fetched: URL { URL.applicationSupportDirectory.appending(path: "FilterLists/\(rawValue).txt") }
        /// Which edition's rule lists are in WebKit's store, and how many: `[version, count]`.
        fileprivate var compiledKey: String { "xenon.filters.\(rawValue)" }

        fileprivate func identifier(_ version: String, _ index: Int) -> String {
            "dev.kil.xenon.filters.\(rawValue).\(version).\(index)"
        }
    }

    private static let checkedKey = "xenon.filters.checked"

    /// Compiled filter list editions currently stored in WebKit, keyed by source name (`easylist`, `easyprivacy`).
    static func compiledVersions() -> [String: String] {
        var versions: [String: String] = [:]
        for source in Source.allCases {
            if let version = UserDefaults.standard.stringArray(forKey: source.compiledKey)?.first, !version.isEmpty {
                versions[source.rawValue] = version
            }
        }
        return versions
    }

    /// The source's rule lists: those already in WebKit's store, else with `compiling` compiled now from the
    /// newest copy on the device, which takes seconds. Empty when there are none, and the built-in rules then
    /// block alone.
    static func lists(_ source: Source, compiling: Bool) async -> [WKContentRuleList] {
        let store = WKContentRuleListStore.default()
        if let compiled = UserDefaults.standard.stringArray(forKey: source.compiledKey), compiled.count == 2 {
            var lists: [WKContentRuleList] = []
            for index in 0..<(Int(compiled[1]) ?? 0) {
                guard let list = try? await store?.contentRuleList(forIdentifier: source.identifier(compiled[0], index))
                else { break }
                lists.append(list)
            }
            if !lists.isEmpty, lists.count == Int(compiled[1]) { return lists }
        }
        guard compiling else { return [] }
        let file = FileManager.default.fileExists(atPath: source.fetched.path)
            ? source.fetched : Bundle.main.url(forResource: source.rawValue, withExtension: "txt")
        guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return (try? await compile(text, for: source)) ?? []
    }

    /// Fetch newer editions of the lists, at most once a day. True when one replaced what was there; a list
    /// that does not arrive or does not compile leaves blocking as it was.
    static func refresh() async -> Bool {
        let defaults = UserDefaults.standard
        guard Date.now.timeIntervalSince1970 - defaults.double(forKey: checkedKey) > 86_400 else { return false }
        defaults.set(Date.now.timeIntervalSince1970, forKey: checkedKey)
        var changed = false
        for source in Source.allCases {
            guard let (data, response) = try? await URLSession.shared.data(from: source.address),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8), text.hasPrefix("[Adblock"),
                  let version = FilterListConverter.version(of: text),
                  version != defaults.stringArray(forKey: source.compiledKey)?.first,
                  (try? await compile(text, for: source)) != nil else { continue }
            try? FileManager.default.createDirectory(at: source.fetched.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: source.fetched, options: .atomic)
            changed = true
        }
        return changed
    }

    /// Compile `text` into WebKit's store under its own edition's names, and only then let go of the edition
    /// before it.
    private static func compile(_ text: String, for source: Source) async throws -> [WKContentRuleList] {
        guard let store = WKContentRuleListStore.default() else { return [] }
        let version = FilterListConverter.version(of: text) ?? String(text.utf8.count)
        let made = await Task.detached { FilterListConverter.ruleLists(from: text) }.value
        var lists: [WKContentRuleList] = []
        do {
            for (index, json) in made.lists.enumerated() {
                guard let list = try await store.compileContentRuleList(
                    forIdentifier: source.identifier(version, index), encodedContentRuleList: json) else { continue }
                lists.append(list)
            }
            guard !lists.isEmpty, lists.count == made.lists.count else { throw CocoaError(.fileReadCorruptFile) }
        } catch {
            for index in made.lists.indices { try? await store.removeContentRuleList(forIdentifier: source.identifier(version, index)) }
            throw error
        }
        let defaults = UserDefaults.standard
        if let old = defaults.stringArray(forKey: source.compiledKey), old.count == 2, old[0] != version {
            for index in 0..<(Int(old[1]) ?? 0) {
                try? await store.removeContentRuleList(forIdentifier: source.identifier(old[0], index))
            }
        }
        defaults.set([version, String(lists.count)], forKey: source.compiledKey)
        return lists
    }
}
