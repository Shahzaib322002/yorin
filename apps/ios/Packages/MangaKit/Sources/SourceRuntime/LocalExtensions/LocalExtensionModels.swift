import Foundation
import MangaCore

/// A source of an installed extension, as the host lists it (`sources`, `install`). Ids are strings: they exceed
/// 2^53. Remembered by the app, so the sources exist before the runtime starts.
public struct LocalSourceInfo: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var lang: String
    public var supportsLatest: Bool
    public var pkgName: String?
    public var baseUrl: String?
    /// The source has a settings screen (`preferences`).
    public var configurable: Bool?
    /// `manga` (Mihon) or `anime` (Aniyomi); nil from hosts before anime, meaning manga.
    public var family: String?

    public var isAnime: Bool {
        family == LocalExtensionFamily.anime
    }

    public init(id: String, name: String, lang: String, supportsLatest: Bool, pkgName: String?, baseUrl: String?) {
        self.id = id
        self.name = name
        self.lang = lang
        self.supportsLatest = supportsLatest
        self.pkgName = pkgName
        self.baseUrl = baseUrl
    }
}

/// An installed extension (`install`, `installed`).
public struct LocalInstalledExtension: Codable, Hashable, Sendable, Identifiable {
    public var pkgName: String
    public var name: String
    public var versionName: String
    public var versionCode: Int
    public var libVersion: Double
    public var lang: String
    public var sources: [LocalSourceInfo]
    public var family: String?

    public var id: String {
        pkgName
    }

    public var isAnime: Bool {
        family == LocalExtensionFamily.anime
    }

    /// The name without the "Tachiyomi: " or "Aniyomi: " prefix.
    public var displayName: String {
        LocalExtensionFamily.strippingPrefix(name)
    }
}

/// An extension's kind, as the host says it (`family`): Mihon manga or Aniyomi anime extensions.
public enum LocalExtensionFamily {
    public static let manga = "manga"
    public static let anime = "anime"

    static func strippingPrefix(_ name: String) -> String {
        for prefix in ["Tachiyomi: ", "Aniyomi: "] where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        return name
    }
}

/// A repository's description (`repo` → `store`).
public struct LocalRepositoryStore: Codable, Hashable, Sendable {
    public var indexUrl: String
    public var name: String
    public var badgeLabel: String?
    public var signingKey: String?
    public var website: String?
}

/// An extension a repository offers (`repo` → `extensions`).
public struct LocalAvailableExtension: Codable, Hashable, Sendable, Identifiable {
    public struct SourceEntry: Codable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var lang: String
        public var baseUrl: String?
    }

    public var name: String
    public var pkg: String
    public var apkUrl: String
    public var iconUrl: String?
    public var libVersion: Double
    public var versionCode: Int
    public var versionName: String
    public var lang: String
    public var contentWarning: String?
    public var sources: [SourceEntry]
    public var family: String?

    public var isAnime: Bool {
        family == LocalExtensionFamily.anime
    }

    public var id: String {
        pkg
    }

    /// The name without the "Tachiyomi: " or "Aniyomi: " prefix.
    public var displayName: String {
        LocalExtensionFamily.strippingPrefix(name)
    }

    /// Extension lib versions the host runs (contracts/fixtures/extension-host/support-check.json): Mihon's, and
    /// Aniyomi's for anime extensions.
    public static let supportedLibVersions: Set<Double> = [1.4, 1.6]
    public static let supportedAnimeLibVersions: Set<Double> = [14, 16, 17]

    public var isSupportedLib: Bool {
        (isAnime ? Self.supportedAnimeLibVersions : Self.supportedLibVersions).contains(libVersion)
    }
}

/// A repository's answer (`repo`).
public struct LocalRepository: Codable, Hashable, Sendable {
    public var store: LocalRepositoryStore
    public var extensions: [LocalAvailableExtension]
}

/// A manga as the host writes it.
struct LocalMangaJSON: Codable {
    var url: String?
    var title: String?
    var artist: String?
    var author: String?
    var description: String?
    var genre: String?
    var status: Int?
    var thumbnailUrl: String?
    var updateStrategy: String?
    var initialized: Bool?

    init(_ manga: SManga) {
        url = manga.url
        title = manga.title
        artist = manga.artist
        author = manga.author
        description = manga.description
        genre = manga.genre
        status = manga.status.rawValue
        thumbnailUrl = manga.thumbnailURL
        updateStrategy = manga.updateStrategy == .onlyFetchOnce ? "ONLY_FETCH_ONCE" : "ALWAYS_UPDATE"
        initialized = manga.initialized
    }

    func manga(fallback: SManga? = nil) -> SManga {
        SManga(
            url: url ?? fallback?.url ?? "",
            title: title ?? fallback?.title ?? "",
            artist: artist,
            author: author,
            description: description,
            genre: genre,
            status: MangaStatus(rawValue: status ?? 0) ?? .unknown,
            thumbnailURL: thumbnailUrl,
            updateStrategy: updateStrategy == "ONLY_FETCH_ONCE" ? .onlyFetchOnce : .alwaysUpdate,
            initialized: initialized ?? false
        )
    }

    var object: [String: Any] {
        var o: [String: Any] = ["url": url ?? "", "title": title ?? ""]
        if let artist { o["artist"] = artist }
        if let author { o["author"] = author }
        if let description { o["description"] = description }
        if let genre { o["genre"] = genre }
        if let status { o["status"] = status }
        if let thumbnailUrl { o["thumbnailUrl"] = thumbnailUrl }
        if let updateStrategy { o["updateStrategy"] = updateStrategy }
        if let initialized { o["initialized"] = initialized }
        return o
    }
}

struct LocalMangasPageJSON: Codable {
    var mangas: [LocalMangaJSON]
    var hasNextPage: Bool
}

struct LocalChapterJSON: Codable {
    var url: String
    var name: String?
    var dateUpload: Int64?
    var chapterNumber: Float?
    var scanlator: String?

    var chapter: SChapter {
        SChapter(url: url, name: name ?? "", dateUpload: dateUpload ?? 0, chapterNumber: chapterNumber ?? -1, scanlator: scanlator)
    }

    static func object(_ chapter: SChapter) -> [String: Any] {
        var o: [String: Any] = [
            "url": chapter.url, "name": chapter.name, "dateUpload": chapter.dateUpload,
            "chapterNumber": Double(chapter.chapterNumber),
        ]
        if let scanlator = chapter.scanlator { o["scanlator"] = scanlator }
        return o
    }
}

struct LocalPageJSON: Codable {
    var index: Int
    var url: String?
    var imageUrl: String?
}

struct LocalImageJSON: Codable {
    var imageUrl: String?
    var contentType: String?
    var data: String
}
