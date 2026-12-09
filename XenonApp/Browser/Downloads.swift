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
    private var running: [ObjectIdentifier: UUID] = [:]

    override init() {
        super.init()
        refresh()
    }

    func track(_ download: WKDownload) { download.delegate = self }

    func refresh() {
        let found = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        files = found.sorted { Self.created($0) > Self.created($1) }
    }

    func delete(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        refresh()
    }

    private static func created(_ file: URL) -> Date {
        (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    private func finish(_ download: WKDownload) {
        let id = running.removeValue(forKey: ObjectIdentifier(download))
        active.removeAll { $0.id == id }
        refresh()
    }
}

extension DownloadStore: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        // The server names the file; only its last path component is trusted.
        let name = URL(filePath: suggestedFilename).lastPathComponent
        let wanted = Self.folder.appending(path: name.isEmpty || name == "/" ? "Download" : name)
        var destination = wanted
        var copy = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            let stem = wanted.deletingPathExtension().lastPathComponent + " \(copy)"
            destination = Self.folder.appending(path: stem).appendingPathExtension(wanted.pathExtension)
            copy += 1
        }
        let item = Active(name: destination.lastPathComponent, progress: download.progress)
        running[ObjectIdentifier(download)] = item.id
        active.append(item)
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) { finish(download) }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        finish(download)
        lastError = error.localizedDescription
    }
}
