import Foundation
import UserNotifications
import WebKit

/// Files the web views download, kept in the app's Documents/Downloads folder, which Files also shows.
@MainActor
final class DownloadStore: NSObject, ObservableObject {
    struct Transfer: Identifiable {
        let id = UUID()
        var name: String
        var download: WKDownload?
        var background: URLSessionDownloadTask?
        var original: URL?
        var fromForm = false
        @MainActor var progress: Progress? { background?.progress ?? download?.progress }
        var destination: URL?
        var failure: String?
        var finishing = false

        @MainActor var retryRequest: URLRequest? {
            if let original { return URLRequest(url: original) }
            guard !fromForm, let request = download?.originalRequest, request.httpMethod == "GET",
                  ["http", "https"].contains(request.url?.scheme?.lowercased() ?? "") else { return nil }
            return request
        }
    }

    @Published private(set) var transfers: [Transfer] = []
    @Published private(set) var files: [URL] = []
    @Published var completed: URL?
    static let folder = URL.documentsDirectory.appending(path: "Downloads")
    private let disk: DownloadFiles
    private let sessionID: String
    private let journal: UserDefaults?
    private var cancelled = Set<Int>()
    private var publishing = 0
    private var eventsFinished = false
    var backgroundCompletion: (() -> Void)? { didSet { finishEvents() } }
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: sessionID)
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private var inventoryRequested = false
    private var inventoryGeneration = 0

    init(directory: URL = DownloadStore.folder) {
        disk = DownloadFiles(directory: directory)
        let persistent = directory == Self.folder
        sessionID = (Bundle.main.bundleIdentifier ?? "Xenon") + ".downloads." + (persistent ? "main" : UUID().uuidString)
        journal = persistent ? .standard : nil
        super.init()
    }

    /// Reconnect to system-owned transfers without submitting another request.
    func reconnect() {
        guard let journal else { return }
        for (address, message) in journal.dictionary(forKey: sessionID) as? [String: String] ?? [:] {
            guard let url = URL(string: address), BrowserEntry.web(url) else { continue }
            transfers.append(Transfer(name: url.lastPathComponent, original: url, failure: message))
        }
        Task {
            for case let task as URLSessionDownloadTask in await session.allTasks where task.state == .running {
                _ = attach(task)
            }
        }
    }

    private func rememberFailures() {
        var failures: [String: String] = [:]
        for item in transfers {
            if let url = item.original, let failure = item.failure { failures[url.absoluteString] = failure }
        }
        journal?.set(failures, forKey: sessionID)
    }

    /// Decide before WebKit sends the request. A form, authenticated page, or response already
    /// being downloaded stays with WebKit. Never copy a tab's headers into a system session.
    func begin(_ request: URLRequest, in view: WKWebView) async -> Bool {
        guard request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil,
              let url = request.url, BrowserEntry.web(url), url.query == nil, url.fragment == nil,
              url.scheme == "https" || url.host == "127.0.0.1",
              request.value(forHTTPHeaderField: "Authorization") == nil,
              request.value(forHTTPHeaderField: "Cookie") == nil,
              let host = url.host?.lowercased() else { return false }
        let cookies = await view.configuration.websiteDataStore.httpCookieStore.allCookies()
        guard !cookies.contains(where: {
            let domain = $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == domain || host.hasSuffix("." + domain)
        }) else { return false }
        start(url)
        return true
    }

    private func start(_ url: URL) {
        let task = session.downloadTask(with: url)
        _ = attach(task)
        completed = nil
        task.resume()
    }

    private func attach(_ task: URLSessionDownloadTask) -> Int? {
        guard !cancelled.contains(task.taskIdentifier), let url = task.originalRequest?.url else { return nil }
        if let index = transfers.firstIndex(where: { $0.background?.taskIdentifier == task.taskIdentifier }) { return index }
        let name = url.lastPathComponent
        transfers.append(Transfer(name: name.isEmpty ? "Download" : name, background: task, original: url))
        return transfers.count - 1
    }

    func track(_ download: WKDownload, fromForm: Bool = false) {
        let name = download.originalRequest?.url?.lastPathComponent ?? ""
        transfers.append(Transfer(name: name.isEmpty ? "Download" : name, download: download, fromForm: fromForm))
        completed = nil
        download.delegate = self
    }

    func cancel(_ item: Transfer) {
        guard let index = transfers.firstIndex(where: { $0.id == item.id }) else { return }
        guard !transfers[index].finishing else { return }
        let removed = transfers.remove(at: index)
        guard removed.failure == nil else { rememberFailures(); return }
        if let task = removed.background {
            cancelled.insert(task.taskIdentifier)
            task.cancel()
        }
        removed.download?.cancel { [weak self] _ in self?.release(removed.destination) }
    }

    func retry(_ item: Transfer) {
        guard item.failure != nil, let request = item.retryRequest,
              let index = transfers.firstIndex(where: { $0.id == item.id }) else { return }
        transfers.remove(at: index)
        if let url = item.original {
            rememberFailures()
            start(url)
            return
        }
        // A closed tab must never turn a private request into a regular navigation.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = item.download?.webView ?? WKWebView(frame: .zero, configuration: config)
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

    private func finishEvents() {
        guard eventsFinished, publishing == 0, let completion = backgroundCompletion else { return }
        eventsFinished = false
        backgroundCompletion = nil
        completion()
    }

    private func receive(_ task: URLSessionDownloadTask, result: Result<URL, Error>) {
        guard let index = attach(task), !transfers[index].finishing, transfers[index].failure == nil else {
            if case .success(let file) = result { Task { await disk.discard(file) } }
            return
        }
        let id = transfers[index].id
        let name = task.response?.suggestedFilename ?? transfers[index].name
        transfers[index].finishing = true
        publishing += 1
        Task {
            defer { publishing -= 1; finishEvents() }
            do {
                let file = try await disk.publishBackground(result.get(), name: name)
                transfers.removeAll { $0.id == id }
                completed = file
                if inventoryRequested { await refresh() }
                if journal != nil { await notify() }
            } catch {
                guard let current = transfers.firstIndex(where: { $0.id == id }) else { return }
                transfers[current].finishing = false
                transfers[current].failure = error.localizedDescription
                rememberFailures()
            }
        }
    }

    private func notify() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = "Download complete"
        content.body = "Your file is available in Downloads."
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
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

extension DownloadStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // The delegate queue owns the temporary file only until this callback returns.
        let result = Result<URL, Error> {
            guard let response = downloadTask.response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode) else { throw URLError(.badServerResponse) }
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: file)
            return file
        }
        DispatchQueue.main.async { self.receive(downloadTask, result: result) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let task = task as? URLSessionDownloadTask else { return }
        DispatchQueue.main.async {
            if self.cancelled.remove(task.taskIdentifier) == nil, let error { self.receive(task, result: .failure(error)) }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.eventsFinished = true
            self.finishEvents()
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

    func discard(_ file: URL) { try? FileManager.default.removeItem(at: file) }

    func publishBackground(_ file: URL, name: String) throws -> URL {
        defer { discard(file) }
        let (destination, temporary) = try reserve(name)
        defer { release(destination) }
        try FileManager.default.moveItem(at: file, to: temporary)
        try publish(destination)
        return destination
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
