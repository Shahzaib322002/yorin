import CryptoKit
import Foundation

/// The two repository formats media sources come from.
public enum MediaRepoFormat: String, Sendable, Hashable, Codable {
    /// Our `media.json`: an array of entries with `kind: "media"`. Scripts must match their `sha256`.
    case shiori
    /// A Zangetsu provider repo: `{sources: […]}`. Scripts are trusted on first use and shown as
    /// unverified.
    case zangetsu
}

/// One source a repository offers.
public struct MediaRepoEntry: Sendable, Hashable, Codable, Identifiable {
    public var repository: URL
    public var format: MediaRepoFormat
    /// The source's `id`: its `__SOURCE_ID`, stable across versions.
    public var scriptID: String
    public var name: String
    public var lang: String
    /// `anime`, `movie`, `tv`.
    public var types: [String]
    /// Our package name (`en.testmedia`); nil for Zangetsu entries.
    public var pkg: String?
    /// For display: `versionName` (ours) or `version` (Zangetsu).
    public var version: String
    /// Ours only: updates are offered when it grows.
    public var versionCode: Int?
    public var scriptURL: URL
    /// Required for ours; optional for Zangetsu (enforced when present).
    public var sha256: String?
    public var iconURL: URL?
    public var nsfw: Bool
    public var mediaApi: Int
    public var baseUrl: String?
    public var hasSettings: Bool

    /// Library entries are keyed by this: `md5(repoURL|id)`, like manga source ids.
    public var id: Int64 {
        MediaSourceID.generate(repository: repository.absoluteString, scriptID: scriptID)
    }

    /// Ours is signed by hash; a Zangetsu script is trusted on first use.
    public var isVerified: Bool {
        format == .shiori
    }

    /// Whether this app's prelude can run it.
    public var isSupported: Bool {
        mediaApi <= MediaPrelude.mediaApi
    }

    /// Whether this entry is a newer version than `installed` of the same source.
    public func isNewer(than installed: MediaRepoEntry) -> Bool {
        if let code = versionCode, let current = installed.versionCode, format == .shiori {
            return code > current
        }
        return SemanticVersion(version) > SemanticVersion(installed.version)
    }
}

/// A fetched repository index.
public struct MediaRepoIndex: Sendable, Hashable {
    public var repository: URL
    public var format: MediaRepoFormat
    public var name: String
    public var entries: [MediaRepoEntry]
}

/// Source ids for media sources: the first 8 bytes of `md5("<repoURL>|<id>")`, big-endian, sign
/// bit cleared (the same shape as manga `SourceID`), so a source keeps its id across versions
/// and the same id in two repositories stays two sources.
public enum MediaSourceID {
    public static func generate(repository: String, scriptID: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data("\(repository)|\(scriptID)".utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }
}

/// Reads either repository format.
public enum MediaRepoParser {
    public static func parse(_ data: Data, repository: URL) throws -> MediaRepoIndex {
        let json: JSONValue
        do {
            json = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw MediaRuntimeError.repository("The repository index is not JSON.")
        }
        if let array = json.array {
            let entries = array.filter { $0["kind"]?.string == "media" }
            if !array.isEmpty, entries.isEmpty {
                throw MediaRuntimeError.repository("This is a manga extension index, not a media repository.")
            }
            return try MediaRepoIndex(
                repository: repository,
                format: .shiori,
                name: displayName(for: repository),
                entries: entries.map { try shioriEntry($0, repository: repository) }
            )
        }
        if let sources = json["sources"]?.array {
            return MediaRepoIndex(
                repository: repository,
                format: .zangetsu,
                name: json["name"]?.nonEmptyString ?? displayName(for: repository),
                entries: sources.compactMap { zangetsuEntry($0, repository: repository) }
            )
        }
        throw MediaRuntimeError.repository("Not a media repository: expected a media.json array or {\"sources\": […]}.")
    }

    private static func shioriEntry(_ json: JSONValue, repository: URL) throws -> MediaRepoEntry {
        guard let file = json["file"]?.nonEmptyString, let sha = json["sha256"]?.nonEmptyString,
              let id = json["id"]?.nonEmptyString,
              let scriptURL = URL(string: file, relativeTo: repository)?.absoluteURL
        else {
            let name = json["name"]?.string ?? "?"
            throw MediaRuntimeError.repository("The entry \(name) lacks id, file or sha256.")
        }
        return MediaRepoEntry(
            repository: repository,
            format: .shiori,
            scriptID: id,
            name: json["name"]?.string ?? id,
            lang: json["lang"]?.string ?? "",
            types: types(json["type"]),
            pkg: json["pkg"]?.nonEmptyString,
            version: json["versionName"]?.string ?? json["versionCode"]?.string ?? "",
            versionCode: json["versionCode"]?.int ?? 0,
            scriptURL: scriptURL,
            sha256: sha.lowercased(),
            iconURL: json["icon"]?.nonEmptyString.flatMap { URL(string: $0, relativeTo: repository)?.absoluteURL },
            nsfw: json["nsfw"]?.bool ?? false,
            mediaApi: json["mediaApi"]?.int ?? 1,
            baseUrl: json["baseUrl"]?.nonEmptyString,
            hasSettings: json["hasSettings"]?.bool ?? false
        )
    }

    /// A Zangetsu manifest entry; `file` (or `url`/`script`/`path`) and `logo` resolve against the
    /// manifest's URL. Entries without a script are skipped.
    private static func zangetsuEntry(_ json: JSONValue, repository: URL) -> MediaRepoEntry? {
        let file = ["file", "url", "script", "path"].lazy.compactMap { json[$0]?.nonEmptyString }.first
        guard let file, let scriptURL = URL(string: file, relativeTo: repository)?.absoluteURL else { return nil }
        let name = json["name"]?.nonEmptyString ?? scriptURL.deletingPathExtension().lastPathComponent
        let id = json["id"]?.nonEmptyString ?? scriptURL.deletingPathExtension().lastPathComponent
        let logo = json["logo"]?.nonEmptyString ?? json["icon"]?.nonEmptyString
        return MediaRepoEntry(
            repository: repository,
            format: .zangetsu,
            scriptID: id,
            name: name,
            lang: json["lang"]?.string ?? "",
            types: types(json["type"] ?? json["types"]),
            pkg: nil,
            version: json["version"]?.string ?? "0",
            versionCode: nil,
            scriptURL: scriptURL,
            sha256: json["sha256"]?.nonEmptyString?.lowercased(),
            iconURL: logo.flatMap { URL(string: $0, relativeTo: repository)?.absoluteURL },
            nsfw: json["nsfw"]?.bool ?? false,
            mediaApi: json["mediaApi"]?.int ?? 1,
            baseUrl: json["baseUrl"]?.nonEmptyString,
            hasSettings: json["hasSettings"]?.bool ?? false
        )
    }

    private static func types(_ json: JSONValue?) -> [String] {
        guard let json else { return ["anime"] }
        if let single = json.nonEmptyString {
            return [single]
        }
        let list = json.strings
        return list.isEmpty ? ["anime"] : list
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

/// A lenient semantic version: dot-separated numbers (missing ones are 0), then an optional
/// pre-release, which sorts before the release (`1.2.0-beta < 1.2.0`). A leading `v` is ignored.
public struct SemanticVersion: Comparable, Sendable, Hashable {
    public let numbers: [Int]
    public let prerelease: String?

    public init(_ text: String) {
        var core = text.trimmingCharacters(in: .whitespaces)
        if core.lowercased().hasPrefix("v") {
            core.removeFirst()
        }
        core = String(core.split(separator: "+", maxSplits: 1).first ?? "")
        let pieces = core.split(separator: "-", maxSplits: 1).map(String.init)
        numbers = (pieces.first ?? "").split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        prerelease = pieces.count > 1 ? pieces[1] : nil
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let count = max(lhs.numbers.count, rhs.numbers.count, 3)
        for index in 0 ..< count {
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

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public func hash(into hasher: inout Hasher) {
        var trimmed = numbers
        while trimmed.last == 0 {
            trimmed.removeLast()
        }
        hasher.combine(trimmed)
        hasher.combine(prerelease)
    }
}
