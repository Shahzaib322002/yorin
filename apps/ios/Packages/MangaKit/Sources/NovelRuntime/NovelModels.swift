import Foundation

/// Any JSON value: the plugin's filter and setting declarations are passed through as the plugin wrote them.
public enum NovelJSON: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([NovelJSON])
    case object([String: NovelJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([NovelJSON].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: NovelJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    public subscript(key: String) -> NovelJSON? {
        if case let .object(object) = self {
            return object[key]
        }
        return nil
    }

    public var string: String? {
        if case let .string(value) = self {
            return value
        }
        return nil
    }
}

/// A row of a plugin's popular, latest or search list (LNReader `NovelItem`).
public struct NovelItem: Sendable, Hashable, Codable {
    public var name: String
    /// The plugin's own path for the novel; the entry url.
    public var path: String
    public var cover: String?
}

/// One chapter a plugin lists (LNReader `ChapterItem`).
public struct ChapterItem: Sendable, Hashable, Codable {
    public var name: String
    public var path: String
    public var releaseTime: String?
    public var chapterNumber: Double?
    /// For paged plugins: the page the chapter came from.
    public var page: String?
}

/// A novel's details (LNReader `SourceNovel`).
public struct SourceNovel: Sendable, Hashable, Codable {
    public var path: String
    public var name: String
    public var cover: String?
    public var genres: String?
    public var summary: String?
    public var author: String?
    public var artist: String?
    /// `Ongoing`, `Completed`, `On Hiatus`, `Cancelled`, `Licensed` or `Unknown`.
    public var status: String?
    public var rating: Double?
    public var chapters: [ChapterItem]?
    /// Paged plugins: the number of chapter pages; `parsePage` fetches the others.
    public var totalPages: Int?
}

/// A page of chapters of a paged plugin (`parsePage`).
public struct SourcePage: Sendable, Hashable, Codable {
    public var chapters: [ChapterItem]
}

/// A value for a filter, as LNReader keeps it: `{type, value}`.
public struct NovelFilterValue: Sendable, Hashable, Codable {
    public var type: String
    public var value: NovelJSON

    public init(type: String, value: NovelJSON) {
        self.type = type
        self.value = value
    }
}

/// What a plugin says about itself (`describe()`).
public struct NovelPluginDescription: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var version: String
    public var site: String
    public var filters: NovelJSON
    public var pluginSettings: NovelJSON
    public var hasPages: Bool
    /// The plugin has `getBookFiles` (the runtime writes `bookFiles: true` only then).
    public var bookFiles: Bool
    /// The plugin has `resolveBookFile` (`resolveBookFile: true`, absent otherwise).
    public var resolveBookFile: Bool

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
        version = try container.decodeIfPresent(String.self, forKey: .version) ?? ""
        site = try container.decodeIfPresent(String.self, forKey: .site) ?? ""
        filters = try container.decodeIfPresent(NovelJSON.self, forKey: .filters) ?? .object([:])
        pluginSettings = try container.decodeIfPresent(NovelJSON.self, forKey: .pluginSettings) ?? .object([:])
        hasPages = try container.decodeIfPresent(Bool.self, forKey: .hasPages) ?? false
        bookFiles = try container.decodeIfPresent(Bool.self, forKey: .bookFiles) ?? false
        resolveBookFile = try container.decodeIfPresent(Bool.self, forKey: .resolveBookFile) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(version, forKey: .version)
        try container.encode(site, forKey: .site)
        try container.encode(filters, forKey: .filters)
        try container.encode(pluginSettings, forKey: .pluginSettings)
        try container.encode(hasPages, forKey: .hasPages)
        // Absent, not false, like the runtime's describe().
        if bookFiles {
            try container.encode(true, forKey: .bookFiles)
        }
        if resolveBookFile {
            try container.encode(true, forKey: .resolveBookFile)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, version, site, filters, pluginSettings, hasPages, bookFiles, resolveBookFile
    }
}

/// One whole-novel file a plugin offers (`getBookFiles`, already checked by the runtime).
public struct NovelBookFile: Sendable, Hashable, Codable, Identifiable {
    public var url: String
    /// The plugin's hint (`epub`, `pdf`, `mobi`, ...), when it gave a known one. The content decides.
    public var format: String?
    public var name: String?
    public var size: Int64?
    /// Lower-case names; never cookie, host or content-length.
    public var headers: [String: String]?

    public var id: String {
        url
    }

    public init(
        url: String,
        format: String? = nil,
        name: String? = nil,
        size: Int64? = nil,
        headers: [String: String]? = nil
    ) {
        self.url = url
        self.format = format
        self.name = name
        self.size = size
        self.headers = headers
    }

    /// What the sheet shows as the file's kind: the hint, else the url's extension, else "File".
    public var formatLabel: String {
        if let format, !format.isEmpty {
            return format.uppercased()
        }
        let ext = URL(string: url)?.pathExtension ?? ""
        let plain = (1 ... 5).contains(ext.count) && ext.allSatisfy { $0.isLetter || $0.isNumber }
        return plain ? ext.uppercased() : "File"
    }

    /// The name to show: the plugin's, else the last part of the url's path.
    public var displayName: String {
        if let name, !name.isEmpty {
            return name
        }
        let last = URL(string: url)?.lastPathComponent ?? ""
        return last.isEmpty || last == "/" ? url : last
    }
}

/// One option of a filter suggestion list (`getFilterSuggestions`).
public struct NovelFilterOption: Sendable, Hashable, Codable {
    public var label: String
    public var value: String
}

/// Why a plugin call failed. `kind` is the host contract's: `missingModule`, `challenge`, `http`, `plugin`.
public enum NovelRuntimeError: Error, Sendable, Hashable, LocalizedError {
    case load(String)
    case missingModule(String)
    /// A browser check (Cloudflare and the like): the app offers "Open in WebView" for `url` (the address that showed
    /// the check, which can differ from the plugin's site), else the plugin's site.
    case challenge(String, url: String?)
    case http(String)
    /// The site refused the request with its own block page (Cloudflare's "Sorry, you have been blocked"): no check
    /// passes it, so the app offers the page in the browser and a retry, not the check flow.
    case blocked(String, url: String?)
    case plugin(String)
    case timeout(method: String, seconds: Double)
    case invalidResult(method: String, reason: String)
    case integrity(pluginID: String)
    case repository(String)
    case notInstalled(Int64)

    public init(kind: String, message: String, url: String? = nil) {
        self = switch kind {
        case "missingModule": .missingModule(message)
        case "challenge": .challenge(message, url: url)
        case "blocked": .blocked(message, url: url)
        case "http": .http(message)
        default: .plugin(message)
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .load(message): "The plugin could not be loaded: \(message)"
        case let .missingModule(message): "This plugin is not supported (\(message))."
        case let .challenge(message, _), let .http(message), let .plugin(message), let .blocked(message, _): message
        case let .timeout(method, seconds): "\(method) took longer than \(Int(seconds)) s."
        case let .invalidResult(method, reason): "\(method) returned unexpected data: \(reason)"
        case let .integrity(pluginID): "The installed file of \(pluginID) changed. Reinstall the plugin."
        case let .repository(message): message
        case .notInstalled: "This novel's source isn't installed. Add its plugin again in Sources."
        }
    }
}
