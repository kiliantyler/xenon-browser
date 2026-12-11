import Foundation
import OSLog
import UIKit
import XenonCore

/// Bounded in-memory diagnostic trace compiled only into `Xenon Dev` (`Config/Dev.xcconfig`) builds.
/// Compiled out completely in TestFlight and App Store release builds.
@MainActor
enum DiagnosticLog {
    #if XENON_DEV
    static let isEnabled = true
    private static let logger = Logger(subsystem: "dev.kil.xenon.dev", category: "diag")
    private static let start = Date()
    private static let maxEntries = 400
    private static var entries: [String] = []

    static var count: Int { entries.count }

    static func record(_ message: @autoclosure () -> String) {
        let elapsed = String(format: "%7.3fs", Date().timeIntervalSince(start))
        let line = "[\(elapsed)] \(message())"
        logger.notice("\(line, privacy: .public)")
        entries.append(line)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    static func clear() {
        entries.removeAll()
    }

    static func redacted(_ url: URL?, isPrivate: Bool) -> String {
        if isPrivate { return url == nil ? "nil" : "<private>" }
        return url.map(Kagi.withoutToken)?.absoluteString ?? "nil"
    }

    static func colorDesc(_ color: UIColor?) -> String {
        guard let color else { return "nil" }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return String(format: "rgba(%.0f,%.0f,%.0f,%.2f)", r * 255, g * 255, b * 255, a)
        }
        return color.description
    }

    static var text: String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let bundleURL = Bundle.main.url(forResource: "Changelog", withExtension: nil)
        let files = bundleURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }?.sorted() ?? []
        let header = [
            "Xenon \(BrowserStore.version) (\(build)) | iOS \(os)",
            "Changelog dir: \(bundleURL != nil) files=\(files)",
            "---"
        ]
        return (header + entries).joined(separator: "\n")
    }
    #else
    static let isEnabled = false
    static var count: Int { 0 }
    static var text: String { "" }

    @inlinable
    static func record(_ message: @autoclosure () -> String) {}

    @inlinable
    static func clear() {}

    @inlinable
    static func redacted(_ url: URL?, isPrivate: Bool) -> String { "" }

    @inlinable
    static func colorDesc(_ color: UIColor?) -> String { "" }
    #endif
}
