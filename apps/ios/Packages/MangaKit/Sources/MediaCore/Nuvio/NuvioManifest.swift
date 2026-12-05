import Foundation

/// `movie` or `tv`, as Nuvio-format providers take it (`docs/NUVIO_PLUGINS.md`).
public enum NuvioMediaType: String, Sendable, Hashable, Codable {
    case movie
    case tv

    /// `movie`, `tv` (also `series`, `show`).
    public static func parse(_ text: String) -> NuvioMediaType? {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "movie", "movies", "film": .movie
        case "tv", "series", "show", "shows": .tv
        default: nil
        }
    }
}

/// What to find streams for: `getStreams(tmdbId, mediaType, season, episode)`.
public struct NuvioStreamRequest: Sendable, Hashable, Codable {
    public var tmdbID: String
    public var mediaType: NuvioMediaType
    /// TV only.
    public var season: Int?
    public var episode: Int?

    public init(tmdbID: String, mediaType: NuvioMediaType, season: Int? = nil, episode: Int? = nil) {
        self.tmdbID = tmdbID
        self.mediaType = mediaType
        self.season = season
        self.episode = episode
    }

    public static func movie(_ tmdbID: String) -> NuvioStreamRequest {
        NuvioStreamRequest(tmdbID: tmdbID, mediaType: .movie)
    }

    public static func episode(_ tmdbID: String, season: Int, episode: Int) -> NuvioStreamRequest {
        NuvioStreamRequest(tmdbID: tmdbID, mediaType: .tv, season: season, episode: episode)
    }
}

/// One provider (`scrapers[]`) of a repository manifest.
public struct NuvioProviderEntry: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public var version: String?
    public var author: String?
    /// `movie` and/or `tv` (`series` reads as `tv`); empty in the manifest means both.
    public var supportedTypes: [NuvioMediaType]
    /// `supportedTypes` says `series`: episodes are asked for as `"series"` instead of `"tv"`.
    public var wantsSeries: Bool
    /// The script, relative to the manifest's folder (or an absolute http(s) URL); `<id>.js` when missing.
    public var filename: String
    /// `false` keeps the provider off: the user can't turn it on.
    public var enabled: Bool
    /// It has settings (`onSettings()`); Yorin runs it with its defaults.
    public var hasSettings: Bool
    public var logo: String?
    public var contentLanguage: [String]
    public var formats: [String]
    public var limited: Bool
    public var supportedPlatforms: [String]
    public var disabledPlatforms: [String]
    /// A SkyStream plugin (`filename` is its `.sky` file, `docs/CLOUDSTREAM_SKYSTREAM.md`): the `manifest` it gets,
    /// as JSON object text. Nil for Nuvio providers.
    public var skystreamJSON: String?

    /// A SkyStream plugin, run behind the adapter.
    public var isSkyStream: Bool {
        skystreamJSON != nil
    }

    public func supports(_ type: NuvioMediaType) -> Bool {
        supportedTypes.isEmpty || supportedTypes.contains(type)
    }

    /// Whether the repository marks it as not working on `platform` (`ios`, `android`, `desktop`): through
    /// `disabledPlatforms`, or a `supportedPlatforms` list without it.
    public func disabled(on platform: String) -> Bool {
        let lower = platform.lowercased()
        return disabledPlatforms.contains { $0.lowercased() == lower }
            || (!supportedPlatforms.isEmpty && !supportedPlatforms.contains { $0.lowercased() == lower })
    }

    /// The `mediaType` argument the provider gets for `type`.
    public func mediaTypeArgument(_ type: NuvioMediaType) -> String {
        type == .tv && wantsSeries ? "series" : type.rawValue
    }
}

public enum NuvioManifestError: Error, Sendable, Hashable, LocalizedError {
    case invalid(String)
    case scheme
    /// A CloudStream repository (or `cloudstreamrepo://` link): its extensions are Android code Yorin can't run.
    case cloudStream
    /// A SkyStream repository whose plugins are all for other kinds (anime, live TV…).
    case noMediaPlugins
    /// The repository could not be downloaded: why.
    case fetch(String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(why): "That is not a plugin repository manifest: \(why)"
        case .scheme: "Plugin repositories must be http or https links"
        case .cloudStream:
            "This is a CloudStream repository. CloudStream extensions are Android code made for the CloudStream app, "
                + "and Yorin can't run them. Yorin runs Nuvio and SkyStream plugins."
        case .noMediaPlugins: "This repository has no plugins for movies or TV shows"
        case let .fetch(why): why
        }
    }
}

/// A plugin repository's `manifest.json`, read as the Nuvio app reads it, a little more leniently.
public struct NuvioManifest: Sendable, Hashable {
    /// Largest manifest and provider script the app downloads.
    public static let maxManifestBytes = 1024 * 1024
    public static let maxProviderBytes = 4 * 1024 * 1024

    public var name: String
    public var version: String?
    public var description: String?
    public var author: String?
    /// `skystream` for the Yorin form of a SkyStream repository (`docs/CLOUDSTREAM_SKYSTREAM.md`); nil for Nuvio.
    public var format: String?
    public var providers: [NuvioProviderEntry]

    /// The Yorin form of a SkyStream repository.
    public var isSkyStream: Bool {
        format == SkyStream.format
    }

    /// Parses a manifest. Providers without a usable id are left out; a repeated id keeps the first. A bare array of
    /// providers (an old template) is read too.
    public static func parse(_ data: Data) throws -> NuvioManifest {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw NuvioManifestError.invalid("not JSON")
        }
        let object = root as? [String: Any] ?? [:]
        let list: [Any]
        if let array = root as? [Any] {
            list = array
        } else if root is [String: Any] {
            guard let scrapers = object["scrapers"] as? [Any]
            else { throw NuvioManifestError.invalid("no \"scrapers\" list") }
            list = scrapers
        } else {
            throw NuvioManifestError.invalid("not a JSON object")
        }
        var providers: [NuvioProviderEntry] = []
        for item in list {
            guard let p = item as? [String: Any], let id = text(p, "id"), isSafeID(id),
                  !providers.contains(where: { $0.id == id }) else { continue }
            let types = strings(p, "supportedTypes")
            var supported: [NuvioMediaType] = []
            for type in types.compactMap(NuvioMediaType.parse) where !supported.contains(type) {
                supported.append(type)
            }
            let formats = strings(p, "formats")
            providers.append(NuvioProviderEntry(
                id: id,
                name: text(p, "name") ?? id,
                description: text(p, "description"),
                version: text(p, "version"),
                author: text(p, "author"),
                supportedTypes: supported,
                wantsSeries: types.contains { $0.lowercased() == "series" },
                filename: text(p, "filename") ?? "\(id).js",
                enabled: bool(p, "enabled") ?? true,
                hasSettings: bool(p, "hasSettings") ?? false,
                logo: text(p, "logo").flatMap { $0.hasPrefix("https://") || $0.hasPrefix("http://") ? $0 : nil },
                contentLanguage: strings(p, "contentLanguage"),
                formats: formats.isEmpty ? strings(p, "supportedFormats") : formats,
                limited: bool(p, "limited") ?? false,
                supportedPlatforms: strings(p, "supportedPlatforms"),
                disabledPlatforms: strings(p, "disabledPlatforms"),
                skystreamJSON: (p["skystream"] as? [String: Any]).flatMap(SkyStream.jsonText)
            ))
        }
        return NuvioManifest(
            name: text(object, "name") ?? "Plugin repository",
            version: text(object, "version"),
            description: text(object, "description"),
            author: text(object, "author"),
            format: text(object, "format"),
            providers: providers
        )
    }

    public static func parse(_ text: String) throws -> NuvioManifest {
        try parse(Data(text.utf8))
    }

    // MARK: URLs

    /// The manifest URL for what the user pasted: `https://` added when no scheme is given, the `#fragment` dropped,
    /// `/manifest.json` appended unless the link already names a `.json` file (the query is kept). GitHub `blob`
    /// page links become their raw file.
    public static func manifestURL(_ link: String) throws -> String {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme), let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty
        else { throw NuvioManifestError.invalid("not a link") }
        guard scheme == "https" || scheme == "http" else { throw NuvioManifestError.scheme }
        components.scheme = scheme
        components.host = host.lowercased()
        if components.host == "github.com" {
            // github.com/<owner>/<repo>/blob/<ref>/<path…> → raw.githubusercontent.com/<owner>/<repo>/<ref>/<path…>
            let parts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if parts.count >= 5, parts[2] == "blob" {
                components.scheme = "https"
                components.host = "raw.githubusercontent.com"
                components.port = nil
                components.path = "/" + (Array(parts[..<2]) + Array(parts[3...])).joined(separator: "/")
            }
        }
        components.fragment = nil
        if !components.path.lowercased().hasSuffix(".json") {
            var path = components.path
            while path.hasSuffix("/") {
                path.removeLast()
            }
            components.path = path + "/manifest.json"
        }
        guard let url = components.string else { throw NuvioManifestError.invalid("not a link") }
        return url
    }

    /// A provider script's URL: an absolute http(s) `filename` stays; otherwise it goes under the manifest's folder
    /// (the manifest URL without its query and without `/manifest.json`), leading slashes dropped. `..` segments and
    /// other schemes are refused (nil).
    public static func providerURL(manifestURL: String, filename: String) -> String? {
        let name = filename.trimmingCharacters(in: .whitespaces)
        let lower = name.lowercased()
        let joined: String
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            joined = name
        } else {
            if name.contains("://") || name.split(separator: "/", omittingEmptySubsequences: false).contains("..") {
                return nil
            }
            let base = manifestURL.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first
                .map(String.init) ?? manifestURL
            let folder: String = if base.hasSuffix("/manifest.json") {
                String(base.dropLast("/manifest.json".count))
            } else if let slash = base.lastIndex(of: "/") {
                String(base[..<slash])
            } else {
                base
            }
            var relative = Substring(name)
            while relative.hasPrefix("/") {
                relative = relative.dropFirst()
            }
            joined = "\(folder)/\(relative)"
        }
        guard let url = URLComponents(string: joined), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return nil }
        return url.string
    }

    // MARK: Reading

    static func text(_ obj: [String: Any], _ key: String) -> String? {
        switch obj[key] {
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let value as NSNumber where !StremioJSON.isBool(value):
            return value.stringValue
        default:
            return nil
        }
    }

    static func bool(_ obj: [String: Any], _ key: String) -> Bool? {
        guard let value = obj[key] as? NSNumber, StremioJSON.isBool(value) else { return nil }
        return value.boolValue
    }

    static func strings(_ obj: [String: Any], _ key: String) -> [String] {
        switch obj[key] {
        case let list as [Any]:
            list.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        case let value as String:
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? [] : [value.trimmingCharacters(in: .whitespacesAndNewlines)]
        default:
            []
        }
    }

    private static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 100 && id.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "-_.".unicodeScalars.contains(scalar))
        }
    }
}
