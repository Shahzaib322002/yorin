import Foundation
import MangaCore

/// Host API level this app implements. An extension declares the level it was built against
/// (`api` in the index); the app refuses extensions built for a newer level, like Tachiyomi
/// refuses extensions built against a newer extensions-lib.
///
/// - 1: HTTP, HTML, preferences, hashing, isolated evaluate.
/// - 2: WebView runs (`__host.webview`) and image transforms (`getImageTransform`).
public let extensionHostAPILevel = 2

// MARK: - Repository index

/// One entry of a repository's `index.json`. Mirrors Tachiyomi's `index.min.json` entries.
public struct ExtensionInfo: Codable, Sendable, Hashable, Identifiable {
    public let name: String
    /// Unique package name, such as `en.mangahere`.
    public let pkg: String
    public let versionCode: Int
    public let versionName: String
    public let lang: String
    public let nsfw: Bool
    /// Host API level the extension needs.
    public let api: Int
    /// Script file name, relative to the index.
    public let file: String
    /// Lowercase hex SHA-256 of the script, checked before the script is installed.
    public let sha256: String
    /// Icon path relative to the index, such as `icon/en.mangahere.png`; older indexes have none.
    public let icon: String?
    public let sources: [ExtensionSourceInfo]

    public var id: String {
        pkg
    }

    /// The icon's address in a repository whose index is at `repository`.
    public func iconURL(in repository: URL) -> URL? {
        guard let icon, !icon.isEmpty else { return nil }
        return URL(string: icon, relativeTo: repository)?.absoluteURL
    }

    public init(
        name: String,
        pkg: String,
        versionCode: Int,
        versionName: String,
        lang: String,
        nsfw: Bool,
        api: Int,
        file: String,
        sha256: String,
        icon: String? = nil,
        sources: [ExtensionSourceInfo]
    ) {
        self.name = name
        self.pkg = pkg
        self.versionCode = versionCode
        self.versionName = versionName
        self.lang = lang
        self.nsfw = nsfw
        self.api = api
        self.file = file
        self.sha256 = sha256
        self.icon = icon
        self.sources = sources
    }
}

public struct ExtensionSourceInfo: Codable, Sendable, Hashable {
    public let name: String
    public let lang: String
    /// Decimal string: source IDs are 64-bit and do not fit in a JavaScript number.
    public let id: String
    public let baseUrl: String

    public init(name: String, lang: String, id: String, baseUrl: String) {
        self.name = name
        self.lang = lang
        self.id = id
        self.baseUrl = baseUrl
    }
}

// MARK: - Values crossing the JavaScript boundary

/// What a script says about one of its sources, read once after loading.
struct JSSourceInfo: Decodable {
    let name: String
    let lang: String
    let baseUrl: String
    let supportsLatest: Bool
    let versionId: Int?
    /// Fixed ID as a decimal string, when upstream hard-codes one.
    let id: String?
    let client: JSClientConfig
    let preferences: [JSPreference]
    /// The source unscrambles images (API level 2).
    let hasImageTransform: Bool?
}

struct JSClientConfig: Decodable {
    let userAgent: String?
    let headers: [String: String]
    let rateLimits: [JSRateLimit]
}

struct JSRateLimit: Decodable {
    let permits: Int
    let periodMs: Int
    let intervalMs: Int
}

/// `SManga` as scripts see it, with upstream's field names.
struct JSManga: Codable {
    var url: String
    var title: String
    var artist: String?
    var author: String?
    var description: String?
    var genre: String?
    var status: Int
    var thumbnailURL: String?
    var updateStrategy: Int
    var initialized: Bool

    private enum CodingKeys: String, CodingKey {
        case url, title, artist, author, description, genre, status, initialized
        case thumbnailURL = "thumbnail_url"
        case updateStrategy = "update_strategy"
    }

    init(_ manga: SManga) {
        url = manga.url
        title = manga.title
        artist = manga.artist
        author = manga.author
        description = manga.description
        genre = manga.genre
        status = manga.status.rawValue
        thumbnailURL = manga.thumbnailURL
        updateStrategy = manga.updateStrategy.rawValue
        initialized = manga.initialized
    }

    var model: SManga {
        SManga(
            url: url,
            title: title,
            artist: artist,
            author: author,
            description: description,
            genre: genre,
            status: MangaStatus(rawValue: status) ?? .unknown,
            thumbnailURL: thumbnailURL,
            updateStrategy: UpdateStrategy(rawValue: updateStrategy) ?? .alwaysUpdate,
            initialized: initialized
        )
    }
}

struct JSChapter: Codable {
    var url: String
    var name: String
    var dateUpload: Int64
    var chapterNumber: Float
    var scanlator: String?

    private enum CodingKeys: String, CodingKey {
        case url, name, scanlator
        case dateUpload = "date_upload"
        case chapterNumber = "chapter_number"
    }

    init(_ chapter: SChapter) {
        url = chapter.url
        name = chapter.name
        dateUpload = chapter.dateUpload
        chapterNumber = chapter.chapterNumber
        scanlator = chapter.scanlator
    }

    var model: SChapter {
        SChapter(url: url, name: name, dateUpload: dateUpload, chapterNumber: chapterNumber, scanlator: scanlator)
    }
}

struct JSPage: Codable {
    var index: Int
    var url: String
    var imageUrl: String?

    init(_ page: Page) {
        index = page.index
        url = page.url
        imageUrl = page.imageURL
    }

    var model: Page {
        Page(index: index, url: url, imageURL: imageUrl)
    }
}

struct JSMangasPage: Decodable {
    let mangas: [JSManga]
    let hasNextPage: Bool

    var model: MangaPage {
        MangaPage(mangas: mangas.map(\.model), hasNextPage: hasNextPage)
    }
}

struct JSMangaUpdate: Decodable {
    let manga: JSManga
    let chapters: [JSChapter]
}

struct JSImageRequest: Decodable {
    let url: String
    let headers: [String: String]
}

/// A filter as JSON: `{"type": "select", "name": …, "values": […], "state": 0}` and so on.
/// The script re-applies these states to its own filter objects, matching by position.
struct JSFilter: Codable {
    let type: String
    let name: String
    var values: [String]?
    var state: JSFilterState?

    enum JSFilterState: Codable {
        case int(Int)
        case bool(Bool)
        case string(String)
        case filters([JSFilter])
        case sort(index: Int, ascending: Bool)
        case none

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .none
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int.self) {
                self = .int(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([JSFilter].self) {
                self = .filters(value)
            } else {
                let sort = try container.decode(JSSortSelection.self)
                self = .sort(index: sort.index, ascending: sort.ascending)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .int(value): try container.encode(value)
            case let .bool(value): try container.encode(value)
            case let .string(value): try container.encode(value)
            case let .filters(value): try container.encode(value)
            case let .sort(index, ascending): try container.encode(JSSortSelection(index: index, ascending: ascending))
            case .none: try container.encodeNil()
            }
        }
    }

    init(type: String, name: String, values: [String]? = nil, state: JSFilterState? = nil) {
        self.type = type
        self.name = name
        self.values = values
        self.state = state
    }

    init(_ filter: Filter) {
        switch filter {
        case let .header(name): self.init(type: "header", name: name)
        case let .separator(name): self.init(type: "separator", name: name)
        case let .select(name, options, state): self.init(
                type: "select",
                name: name,
                values: options,
                state: .int(state)
            )
        case let .text(name, state): self.init(type: "text", name: name, state: .string(state))
        case let .checkBox(name, state): self.init(type: "checkbox", name: name, state: .bool(state))
        case let .triState(name, state): self.init(type: "tristate", name: name, state: .int(state.rawValue))
        case let .group(name, filters): self.init(
                type: "group",
                name: name,
                state: .filters(filters.map(JSFilter.init))
            )
        case let .sort(name, options, selection):
            self.init(
                type: "sort",
                name: name,
                values: options,
                state: selection.map { .sort(index: $0.index, ascending: $0.ascending) } ?? JSFilterState.none
            )
        }
    }

    var model: Filter? {
        switch (type, state) {
        case ("header", _): .header(name)
        case ("separator", _): .separator(name)
        case let ("select", .int(state)?): .select(name: name, options: values ?? [], state: state)
        case let ("text", .string(state)?): .text(name: name, state: state)
        case let ("checkbox", .bool(state)?): .checkBox(name: name, state: state)
        case let ("tristate", .int(state)?): .triState(name: name, state: Filter.TriState(rawValue: state) ?? .ignore)
        case let ("group", .filters(children)?): .group(name: name, filters: children.compactMap(\.model))
        case let ("sort", .sort(index, ascending)?):
            .sort(name: name, options: values ?? [], selection: .init(index: index, ascending: ascending))
        case ("sort", _): .sort(name: name, options: values ?? [], selection: nil)
        default: nil
        }
    }
}

private struct JSSortSelection: Codable {
    let index: Int
    let ascending: Bool
}

/// A setting as JSON: `{"type": "toggle", "key": …, "title": …, "summary": …, "default": true}`.
struct JSPreference: Decodable {
    let type: String
    let key: String
    let title: String
    let summary: String?
    let entries: [Entry]?
    let defaultValue: DefaultValue

    struct Entry: Decodable {
        let title: String
        let value: String
    }

    enum DefaultValue: Decodable {
        case bool(Bool)
        case string(String)
        case strings([String])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else {
                self = try .strings(container.decode([String].self))
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, key, title, summary, entries
        case defaultValue = "default"
    }

    var model: SourcePreference? {
        let entries = (entries ?? []).map { SourcePreference.Entry($0.title, value: $0.value) }
        switch (type, defaultValue) {
        case let ("toggle", .bool(value)):
            return .toggle(key: key, title: title, summary: summary ?? "", defaultValue: value)
        case let ("list", .string(value)):
            return .list(key: key, title: title, entries: entries, defaultValue: value)
        case let ("multiselect", .strings(values)):
            return .multiSelect(
                key: key,
                title: title,
                summary: summary ?? "",
                entries: entries,
                defaultValue: Set(values)
            )
        case let ("text", .string(value)):
            return .text(key: key, title: title, summary: summary ?? "", defaultValue: value)
        default:
            return nil
        }
    }
}
