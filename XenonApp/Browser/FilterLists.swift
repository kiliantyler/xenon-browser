import Combine
import CryptoKit
import WebKit
import XenonCore

/// One selected set per profile. A filter shared by two sources must survive either one being switched off.
@MainActor
final class FilterLists: ObservableObject {
    struct Source: Decodable, Identifiable, Sendable {
        enum Group: String, Decodable, CaseIterable, Sendable {
            case ads = "Ads", trackers = "Trackers", security = "Security", annoyances = "Annoyances"

            func allowed(by settings: PrivacySettings) -> Bool {
                switch self {
                case .ads: settings.blockAds
                case .trackers: settings.blockTrackers
                case .security, .annoyances: true
                }
            }
        }

        let id: String
        let name: String
        let group: Group
        let address: URL
        let defaultOn: Bool
    }

    struct Edition: Codable, Sendable {
        let version: String
        let updated: Date
        let digest: String
    }

    private struct Snapshot: Codable, Sendable {
        var editions: [String: Edition] = [:]
        var selection: [String] = []
        var missing = Set<String>()
        var identifier = ""
        var owners: [[String]] = []
        var count: Int { owners.count }
    }

    typealias Part = (sources: [String], list: WKContentRuleList)
    typealias Compiler = @MainActor (WKContentRuleListStore, String, String) async throws -> WKContentRuleList?
    private static let choicesKey = "xenon.filters.choices"
    private static let checkedKey = "xenon.filters.checked"
    private static let shieldsKey = "xenon.filters.shields"
    // Older compiled parts omitted exceptions shared by several sources. Rebuild from local text once.
    private nonisolated static let identifierPrefix = "dev.kil.xenon.filters.v2."
    private static let snapshotKey = "xenon.filters.snapshot"
    private let defaults: UserDefaults
    private let directory: URL
    private let bundled: [String: URL]?
    private let store: WKContentRuleListStore?
    private let now: () -> Date
    private let fetch: (URL) async throws -> Data
    private let saveDownloads: @MainActor ([String: Data], URL) async throws -> Void
    private let lookup: @MainActor (WKContentRuleListStore, String) async throws -> WKContentRuleList?
    private let removeList: @MainActor (WKContentRuleListStore, String) async throws -> Void
    private let compiler: Compiler
    @Published private(set) var sources: [Source] = []
    @Published private(set) var pending = Set<String>()
    @Published private(set) var failed = Set<String>()
    @Published private var snapshot: Snapshot
    @Published private var choices: [String: Bool]
    var didCommit: (([Part]) -> Void)?
    private var revision = 0
    private var operation: Task<[Part]?, Never>?

    init(
        defaults: UserDefaults = .standard,
        directory: URL = URL.applicationSupportDirectory.appending(path: "FilterLists"),
        bundled: [String: URL]? = nil,
        store: WKContentRuleListStore? = .default(),
        now: @escaping () -> Date = { .now },
        fetch: @escaping (URL) async throws -> Data = FilterLists.download,
        saveDownloads: @escaping @MainActor ([String: Data], URL) async throws -> Void = {
            try await FilterLists.save($0, in: $1)
        },
        lookup: @escaping @MainActor (WKContentRuleListStore, String) async throws -> WKContentRuleList? = {
            try await $0.contentRuleList(forIdentifier: $1)
        },
        removeList: @escaping @MainActor (WKContentRuleListStore, String) async throws -> Void = {
            try await $0.removeContentRuleList(forIdentifier: $1)
        },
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
        self.saveDownloads = saveDownloads
        self.lookup = lookup
        self.removeList = removeList
        self.compiler = compiler
        choices = defaults.dictionary(forKey: Self.choicesKey) as? [String: Bool] ?? [:]
        snapshot = defaults.data(forKey: Self.snapshotKey).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } ?? Snapshot()
    }

    func isEnabled(_ source: Source) -> Bool { choices[source.id] ?? source.defaultOn }
    func edition(for source: Source) -> Edition? { snapshot.editions[source.id] }

    func compiledVersions() -> [String: String] {
        snapshot.editions.filter { snapshot.selection.contains($0.key) && !snapshot.missing.contains($0.key) }.mapValues(\.version)
    }

    private func selected(_ settings: PrivacySettings) -> [Source] {
        sources.filter { isEnabled($0) && $0.group.allowed(by: settings) }
    }

    func matchesSelection(_ settings: PrivacySettings) -> Bool {
        snapshot.selection == selected(settings).map(\.id)
    }

    /// Restore the last complete selection before navigation. Missing lists compile while pages load.
    @discardableResult
    func load(compiling: Bool = true, settings: PrivacySettings = .init()) async -> [Part] {
        guard let store else { return [] }
        let request = revision
        if sources.isEmpty {
            sources = await Task.detached(priority: .utility) {
                guard let file = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "FilterLists"),
                      let data = try? Data(contentsOf: file) else { return [] }
                return (try? JSONDecoder().decode([Source].self, from: data)) ?? []
            }.value
        }
        guard request == revision else { return [] }
        let saved = snapshot
        if saved.identifier.hasPrefix(Self.identifierPrefix), matchesSelection(settings), saved.count > 0 {
            var cached: [Part] = []
            for part in 0..<saved.count {
                guard let list = try? await lookup(store, "\(saved.identifier).\(part)") else { break }
                guard request == revision else { return [] }
                cached.append((saved.owners[part], list))
            }
            if cached.count == saved.count {
                failed = saved.missing
                didCommit?(cached)
                return cached
            }
        }
        guard compiling, request == revision else { return [] }
        return await rebuild(settings).value ?? []
    }

    @discardableResult
    func refresh(settings: PrivacySettings = .init()) async -> [Part]? {
        let checked = now().timeIntervalSince1970
        guard checked - defaults.double(forKey: Self.checkedKey) > 86_400 else { return nil }
        defaults.set(checked, forKey: Self.checkedKey)
        return await rebuild(settings, downloading: Set(selected(settings).map(\.id))).value
    }

    func activeRules(_ parts: [Part], settings: PrivacySettings) -> [WKContentRuleList] {
        let enabled = Set(selected(settings).map(\.id))
        return parts.compactMap { enabled.isDisjoint(with: $0.sources) ? nil : $0.list }
    }

    func setEnabled(_ enabled: Bool, for source: Source) {
        choices[source.id] = enabled
        defaults.set(choices, forKey: Self.choicesKey)
        failed.remove(source.id)
        pending.insert(source.id)
    }

    /// Invalidate old work in the same actor turn as the edit. Only the worker waits for prior WebKit writes.
    @discardableResult
    func rebuild(_ settings: PrivacySettings, downloading: Set<String> = []) -> Task<[Part]?, Never> {
        revision += 1
        let request = revision
        let previous = operation
        previous?.cancel()
        let selection = selected(settings)
        let requested = downloading.union(pending)
        let task = Task<[Part]?, Never> {
            _ = await previous?.value
            let result = await update(selection, downloading: requested)
            guard request == revision else { return nil }
            operation = nil
            pending.removeAll()
            return result
        }
        operation = task
        return task
    }

    private func update(_ selection: [Source], downloading: Set<String>) async -> [Part]? {
        guard !Task.isCancelled, let store else { return nil }
        var downloads: [String: Data] = [:]
        for source in selection where downloading.contains(source.id) {
            guard !Task.isCancelled else { return nil }
            downloads[source.id] = try? await fetch(source.address)
        }
        guard !Task.isCancelled else { return nil }
        let old = snapshot
        let prepared = await Self.prepare(selection, downloaded: downloads, bundled: bundled,
                                          directory: directory, previous: old, date: now(), refreshing: !downloading.isEmpty)
        guard !Task.isCancelled else { return nil }
        let next = prepared.snapshot
        failed = next.missing
        if !downloading.isEmpty, old.identifier == next.identifier { return nil }
        guard next.selection.count == next.missing.count || !prepared.rules.isEmpty else {
            failed.formUnion(next.selection)
            return nil
        }
        let lists: [Part]
        do {
            lists = try await Self.compile(prepared, store: store, compiler: compiler)
            try Task.checkCancellation()
            if !prepared.accepted.isEmpty {
                try await saveDownloads(prepared.accepted, directory)
                try Task.checkCancellation()
            }
        } catch {
            if old.identifier != next.identifier { await remove(next, from: store) }
            if !Task.isCancelled { failed.formUnion(downloading) }
            return nil
        }
        snapshot = next
        defaults.set(try? JSONEncoder().encode(next), forKey: Self.snapshotKey)
        // Activation belongs to this commit. Cleanup can outlive the request that produced it.
        didCommit?(lists)
        if old.identifier != next.identifier { await remove(old, from: store) }
        return lists
    }

    // Drive the batch off the UI actor. Only the asynchronous WebKit submission needs MainActor.
    @concurrent private static func compile(
        _ prepared: Prepared, store: WKContentRuleListStore, compiler: @escaping Compiler
    ) async throws -> [Part] {
        var lists: [Part] = []
        for (part, json) in prepared.rules.enumerated() {
            try Task.checkCancellation()
            guard let list = try await compiler(store, "\(prepared.snapshot.identifier).\(part)", json)
            else { throw CocoaError(.fileWriteUnknown) }
            lists.append((prepared.snapshot.owners[part], list))
        }
        return lists
    }

    private struct Prepared: Sendable {
        var snapshot: Snapshot
        var accepted: [String: Data] = [:]
        var rules: [String] = []
    }

    @concurrent private static func prepare(
        _ selection: [Source], downloaded: [String: Data], bundled: [String: URL]?,
        directory: URL, previous: Snapshot, date: Date, refreshing: Bool
    ) async -> Prepared {
        var result = Prepared(snapshot: Snapshot(editions: previous.editions, selection: selection.map(\.id)))
        var texts: [String] = []
        var identities: [String] = []
        for source in selection {
            let id = source.id
            let local = directory.appending(path: id + ".txt")
            let fallback = bundled == nil
                ? Bundle.main.url(forResource: id, withExtension: "txt", subdirectory: "FilterLists") : bundled?[id]
            let download = downloaded[id].flatMap(validText)
            let text = download ?? (try? Data(contentsOf: local)).flatMap(validText)
                ?? fallback.flatMap { try? Data(contentsOf: $0) }.flatMap(validText)
            guard let text else { result.snapshot.missing.insert(id); continue }
            let hash = digest(Data(text.utf8))
            if previous.editions[id]?.digest != hash {
                let version = FilterListConverter.version(of: text) ?? String(hash.prefix(10))
                result.snapshot.editions[id] = Edition(version: version, updated: date, digest: hash)
                if download != nil { result.accepted[id] = downloaded[id] }
            }
            identities.append(id + ":" + hash)
            texts.append(text)
        }
        result.snapshot.identifier = identifierPrefix + digest(Data(identities.joined(separator: ",").utf8))
        if refreshing && result.snapshot.identifier == previous.identifier { return result }
        let owners = selection.filter { !result.snapshot.missing.contains($0.id) }
        for converted in FilterListConverter.ruleLists(from: texts) {
            let ids = converted.owners.map { owners[$0].id }
            result.rules.append(contentsOf: converted.lists)
            result.snapshot.owners.append(contentsOf: repeatElement(ids, count: converted.lists.count))
        }
        return result
    }

    private nonisolated static func validText(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8),
              text.hasPrefix("[Adblock") || text.hasPrefix("! Title: ") || text.hasPrefix("! Checksum: "),
              text.split(whereSeparator: \.isNewline).contains(where: {
                  guard let first = $0.first(where: { !$0.isWhitespace }) else { return false }
                  return first != "!" && first != "["
              })
        else { return nil }
        return text
    }

    @concurrent private static func save(_ downloads: [String: Data], in directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (id, data) in downloads {
            try data.write(to: directory.appending(path: id + ".txt"), options: .atomic)
        }
    }

    private func remove(_ snapshot: Snapshot, from store: WKContentRuleListStore) async {
        for part in 0..<snapshot.count {
            try? await removeList(store, "\(snapshot.identifier).\(part)")
        }
    }

    func builtInRules(_ json: String) async throws -> WKContentRuleList {
        guard let store else { throw CocoaError(.fileWriteUnknown) }
        let id = "dev.kil.xenon.shields." + Self.digest(Data(json.utf8))
        if let cached = try? await lookup(store, id) { return cached }
        guard let list = try await compiler(store, id, json) else { throw CocoaError(.fileWriteUnknown) }
        let previous = defaults.string(forKey: Self.shieldsKey) ?? "dev.kil.xenon.shields"
        defaults.set(id, forKey: Self.shieldsKey)
        if previous != id { try? await removeList(store, previous) }
        return list
    }

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
