import Foundation

/// The icons of sites the user has visited, kept on the device one file a site.
public struct SiteIconStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func data(for site: String) -> Data? {
        try? Data(contentsOf: file(for: site))
    }

    public func keep(_ data: Data, for site: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(for: site), options: .atomic)
    }

    /// Icons say where the user has been, so they go with the history.
    public func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A site is a host and maybe a port; anything else in its name is spelt out, so that no name leaves the
    /// directory.
    private func file(for site: String) -> URL {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return directory.appending(path: "icon-" + (site.addingPercentEncoding(withAllowedCharacters: safe) ?? ""))
    }
}
