import CryptoKit
import WebKit
import XenonCore

/// The maintained filter lists and built-in shields, as WebKit rule lists.
@MainActor
final class FilterLists {
    enum Source: String, CaseIterable, Sendable {
        case ads = "easylist"
        case trackers = "easyprivacy"

        fileprivate var address: URL { URL(string: "https://easylist.to/easylist/\(rawValue).txt")! }
        fileprivate var compiledKey: String { "xenon.filters.\(rawValue)" }
    }

    typealias Compiler = @MainActor (WKContentRuleListStore, String, String) async throws -> WKContentRuleList?
    private static let checkedKey = "xenon.filters.checked"
    private static let shieldsKey = "xenon.filters.shields"
    private let defaults: UserDefaults
    private let directory: URL
    private let bundled: [Source: URL]
    private let store: WKContentRuleListStore?
    private let now: () -> Date
    private let fetch: (URL) async throws -> Data
    private let compiler: Compiler

    init(
        defaults: UserDefaults = .standard,
        directory: URL = URL.applicationSupportDirectory.appending(path: "FilterLists"),
        bundled: [Source: URL] = Dictionary(uniqueKeysWithValues: Source.allCases.compactMap { source in
            Bundle.main.url(forResource: source.rawValue, withExtension: "txt").map { (source, $0) }
        }),
        store: WKContentRuleListStore? = .default(),
        now: @escaping () -> Date = { .now },
        fetch: @escaping (URL) async throws -> Data = FilterLists.download,
        compiler: @escaping Compiler = { store, id, json in
            try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json)
        }
    ) {
        self.defaults = defaults
        self.directory = directory
        self.bundled = bundled
        self.store = store
        self.now = now
        self.fetch = fetch
        self.compiler = compiler
    }

    func compiledVersions() -> [String: String] {
        var versions: [String: String] = [:]
        for source in Source.allCases {
            if let version = edition(for: source)?.version { versions[source.rawValue] = version }
        }
        return versions
    }

    /// Read compiled editions first. Read and convert source files only when the cache is incomplete.
    func load(compiling: Bool = true, excluding loaded: Set<Source> = []) async -> [Source: [WKContentRuleList]] {
        var filters: [Source: [WKContentRuleList]] = [:]
        guard let store else { return filters }
        for source in Source.allCases where !loaded.contains(source) {
            if let edition = edition(for: source), let lists = await cached(edition, source: source, store: store) {
                filters[source] = lists
                continue
            }
            guard compiling else { continue }
            for file in [fetchedFile(source), bundled[source]].compactMap({ $0 }) {
                let prepared = await Task.detached(priority: .utility) {
                    guard let data = try? Data(contentsOf: file) else { return nil as Prepared? }
                    return Self.prepare(data)
                }.value
                if let prepared, let lists = try? await compileAndActivate(prepared, source: source, store: store) {
                    filters[source] = lists
                    break
                }
            }
        }
        return filters
    }

    /// Activate only complete editions. The previous rules and source file survive either kind of failure.
    func refresh() async -> [Source: [WKContentRuleList]] {
        let checked = now().timeIntervalSince1970
        guard let store, checked - defaults.double(forKey: Self.checkedKey) > 86_400 else { return [:] }
        defaults.set(checked, forKey: Self.checkedKey)
        var updated: [Source: [WKContentRuleList]] = [:]
        for source in Source.allCases {
            guard !Task.isCancelled, let data = try? await fetch(source.address) else { continue }
            let installed = edition(for: source)?.version
            let prepared = await Task.detached(priority: .utility) { Self.prepare(data, replacing: installed) }.value
            if let prepared, let lists = try? await compileAndActivate(prepared, source: source, store: store, downloaded: data) {
                updated[source] = lists
            }
        }
        return updated
    }

    func builtInRules(_ json: String) async throws -> WKContentRuleList {
        guard let store else { throw CocoaError(.fileWriteUnknown) }
        let id = "dev.kil.xenon.shields." + Self.digest(Data(json.utf8))
        if let cached = try? await store.contentRuleList(forIdentifier: id) { return cached }
        guard let list = try await compiler(store, id, json) else { throw CocoaError(.fileWriteUnknown) }
        let previous = defaults.string(forKey: Self.shieldsKey) ?? "dev.kil.xenon.shields"
        defaults.set(id, forKey: Self.shieldsKey)
        if previous != id { try? await store.removeContentRuleList(forIdentifier: previous) }
        return list
    }

    private struct Edition {
        let version: String
        let count: Int

        func identifier(for source: Source, part: Int) -> String {
            "dev.kil.xenon.filters.\(source.rawValue).\(version).\(part)"
        }
    }

    private struct Prepared: Sendable {
        let version: String
        let rules: [String]
    }

    private nonisolated static func prepare(_ data: Data, replacing installed: String? = nil) -> Prepared? {
        guard let text = String(data: data, encoding: .utf8), text.hasPrefix("[Adblock") else { return nil }
        let version = FilterListConverter.version(of: text) ?? digest(data)
        guard version != installed else { return nil }
        let rules = FilterListConverter.ruleLists(from: text).lists
        guard !rules.isEmpty else { return nil }
        return Prepared(version: version, rules: rules)
    }

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func edition(for source: Source) -> Edition? {
        guard let parts = defaults.stringArray(forKey: source.compiledKey),
              parts.count == 2, let count = Int(parts[1]), count > 0 else { return nil }
        return Edition(version: parts[0], count: count)
    }

    private func fetchedFile(_ source: Source) -> URL { directory.appending(path: source.rawValue + ".txt") }

    private func cached(_ edition: Edition, source: Source, store: WKContentRuleListStore) async -> [WKContentRuleList]? {
        var lists: [WKContentRuleList] = []
        for part in 0..<edition.count {
            guard let list = try? await store.contentRuleList(forIdentifier: edition.identifier(for: source, part: part))
            else { return nil }
            lists.append(list)
        }
        return lists
    }

    private func compileAndActivate(
        _ prepared: Prepared, source: Source, store: WKContentRuleListStore, downloaded: Data? = nil
    ) async throws -> [WKContentRuleList] {
        let edition = Edition(version: prepared.version, count: prepared.rules.count)
        var lists: [WKContentRuleList] = []
        do {
            for (part, json) in prepared.rules.enumerated() {
                try Task.checkCancellation()
                guard let list = try await compiler(store, edition.identifier(for: source, part: part), json)
                else { throw CocoaError(.fileWriteUnknown) }
                lists.append(list)
            }
            if let downloaded {
                let file = fetchedFile(source)
                try await Task.detached(priority: .utility) {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try downloaded.write(to: file, options: .atomic)
                }.value
            }
        } catch {
            await remove(edition, source: source, store: store)
            throw error
        }
        let previous = self.edition(for: source)
        defaults.set([edition.version, String(edition.count)], forKey: source.compiledKey)
        if let previous, previous.version != edition.version { await remove(previous, source: source, store: store) }
        return lists
    }

    private func remove(_ edition: Edition, source: Source, store: WKContentRuleListStore) async {
        for part in 0..<edition.count {
            try? await store.removeContentRuleList(forIdentifier: edition.identifier(for: source, part: part))
        }
    }

    private nonisolated static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
