import Foundation

/// Turns a filter list in Adblock Plus syntax, such as EasyList, into rule lists WebKit compiles.
public enum FilterListConverter {
    /// WebKit parts with the same set of declaring sources.
    public struct RuleLists: Equatable, Sendable {
        public var owners: [Int]
        public var lists: [String]
        /// Filters WebKit has no rule for: scriptlets, redirects, procedural selectors and the like.
        public var skipped: Int
    }

    /// `text` as rule lists of at most `limit` rules, WebKit refusing a longer one.
    ///
    /// An exception only undoes the blocks of its own list, so every list of blocks ends with all of them.
    public static func ruleLists(from text: String, limit: Int = 50_000) -> RuleLists {
        ruleLists(from: [text], limit: limit).first ?? RuleLists(owners: [0], lists: [], skipped: 0)
    }

    /// A shared filter belongs to all the sources that declare it. Compile it once, and keep that
    /// part attached until its last owner is disabled, even if WebKit cannot compile a replacement.
    public static func ruleLists(from sources: [String], limit: Int = 50_000) -> [RuleLists] {
        var owners: [String: [Int]] = [:]
        var filters: [String] = []
        var exceptions = Array(repeating: [String](), count: sources.count)
        for (index, text) in sources.enumerated() {
            for line in text.split(whereSeparator: \.isNewline) {
                let filter = line.trimmingCharacters(in: .whitespaces)
                if filter.isEmpty || filter.hasPrefix("!") || filter.hasPrefix("[") { continue }
                guard owners[filter]?.last != index else { continue }
                if filter.hasPrefix("@@") {
                    exceptions[index].append(filter)
                } else if owners[filter] == nil {
                    filters.append(filter)
                }
                owners[filter, default: []].append(index)
            }
        }
        let groups = Dictionary(grouping: filters) { owners[$0]! }
        return groups.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { indices in
            // Every part needs its own exceptions. A shared block is exempt only when all owners allow it.
            let allowed = exceptions[indices[0]].filter { filter in
                indices.allSatisfy { owners[filter]!.contains($0) }
            }
            return convert(groups[indices]! + allowed, owners: indices, limit: limit)
        }
    }

    private static func convert(_ filters: [String], owners: [Int], limit: Int) -> RuleLists {
        var blocks: [Rule] = [], exceptions: [Rule] = [], hides: [Rule] = [], skipped = 0
        for filter in filters {
            guard filter.utf8.allSatisfy((0x20..<0x7F).contains), let rule = rule(for: filter) else {
                skipped += 1
                continue
            }
            switch rule.action {
            case "block": blocks.append(rule)
            case "css-display-none": hides.append(rule)
            default: exceptions.append(rule)
            }
        }
        let room = max(1, limit - exceptions.count)
        var lists = stride(from: 0, to: blocks.count, by: room).map {
            Array(blocks[$0..<min($0 + room, blocks.count)]) + exceptions
        }
        lists += stride(from: 0, to: hides.count, by: limit).map { Array(hides[$0..<min($0 + limit, hides.count)]) }
        return RuleLists(owners: owners, lists: lists.map { "[" + $0.map(\.json).joined(separator: ",") + "]" }, skipped: skipped)
    }

    /// The `! Version:` a list states at its head, which changes with every edition of it.
    public static func version(of text: String) -> String? {
        text.prefix(2_000).split(whereSeparator: \.isNewline).lazy
            .compactMap { $0.hasPrefix("! Version:") ? $0.dropFirst(10).trimmingCharacters(in: .whitespaces) : nil }
            .first { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." } }
    }

    private struct Rule {
        var action = "block"
        var filter = ".*"
        var selector: String?
        var matchesCase = false
        var types: [String]?
        var party: String?
        var domains: [String] = []
        var exceptDomains = false
        /// Whether the rule is for the documents of frames alone.
        var frames = false

        var json: String {
            var trigger: [String: Any] = ["url-filter": filter]
            if matchesCase { trigger["url-filter-is-case-sensitive"] = true }
            if let types { trigger["resource-type"] = types }
            if frames { trigger["load-context"] = ["child-frame"] }
            if let party { trigger["load-type"] = [party] }
            if !domains.isEmpty { trigger[exceptDomains ? "unless-domain" : "if-domain"] = domains.map { "*" + $0 } }
            var action: [String: Any] = ["type": self.action]
            if let selector { action["selector"] = selector }
            let data = try? JSONSerialization.data(withJSONObject: ["trigger": trigger, "action": action],
                                                   options: [.sortedKeys])
            return String(decoding: data ?? Data("{}".utf8), as: UTF8.self)
        }

        /// Limits the rule to `names`, or with `~` before each to everywhere else. WebKit takes one or the other.
        mutating func limit(to names: [Substring]) -> Bool {
            let excluded = names.filter { $0.hasPrefix("~") }
            guard excluded.isEmpty || excluded.count == names.count else { return false }
            exceptDomains = !excluded.isEmpty
            domains = names.map { $0.drop { $0 == "~" }.lowercased() }
            return domains.allSatisfy { name in
                name.contains(".") && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
            }
        }
    }

    private static func rule(for filter: String) -> Rule? {
        if let marker = filter.range(of: "#[@?$%]?#", options: .regularExpression) {
            return hide(String(filter[marker.upperBound...]), on: filter[..<marker.lowerBound],
                        plain: filter[marker] == "##")
        }
        var rule = Rule()
        var pattern = Substring(filter)
        if pattern.hasPrefix("@@") {
            rule.action = "ignore-previous-rules"
            pattern = pattern.dropFirst(2)
        }
        // A pattern between slashes is a regular expression, in a dialect wider than WebKit's.
        if pattern.hasPrefix("/"), pattern.hasSuffix("/") || pattern.contains("/$") { return nil }
        if let dollar = pattern.lastIndex(of: "$") {
            guard apply(pattern[pattern.index(after: dollar)...], to: &rule) else { return nil }
            pattern = pattern[..<dollar]
        }
        guard let expression = expression(for: pattern) else { return nil }
        rule.filter = expression
        // A filter that names no kind of load leaves the page itself alone, as a link the reader follows.
        // ponytail: a frame from a blocked address still loads its own document; a second rule per filter with
        // load-context child-frame is the upgrade.
        if rule.types == nil, rule.action == "block" { rule.types = everyType }
        return rule
    }

    private static let everyType = ["image", "style-sheet", "script", "font", "media", "svg-document", "ping",
                                    "fetch", "websocket", "other"]
    private static let types = ["script": "script", "image": "image", "stylesheet": "style-sheet", "css": "style-sheet",
                                "font": "font", "media": "media", "xmlhttprequest": "fetch", "xhr": "fetch",
                                "websocket": "websocket", "ping": "ping", "other": "other", "popup": "popup"]
    /// What marks a selector as more than CSS: the procedural extensions and the scriptlets.
    private static let procedural = ["+js(", ":has-text(", ":contains(", ":-abp-", ":xpath(", ":matches-", ":upward(",
                                     ":remove(", ":style(", ":min-text-length(", ":watch-attr(", ":nth-ancestor(",
                                     ":others(", ":if(", ":if-not(", "{"]

    private static func hide(_ selector: String, on sites: Substring, plain: Bool) -> Rule? {
        guard plain, !selector.isEmpty, !selector.hasPrefix("^"), !procedural.contains(where: selector.contains) else {
            return nil
        }
        var rule = Rule(action: "css-display-none", selector: selector)
        return sites.isEmpty || rule.limit(to: sites.split(separator: ",")) ? rule : nil
    }

    /// Reads a filter's options into `rule`; false where one of them is beyond WebKit.
    private static func apply(_ options: Substring, to rule: inout Rule) -> Bool {
        var named: [String] = [], unnamed: [String] = []
        for option in options.split(separator: ",") {
            switch option {
            case "third-party", "3p": rule.party = "third-party"
            case "~third-party", "1p", "first-party": rule.party = "first-party"
            case "match-case": rule.matchesCase = true
            case "important", "~subdocument": break
            case "subdocument": rule.frames = true
            case _ where option.hasPrefix("domain="):
                guard rule.limit(to: option.dropFirst(7).split(separator: "|")) else { return false }
            case _ where option.hasPrefix("~"):
                guard let type = types[String(option.dropFirst())] else { return false }
                unnamed.append(type)
            default:
                guard let type = types[String(option)] else { return false }
                named.append(type)
            }
        }
        // WebKit keeps a whole rule to frames or to none, so a filter for frames and more loses the frames.
        rule.frames = rule.frames && named.isEmpty
        if rule.frames { rule.types = ["document"] } else if !named.isEmpty { rule.types = named } else if !unnamed.isEmpty {
            rule.types = everyType.filter { !unnamed.contains($0) }
        }
        return true
    }

    /// The separator `^`: whatever cannot be part of a host name or a word of the path.
    private static let separator = "[^a-zA-Z0-9_.%-]"

    /// A filter's address pattern as a regular expression in WebKit's small dialect.
    private static func expression(for pattern: Substring) -> String? {
        var body = pattern
        var start = "", end = ""
        if body.hasPrefix("||") {
            start = #"^[a-z-]+://([^/]+\.)?"#
            body = body.dropFirst(2)
        } else if body.hasPrefix("|") {
            start = "^"
            body = body.dropFirst()
        }
        if body.hasSuffix("|") {
            end = "$"
            body = body.dropLast()
        }
        body = body.drop { $0 == "*" }
        while body.hasSuffix("*") { body = body.dropLast() }
        // A pattern this short matches nearly every address.
        guard body.count > 2 else { return nil }
        // The end of an address is a separator too. WebKit's dialect has no "or", so a pattern ending in one
        // takes a separator and whatever follows, or nothing. A host alone always has a "/" after it.
        if end.isEmpty, body.hasSuffix("^"), !(start.count > 1 && !body.contains("/")) {
            end = "(\(separator).*)?$"
            body = body.dropLast()
        }
        var expression = start
        for character in body {
            switch character {
            case "*": expression += ".*"
            case "^": expression += separator
            case ".", "+", "?", "$", "(", ")", "[", "]", "{", "}", "|", "\\": expression += "\\" + String(character)
            default: expression.append(character)
            }
        }
        return expression + end
    }
}
