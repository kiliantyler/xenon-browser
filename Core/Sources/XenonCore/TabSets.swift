import Foundation

/// A named set of regular tabs with its own page in the tab overview.
public struct TabGroup: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// The tabs that share an overview page and a swipe order: the private ones, the ungrouped ones,
/// or the members of one group.
public struct TabSet: Hashable, Sendable {
    public let isPrivate: Bool
    public let group: UUID?

    public init(isPrivate: Bool, group: UUID?) {
        self.isPrivate = isPrivate
        self.group = isPrivate ? nil : group
    }

    /// With a search term, look across groups on this side of the browser.
    public func includes(_ candidate: TabSet, query: String, title: String, host: String?, groupName: String?) -> Bool {
        guard isPrivate == candidate.isPrivate else { return false }
        if query.isEmpty { return self == candidate }
        return [title, host, groupName].compactMap { $0 }.contains { $0.localizedStandardContains(query) }
    }

    /// The tab that takes over when the one at `index` closes: the next of its own set, else the one before.
    public static func successor(closing index: Int, in sets: [TabSet], survives: (Int) -> Bool = { _ in true }) -> Int? {
        guard sets.indices.contains(index) else { return nil }
        let set = sets[index]
        let following = sets.indices.dropFirst(index + 1)
        let preceding = sets.indices.prefix(index).reversed()
        return following.first { sets[$0] == set && survives($0) }
            ?? preceding.first { sets[$0] == set && survives($0) }
    }
}
