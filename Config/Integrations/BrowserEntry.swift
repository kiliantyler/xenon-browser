import Foundation

/// Only the receiving app can redeem a link. A URL handler sees a random receipt, never the address.
enum BrowserEntry {
    static var scheme: String { Bundle.main.infoDictionary?["XenonScheme"] as? String ?? "xenon" }
    static var group: String { "group.dev.kil." + scheme }
    static func link(_ path: String) -> URL { URL(string: "\(scheme)://\(path)")! }

    static func web(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    struct Favorite: Codable, Identifiable, Sendable {
        let id: UUID
        let title: String
    }

    enum Action: String, Codable, Sendable { case open, bookmark, reading }
    struct Receipt: Codable, Sendable {
        let action: Action
        let page: URL
        var date = Date.now
    }

    static func directory() throws -> URL {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw CocoaError(.fileNoSuchFile) }
        let folder = container.appending(path: "Incoming", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func submit(_ page: URL, action: Action) throws -> URL {
        guard web(page) else { throw URLError(.badURL) }
        let file = try directory().appending(path: UUID().uuidString).appendingPathExtension(action.rawValue)
        let data = try JSONEncoder().encode(Receipt(action: action, page: page))
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }

    static func read(_ file: URL) throws -> Receipt {
        let item = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: file))
        guard item.action.rawValue == file.pathExtension, web(item.page) else { throw URLError(.badURL) }
        return item
    }
}
