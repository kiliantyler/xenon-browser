import Foundation
import os

/// Only listed suffixes count here. The PSL's implicit "*" for unknown endings
/// would make file names look like addresses again.
public final class PublicSuffixList: Sendable {
    private let rules: Set<String>

    init(_ text: String) {
        var rules = Set<String>()
        text.enumerateLines { line, _ in
            guard !line.hasPrefix("//"), let rule = line.split(whereSeparator: \.isWhitespace).first else { return }
            rules.insert(rule.lowercased())
        }
        self.rules = rules
    }

    /// URLComponents.host supplies Unicode labels, like the list itself.
    func suffix(of host: String) -> Substring? {
        // Bound the work even when a long dotted passage is pasted into the field.
        guard host.count <= 253 else { return nil }
        var candidate = host[...]
        while let dot = candidate.firstIndex(of: ".") {
            let parent = candidate[candidate.index(after: dot)...]
            if rules.contains("!" + candidate) { return parent }
            if rules.contains(String(candidate)) || rules.contains("*." + parent) { return candidate }
            candidate = parent
        }
        return rules.contains(String(candidate)) ? candidate : nil
    }

    /// The shared task starts once at launch. A resolver created during the read
    /// sees the result on its next lookup without ever waiting for the task.
    static let bundled = Source {
        Bundle.main.url(forResource: "public_suffix_list", withExtension: "dat")
    }

    public static func preload() { _ = bundled }

    struct Source: Sendable {
        private let published: OSAllocatedUnfairLock<PublicSuffixList?>
        let loading: Task<Void, Never>

        init(resource: @escaping @Sendable () async -> URL?) {
            let published = OSAllocatedUnfairLock<PublicSuffixList?>(initialState: nil)
            self.published = published
            loading = Task.detached {
                guard let url = await resource(),
                      let text = try? String(contentsOf: url, encoding: .utf8) else { return }
                let list = PublicSuffixList(text)
                published.withLock { $0 = list }
            }
        }

        var current: PublicSuffixList? { published.withLock { $0 } }
    }
}
