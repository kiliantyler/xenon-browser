import Foundation

/// What changed in a version of Xenon, as Xenon's site tells it.
public enum ReleaseNotes {
    /// The page of what changed in `version`. The release of each version publishes its own.
    public static func page(_ version: String) -> URL {
        URL(string: "https://xenonbrowser.com/changelog")!.appending(path: version)
    }

    /// Whether the notes of the `running` version are owed to whoever opens Xenon: after an update, and not on
    /// a first launch. `last` is the version that ran before, which a Xenon older than this question never
    /// wrote down, so `usedBefore` tells its update from a first launch.
    public static func owed(running: String, last: String?, usedBefore: Bool) -> Bool {
        last.map { $0 != running } ?? usedBefore
    }
}
