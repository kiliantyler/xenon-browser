import Foundation
import WebKit

/// Files the web views download, kept in the app's Documents/Downloads folder, which Files also shows.
@MainActor
final class DownloadStore: NSObject, ObservableObject {
    struct Active: Identifiable {
        let id = UUID()
        let name: String
        let progress: Progress
    }

    @Published private(set) var active: [Active] = []
    /// Finished downloads, newest first.
    @Published private(set) var files: [URL] = []
    @Published var lastError: String?

    static let folder = URL.documentsDirectory.appending(path: "Downloads")
    private let disk: DownloadFiles
    private var running: [ObjectIdentifier: (id: UUID, destination: URL)] = [:]
    private var inventoryRequested = false
    private var inventoryGeneration = 0

    init(directory: URL = DownloadStore.folder) {
        disk = DownloadFiles(directory: directory)
        super.init()
    }

    func track(_ download: WKDownload) { download.delegate = self }

    func refresh() async {
        inventoryRequested = true
        inventoryGeneration += 1
        let generation = inventoryGeneration
        let found = await disk.inventory()
        if generation == inventoryGeneration { files = found }
    }

    func delete(_ file: URL) async {
        await disk.delete(file)
        await refresh()
    }

    private func finish(_ download: WKDownload) {
        guard let finished = running.removeValue(forKey: ObjectIdentifier(download)) else { return }
        active.removeAll { $0.id == finished.id }
        Task {
            await disk.release(finished.destination)
            if inventoryRequested { await refresh() }
        }
    }
}

extension DownloadStore: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let destination: URL
        do {
            destination = try await disk.reserve(suggestedFilename)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
        let item = Active(name: destination.lastPathComponent, progress: download.progress)
        running[ObjectIdentifier(download)] = (item.id, destination)
        active.append(item)
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) { finish(download) }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        finish(download)
        lastError = error.localizedDescription
    }
}

/// Keeps filesystem operations and in-flight filename reservations in one serial executor.
private actor DownloadFiles {
    let directory: URL
    private var reserved: Set<URL> = []

    init(directory: URL) { self.directory = directory }

    func inventory() -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        let dated: [(file: URL, date: Date)] = found.filter { !reserved.contains($0) }.map { file in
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
              !reserved.contains(file) else { return }
        try? FileManager.default.removeItem(at: file)
    }

    func reserve(_ suggestedFilename: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The server names the file; only its last path component is trusted.
        let name = URL(filePath: suggestedFilename).lastPathComponent
        let wanted = directory.appending(path: name.isEmpty || name == "/" || name == "." || name == ".." ? "Download" : name)
        var destination = wanted
        var copy = 2
        while reserved.contains(destination) || FileManager.default.fileExists(atPath: destination.path) {
            let stem = wanted.deletingPathExtension().lastPathComponent + " \(copy)"
            destination = directory.appending(path: stem)
            if !wanted.pathExtension.isEmpty { destination.appendPathExtension(wanted.pathExtension) }
            copy += 1
        }
        reserved.insert(destination)
        return destination
    }

    func release(_ destination: URL) { reserved.remove(destination) }
}
