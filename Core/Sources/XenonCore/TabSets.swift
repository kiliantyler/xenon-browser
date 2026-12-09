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

    /// The tab that takes over when the one at `index` closes: the next of its own set, else the one before.
    public static func successor(closing index: Int, in sets: [TabSet]) -> Int? {
        guard sets.indices.contains(index) else { return nil }
        let same = sets.indices.filter { $0 != index && sets[$0] == sets[index] }
        return same.first { $0 > index } ?? same.last
    }
}
