import Foundation
import NovelCore

/// One plugin a repository offers: an entry of LNReader's `plugins.json`
/// (`{id, name, site, lang, version, url, iconUrl}`).
public struct NovelRepoEntry: Sendable, Hashable, Codable, Identifiable {
    public var repository: URL
    public var pluginID: String
    public var name: String
    public var site: String
    public var lang: String
    public var version: String
    public var scriptURL: URL
    public var iconURL: URL?

    public init(
        repository: URL,
        pluginID: String,
        name: String,
        site: String,
        lang: String,
        version: String,
        scriptURL: URL,
        iconURL: URL?
    ) {
        self.repository = repository
        self.pluginID = pluginID
        self.name = name
        self.site = site
        self.lang = lang
        self.version = version
        self.scriptURL = scriptURL
        self.iconURL = iconURL
    }

    /// `md5("lnreader|" + pluginId)`: library entries are keyed by this, whichever repository the plugin came from.
    public var id: Int64 {
        NovelIDs.lnreaderSourceID(pluginID: pluginID)
    }

    /// Whether this entry is a newer version than `installed`.
    public func isNewer(than installed: String) -> Bool {
        NovelVersion(version) > NovelVersion(installed)
    }
}

/// A fetched repository index.
public struct NovelRepoIndex: Sendable, Hashable {
    public var repository: URL
    public var name: String
    public var entries: [NovelRepoEntry]
}

/// Reads an LNReader `plugins.json` (a JSON array).
public enum NovelRepoParser {
    public static func parse(_ data: Data, repository: URL) throws -> NovelRepoIndex {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NovelRuntimeError.repository("The repository index is not a plugins.json array.")
        }
        var seen: Set<String> = []
        var entries: [NovelRepoEntry] = []
        for item in array {
            guard let id = (item["id"] as? String)?.nilIfBlank, !seen.contains(id),
                  let file = (item["url"] as? String)?.nilIfBlank,
                  let scriptURL = URL(string: file, relativeTo: repository)?.absoluteURL
            else { continue }
            seen.insert(id)
            entries.append(NovelRepoEntry(
                repository: repository,
                pluginID: id,
                name: (item["name"] as? String)?.nilIfBlank ?? id,
                site: item["site"] as? String ?? "",
                lang: item["lang"] as? String ?? "",
                version: stringValue(item["version"]),
                scriptURL: scriptURL,
                iconURL: (item["iconUrl"] as? String)?.nilIfBlank
                    .flatMap { URL(string: $0, relativeTo: repository)?.absoluteURL }
            ))
        }
        if !array.isEmpty, entries.isEmpty {
            throw NovelRuntimeError.repository("This is not a plugin repository: no entry has an id and a url.")
        }
        return NovelRepoIndex(repository: repository, name: displayName(for: repository), entries: entries)
    }

    private static func stringValue(_ value: Any?) -> String {
        if let text = value as? String {
            return text
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return ""
    }

    /// `owner/repo` for GitHub raw URLs, else the host.
    static func displayName(for url: URL) -> String {
        let host = url.host(percentEncoded: false) ?? url.absoluteString
        let parts = url.pathComponents.filter { $0 != "/" }
        if host == "raw.githubusercontent.com", parts.count >= 2 {
            return "\(parts[0])/\(parts[1])"
        }
        return host
    }
}

/// A lenient semantic version: dot-separated numbers (missing ones are 0), then an optional pre-release, which sorts
/// before the release. A leading `v` is ignored.
public struct NovelVersion: Comparable, Sendable, Hashable {
    public let numbers: [Int]
    public let prerelease: String?

    public init(_ text: String) {
        var core = text.trimmingCharacters(in: .whitespaces)
        if core.lowercased().hasPrefix("v") {
            core.removeFirst()
        }
        core = String(core.split(separator: "+", maxSplits: 1).first ?? "")
        let pieces = core.split(separator: "-", maxSplits: 1).map(String.init)
        var numbers = (pieces.first ?? "").split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        while numbers.last == 0 {
            numbers.removeLast()
        }
        self.numbers = numbers
        prerelease = pieces.count > 1 ? pieces[1] : nil
    }

    public static func < (lhs: NovelVersion, rhs: NovelVersion) -> Bool {
        for index in 0 ..< max(lhs.numbers.count, rhs.numbers.count) {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right {
                return left < right
            }
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case let (left?, right?): return left.compare(right, options: .numeric) == .orderedAscending
        case (.some, nil): return true
        default: return false
        }
    }
}

extension String {
    var nilIfBlank: String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
