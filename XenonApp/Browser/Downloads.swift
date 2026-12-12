import Foundation
import WebKit

/// Files the web views download, kept in the app's Documents/Downloads folder, which Files also shows.
@MainActor
final class DownloadStore: NSObject, ObservableObject {
    struct Transfer: Identifiable {
        let id = UUID()
        var name: String
        let download: WKDownload
        var destination: URL?
        var failure: String?
        var finishing = false

        @MainActor var retryRequest: URLRequest? {
            guard let request = download.originalRequest, request.httpMethod == "GET",
                  ["http", "https"].contains(request.url?.scheme?.lowercased() ?? "") else { return nil }
            return request
        }
    }

    @Published private(set) var transfers: [Transfer] = []
    @Published private(set) var files: [URL] = []
    @Published var completed: URL?
    static let folder = URL.documentsDirectory.appending(path: "Downloads")
    private let disk: DownloadFiles
    private var inventoryRequested = false
    private var inventoryGeneration = 0

    init(directory: URL = DownloadStore.folder) {
        disk = DownloadFiles(directory: directory)
        super.init()
    }

    func track(_ download: WKDownload) {
        let name = download.originalRequest?.url?.lastPathComponent ?? ""
        transfers.append(Transfer(name: name.isEmpty ? "Download" : name, download: download))
        completed = nil
        download.delegate = self
    }

    func cancel(_ item: Transfer) {
        guard let index = transfers.firstIndex(where: { $0.id == item.id }) else { return }
        guard !transfers[index].finishing else { return }
        let removed = transfers.remove(at: index)
        guard removed.failure == nil else { return }
        removed.download.cancel { [weak self] _ in self?.release(removed.destination) }
    }

    func retry(_ item: Transfer) {
        guard item.failure != nil, let request = item.retryRequest,
              let index = transfers.firstIndex(where: { $0.id == item.id }) else { return }
        transfers.remove(at: index)
        // A closed tab must never turn a private request into a regular navigation.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = item.download.webView ?? WKWebView(frame: .zero, configuration: config)
        view.startDownload(using: request) { [weak self, view] download in
            self?.track(download)
            withExtendedLifetime(view) {}
        }
    }

    func refresh() async {
        inventoryRequested = true
        inventoryGeneration += 1
        let generation = inventoryGeneration
        let found = await disk.inventory()
        if generation == inventoryGeneration { files = found }
    }

    func delete(_ file: URL) async {
        if completed == file { completed = nil }
        await disk.delete(file)
        await refresh()
    }

    private func release(_ destination: URL?) {
        guard let destination else { return }
        Task {
            await disk.release(destination)
            if inventoryRequested { await refresh() }
        }
    }

    private func finish(_ download: WKDownload, error: (any Error)? = nil) {
        guard let index = transfers.firstIndex(where: { $0.download === download && $0.failure == nil }) else { return }
        let item = transfers[index]
        if let error {
            release(item.destination)
            transfers[index].failure = error.localizedDescription
            completed = nil
        } else if let file = item.destination {
            transfers[index].finishing = true
            Task {
                do {
                    try await disk.publish(file)
                    transfers.removeAll { $0.id == item.id }
                    completed = file
                    if inventoryRequested { await refresh() }
                } catch {
                    if let current = transfers.firstIndex(where: { $0.id == item.id }) {
                        transfers[current].finishing = false
                        transfers[current].failure = error.localizedDescription
                    }
                }
            }
        }
    }
}

extension DownloadStore: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        guard let index = transfers.firstIndex(where: { $0.download === download }) else { return nil }
        transfers[index].name = URL(filePath: suggestedFilename).lastPathComponent
        do {
            let (destination, temporary) = try await disk.reserve(suggestedFilename)
            // The user may have cancelled while the disk actor was reserving a name.
            guard let current = transfers.firstIndex(where: { $0.download === download && $0.failure == nil }) else {
                await disk.release(destination)
                return nil
            }
            transfers[current].name = destination.lastPathComponent
            transfers[current].destination = destination
            return temporary
        } catch {
            finish(download, error: error)
            return nil
        }
    }

    func downloadDidFinish(_ download: WKDownload) { finish(download) }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        finish(download, error: error)
    }
}

/// Keeps filesystem operations and in-flight filename reservations in one serial executor.
private actor DownloadFiles {
    let directory: URL
    private var reserved: [URL: URL] = [:]

    init(directory: URL) { self.directory = directory }

    func inventory() -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        let dated: [(file: URL, date: Date)] = found.filter { reserved[$0] == nil }.map { file in
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return (file: file, date: date)
        }
        let sorted = dated.sorted { left, right in
            if left.date == right.date { return left.file.lastPathComponent < right.file.lastPathComponent }
            return left.date > right.date
        }
        return sorted.map(\.file)
    }

    func delete(_ file: URL) {
        guard file.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
              reserved[file] == nil else { return }
        try? FileManager.default.removeItem(at: file)
    }

    func reserve(_ suggestedFilename: String) throws -> (URL, URL) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The server names the file; only its last path component is trusted.
        let name = URL(filePath: suggestedFilename).lastPathComponent
        let wanted = directory.appending(path: name.isEmpty || name == "/" || name == "." || name == ".." ? "Download" : name)
        var destination = wanted
        var copy = 2
        while reserved[destination] != nil || FileManager.default.fileExists(atPath: destination.path) {
            let stem = wanted.deletingPathExtension().lastPathComponent + " \(copy)"
            destination = directory.appending(path: stem)
            if !wanted.pathExtension.isEmpty { destination.appendPathExtension(wanted.pathExtension) }
            copy += 1
        }
        // WebKit can leave a truncated file at its destination on failure. Publish
        // atomically only after success, without ever deleting a Files user's file.
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        reserved[destination] = temporary
        return (destination, temporary)
    }

    func publish(_ destination: URL) throws {
        guard let temporary = reserved[destination] else { throw CocoaError(.fileNoSuchFile) }
        defer { release(destination) }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    func release(_ destination: URL) {
        if let temporary = reserved.removeValue(forKey: destination) {
            try? FileManager.default.removeItem(at: temporary)
        }
    }
}
