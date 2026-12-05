import Foundation

/// A resource an add-on serves (`catalog`, `meta`, `stream`, `subtitles`, ...). The object form narrows `types` and
/// `idPrefixes` for this resource only; nil means "the manifest's".
public struct StremioResource: Sendable, Hashable, Codable {
    public var name: String
    public var types: [String]?
    public var idPrefixes: [String]?

    public init(name: String, types: [String]? = nil, idPrefixes: [String]? = nil) {
        self.name = name
        self.types = types
        self.idPrefixes = idPrefixes
    }
}

/// One `extra` a catalog takes: `search`, `genre`, `skip`, ...
public struct StremioExtra: Sendable, Hashable, Codable {
    public var name: String
    public var isRequired: Bool
    public var options: [String]

    public init(name: String, isRequired: Bool = false, options: [String] = []) {
        self.name = name
        self.isRequired = isRequired
        self.options = options
    }
}

/// A catalog in a manifest. The older `extraSupported` / `extraRequired` / `genres` fields are folded into `extra`.
public struct StremioCatalog: Sendable, Hashable, Codable {
    public var type: String
    public var id: String
    public var name: String
    public var extra: [StremioExtra]

    public init(type: String, id: String, name: String, extra: [StremioExtra] = []) {
        self.type = type
        self.id = id
        self.name = name
        self.extra = extra
    }

    /// `type/id`: stable across refreshes; the Discover row key and the "Show on Discover" key.
    public var key: String {
        "\(type)/\(id)"
    }

    public func supports(_ extraName: String) -> Bool {
        extra.contains { $0.name == extraName }
    }

    /// Extras that must be given, other than those named in `except`.
    public func required(except: Set<String> = []) -> [StremioExtra] {
        extra.filter { $0.isRequired && !except.contains($0.name) }
    }

    /// No required extra: can be a plain Discover row.
    public var isDiscoverable: Bool {
        required().isEmpty
    }

    /// Has a `search` extra and nothing else required.
    public var supportsSearch: Bool {
        supports("search") && required(except: ["search"]).isEmpty
    }

    /// The `genre` extra's options.
    public var genreOptions: [String] {
        extra.first { $0.name == "genre" }?.options ?? []
    }

    /// The `sort` extra's options, e.g. Latest / Most viewed / Top rated / Longest. Empty when the add-on offers
    /// no sort for this catalog (most catalogs); the server's default listing is then the only order.
    public var sortOptions: [String] {
        extra.first { $0.name == "sort" }?.options ?? []
    }

    /// Whether the genre extra must be given (no "Any" capsule then).
    public var genreRequired: Bool {
        extra.first { $0.name == "genre" }?.isRequired ?? false
    }

    /// Pages with `skip=<count so far>`.
    public var pagesWithSkip: Bool {
        supports("skip")
    }
}

/// The parts of `manifest.json` the app uses. `raw` keeps the original JSON text for storage and backups.
public struct StremioManifest: Sendable, Hashable {
    public var id: String
    public var name: String
    public var version: String
    public var description: String?
    public var logo: String?
    public var background: String?
    public var types: [String]
    /// nil when the manifest gives none (any id).
    public var idPrefixes: [String]?
    public var resources: [StremioResource]
    public var catalogs: [StremioCatalog]
    public var configurable: Bool
    public var configurationRequired: Bool
    public var raw: String

    public var resourceNames: [String] {
        resources.map(\.name)
    }

    public func serves(resource: String) -> Bool {
        resources.contains { $0.name == resource }
    }

    /// The types this resource covers: its own list, else the manifest's. Empty means any. Nil when not served.
    public func types(for resource: String) -> [String]? {
        guard let entry = resources.first(where: { $0.name == resource }) else { return nil }
        return entry.types ?? types
    }

    /// The id prefixes this resource covers: its own list, else the manifest's. Nil means any id.
    public func idPrefixes(for resource: String) -> [String]? {
        guard let entry = resources.first(where: { $0.name == resource }) else { return nil }
        return entry.idPrefixes ?? idPrefixes
    }

    /// Whether this add-on answers `resource` for an item of `type` with `id`: it lists the resource, the type (the
    /// resource's own types, else the manifest's; empty = any), and, when id prefixes are given, `id` starts with
    /// one of them. A nil `id` (catalog requests) isn't matched by prefix.
    public func answers(resource: String, type: String, id: String?) -> Bool {
        guard let types = types(for: resource) else { return false }
        if !types.isEmpty, !types.contains(type) {
            return false
        }
        guard let id, let prefixes = idPrefixes(for: resource), !prefixes.isEmpty else { return true }
        return prefixes.contains { id.hasPrefix($0) }
    }

    /// The manifest in `data`, or nil when it isn't one (not JSON, or without `id`, `name` or any resource).
    public static func parse(_ data: Data) -> StremioManifest? {
        guard let root = StremioJSON.object(data),
              let id = StremioJSON.text(root, "id"),
              let name = StremioJSON.text(root, "name")
        else { return nil }
        let resources = ((root["resources"] as? [Any]) ?? []).compactMap(resource)
        guard !resources.isEmpty else { return nil }
        let hints = root["behaviorHints"] as? [String: Any] ?? [:]
        return StremioManifest(
            id: id,
            name: name,
            version: StremioJSON.text(root, "version") ?? "0.0.0",
            description: StremioJSON.text(root, "description"),
            logo: StremioJSON.text(root, "logo"),
            background: StremioJSON.text(root, "background"),
            types: StremioJSON.strings(root, "types") ?? [],
            idPrefixes: StremioJSON.strings(root, "idPrefixes"),
            resources: resources,
            catalogs: StremioJSON.objects(root, "catalogs").compactMap(catalog),
            configurable: StremioJSON.bool(hints, "configurable") ?? false,
            configurationRequired: StremioJSON.bool(hints, "configurationRequired") ?? false,
            raw: String(bytes: data, encoding: .utf8) ?? ""
        )
    }

    public static func parse(_ text: String) -> StremioManifest? {
        parse(Data(text.utf8))
    }

    private static func resource(_ element: Any) -> StremioResource? {
        switch element {
        case let name as String:
            name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : StremioResource(name: name)
        case let obj as [String: Any]:
            StremioJSON.text(obj, "name").map {
                StremioResource(
                    name: $0,
                    types: StremioJSON.strings(obj, "types"),
                    idPrefixes: StremioJSON.strings(obj, "idPrefixes")
                )
            }
        default:
            nil
        }
    }

    private static func catalog(_ obj: [String: Any]) -> StremioCatalog? {
        guard let type = StremioJSON.text(obj, "type"), let id = StremioJSON.text(obj, "id") else { return nil }
        let declared = StremioJSON.objects(obj, "extra").compactMap { extra -> StremioExtra? in
            guard let name = StremioJSON.text(extra, "name") else { return nil }
            return StremioExtra(
                name: name,
                isRequired: StremioJSON.bool(extra, "isRequired") ?? false,
                options: StremioJSON.strings(extra, "options") ?? []
            )
        }
        // The older form: extraSupported / extraRequired name lists, and genres beside them.
        let required = Set(StremioJSON.strings(obj, "extraRequired") ?? [])
        let legacy = (StremioJSON.strings(obj, "extraSupported") ?? [])
            .filter { name in !declared.contains { $0.name == name } }
            .map { StremioExtra(name: $0, isRequired: required.contains($0)) }
        let genres = StremioJSON.strings(obj, "genres") ?? []
        let extras = (declared + legacy).map { extra -> StremioExtra in
            var extra = extra
            if required.contains(extra.name) {
                extra.isRequired = true
            }
            if extra.name == "genre", extra.options.isEmpty, !genres.isEmpty {
                extra.options = genres
            }
            return extra
        }
        return StremioCatalog(type: type, id: id, name: StremioJSON.text(obj, "name") ?? id, extra: extras)
    }
}
