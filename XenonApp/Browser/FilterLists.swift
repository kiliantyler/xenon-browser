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
        // A failed update can still have a complete, working fallback.
        var rejected: Set<String>?
        var failures: Set<String> { missing.union(rejected ?? []) }
        var identifier = ""
        var owners: [[String]] = []
        var count: Int { owners.count }
    }

    typealias Part = (sources: [String], list: WKContentRuleList)
    typealias Compiler = @MainActor (WKContentRuleListStore, String, String) async throws -> WKContentRuleList?
    private static let choicesKey = "xenon.filters.choices"
    private static let checkedKey = "xenon.filters.checked"
    private static let shieldsKey = "xenon.filters.shields"
    // Recheck older caches that could include editions without any supported rules.
    private nonisolated static let identifierPrefix = "dev.kil.xenon.filters.v3."
    private static let snapshotKey = "xenon.filters.snapshot"
    private let defaults: UserDefaults
    private let directory: URL
    private let bundled: [String: URL]?
    private let store: WKContentRuleListStore?
    private let now: () -> Date
    private let fetch: (URL) async throws -> Data
    private let compiler: Compiler
    @Published private(set) var sources: [Source] = []
    @Published private(set) var pending = Set<String>()
    @Published private(set) var failed = Set<String>()
    @Published private var snapshot: Snapshot
    @Published private var choices: [String: Bool]
    // A saved snapshot alone is no proof of coverage after a cold cache miss.
    private var liveOwners = Set<String>()
    private var revision = 0
    private var operation: Task<[Part]?, Never>?

    init(
        defaults: UserDefaults = .standard,
        directory: URL = URL.applicationSupportDirectory.appending(path: "FilterLists"),
        bundled: [String: URL]? = nil,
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

    /// Restore the last complete selection before navigation. Missing lists compile while pages load.
    func load(compiling: Bool = true, settings: PrivacySettings = .init()) async -> [Part] {
        guard let store else { return [] }
        if sources.isEmpty {
            sources = await Task.detached(priority: .utility) {
                guard let file = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "FilterLists"),
                      let data = try? Data(contentsOf: file) else { return [] }
                return (try? JSONDecoder().decode([Source].self, from: data)) ?? []
            }.value
        }
        let selection = selected(settings)
        let saved = snapshot
        if saved.identifier.hasPrefix(Self.identifierPrefix), saved.selection == selection.map(\.id), saved.count > 0 {
            var cached: [Part] = []
            for part in 0..<saved.count {
                guard let list = try? await store.contentRuleList(forIdentifier: "\(saved.identifier).\(part)") else { break }
                cached.append((saved.owners[part], list))
            }
            if cached.count == saved.count {
                failed = saved.failures
                liveOwners = Set(saved.owners.joined())
                return cached
            }
        }
        guard compiling else { return [] }
        return await rebuild(settings) ?? []
    }

    func refresh(settings: PrivacySettings = .init()) async -> [Part]? {
        let checked = now().timeIntervalSince1970
        guard checked - defaults.double(forKey: Self.checkedKey) > 86_400 else { return nil }
        defaults.set(checked, forKey: Self.checkedKey)
        return await rebuild(settings, downloading: Set(selected(settings).map(\.id)))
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

    /// Supersede pending fetches, but wait for their WebKit writes before reusing any identifiers.
    func rebuild(_ settings: PrivacySettings, downloading: Set<String> = []) async -> [Part]? {
        revision += 1
        let request = revision
        let previous = operation
        previous?.cancel()
        let selection = selected(settings)
        let requested = downloading.union(pending)
        let task = Task {
            _ = await previous?.value
            return await update(selection, downloading: requested)
        }
        operation = task
        let result = await task.value
        guard request == revision else { return nil }
        operation = nil
        pending.removeAll()
        return result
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
        let date = now()
        var rejected: [String: Set<String>] = [:]
        while !Task.isCancelled {
            let prepared = await Self.prepare(selection, downloaded: downloads, bundled: bundled,
                                              directory: directory, previous: old, date: date,
                                              downloading: downloading, excluding: rejected)
            guard !Task.isCancelled else { return nil }
            let next = prepared.snapshot
            // Missing contains only selected sources that exhausted every fallback.
            // Keep the live set if even one of those sources still has working rules.
            // activeRules already excludes opted-out owners.
            if !liveOwners.isDisjoint(with: next.missing) {
                failed = next.failures
                return nil
            }
            if prepared.unchanged {
                // The working rules are unchanged, but a failed update or recovery changes Settings.
                publish(next)
                return nil
            }
            var invalid = prepared.unsupported
            var lists: [Part] = []
            if invalid.isEmpty {
                lists = await Self.compile(prepared, store: store, compiler: compiler)
                if lists.count < next.count {
                    if old.identifier != next.identifier { await remove(next, from: store) }
                    guard !Task.isCancelled else { return nil }
                    let owners = Set(next.owners[lists.count])
                    // Roll back new downloads before displacing a previously working co-owner.
                    let changed = owners.intersection(prepared.accepted.keys)
                    invalid = changed.isEmpty ? owners : changed
                }
            }
            if !invalid.isEmpty {
                // Every retry excludes at least one edition. Regroup from text so shared rules
                // and their exceptions reflect exactly the owners that remain.
                for id in invalid {
                    rejected[id, default: []].insert(next.editions[id]!.digest)
                }
                continue
            }
            do {
                try Task.checkCancellation()
                if !prepared.accepted.isEmpty {
                    try await Self.save(prepared.accepted, in: directory)
                }
            } catch {
                if old.identifier != next.identifier { await remove(next, from: store) }
                if !Task.isCancelled { failed = next.failures.union(prepared.accepted.keys) }
                return nil
            }
            liveOwners = Set(next.owners.joined())
            publish(next)
            if old.identifier != next.identifier { await remove(old, from: store) }
            return lists
        }
        return nil
    }

    private func publish(_ next: Snapshot) {
        failed = next.failures
        snapshot = next
        defaults.set(try? JSONEncoder().encode(next), forKey: Self.snapshotKey)
    }

    // The prefix length identifies the first rejected part. Never install a prefix.
    @concurrent private static func compile(
        _ prepared: Prepared, store: WKContentRuleListStore, compiler: @escaping Compiler
    ) async -> [Part] {
        var lists: [Part] = []
        for (part, json) in prepared.rules.enumerated() {
            guard !Task.isCancelled,
                  let list = try? await compiler(store, "\(prepared.snapshot.identifier).\(part)", json)
            else { break }
            lists.append((prepared.snapshot.owners[part], list))
        }
        return lists
    }

    private struct Prepared: Sendable {
        var snapshot: Snapshot
        var unchanged = false
        var unsupported = Set<String>()
        var accepted: [String: Data] = [:]
        var rules: [String] = []
    }

    @concurrent private static func prepare(
        _ selection: [Source], downloaded: [String: Data], bundled: [String: URL]?,
        directory: URL, previous: Snapshot, date: Date,
        downloading: Set<String>, excluding rejected: [String: Set<String>]
    ) async -> Prepared {
        var result = Prepared(snapshot: Snapshot(editions: previous.editions, selection: selection.map(\.id)))
        var failures = (previous.rejected ?? []).intersection(result.snapshot.selection).subtracting(downloading)
        failures.formUnion(rejected.keys)
        var texts: [String] = []
        var identities: [String] = []
        for source in selection {
            let id = source.id
            let local = directory.appending(path: id + ".txt")
            let fallback = bundled == nil
                ? Bundle.main.url(forResource: id, withExtension: "txt", subdirectory: "FilterLists") : bundled?[id]
            func candidate(_ data: Data?) -> (String, String)? {
                guard let data, let text = validText(data) else { return nil }
                let hash = digest(data)
                return rejected[id]?.contains(hash) == true ? nil : (text, hash)
            }
            let download = candidate(downloaded[id])
            if downloading.contains(id), download == nil { failures.insert(id) }
            guard let (text, hash) = download ?? candidate(try? Data(contentsOf: local))
                ?? fallback.flatMap({ candidate(try? Data(contentsOf: $0)) })
            else { result.snapshot.missing.insert(id); continue }
            if previous.editions[id]?.digest != hash {
                let version = FilterListConverter.version(of: text) ?? String(hash.prefix(10))
                result.snapshot.editions[id] = Edition(version: version, updated: date, digest: hash)
                if download != nil { result.accepted[id] = downloaded[id] }
            }
            identities.append(id + ":" + hash)
            texts.append(text)
        }
        result.snapshot.identifier = identifierPrefix + digest(Data(identities.joined(separator: ",").utf8))
        result.snapshot.rejected = failures
        if !downloading.isEmpty, result.snapshot.identifier == previous.identifier,
           result.snapshot.selection == previous.selection {
            result.unchanged = true
            result.snapshot.owners = previous.owners
            return result
        }
        let owners = selection.filter { !result.snapshot.missing.contains($0.id) }
        for converted in FilterListConverter.ruleLists(from: texts) {
            let ids = converted.owners.map { owners[$0].id }
            result.rules.append(contentsOf: converted.lists)
            result.snapshot.owners.append(contentsOf: repeatElement(ids, count: converted.lists.count))
        }
        result.unsupported = Set(owners.map(\.id)).subtracting(result.snapshot.owners.joined())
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
            try? await store.removeContentRuleList(forIdentifier: "\(snapshot.identifier).\(part)")
        }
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

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
