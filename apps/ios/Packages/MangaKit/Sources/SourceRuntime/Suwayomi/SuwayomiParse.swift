import Foundation
import MangaCore

/// The GraphQL documents Yorin sends. Checked against Suwayomi-Server (stable v2.4.2373 and master, 2026-11), under
/// `server/src/main/kotlin/suwayomi/tachidesk/graphql/`:
/// - `queries/InfoQuery.kt` (`aboutServer`), `queries/SourceQuery.kt` + `types/SourceType.kt` (`sources`),
/// - `mutations/SourceMutation.kt` (`fetchSourceManga`, enum `FetchSourceMangaType` SEARCH/POPULAR/LATEST),
/// - `mutations/MangaMutation.kt` + `types/MangaType.kt` (`fetchManga`),
/// - `mutations/ChapterMutation.kt` + `types/ChapterType.kt` (`fetchChapters`, `fetchChapterPages`),
/// - `mutations/ExtensionMutation.kt` + `types/ExtensionType.kt` (`extensions`, `fetchExtensions`, `updateExtension`).
/// `fetchManga` and `fetchChapters` are deprecated in favour of `fetchMangaAndChapters` but present on both, and on
/// older servers too. Every Kotlin `Long` is the `LongString` scalar: a JSON string both ways (source ids, upload
/// dates). Only flat manga and chapter fields are read (master moved per-user state under `user`).
public enum SuwayomiQueries {
    public static let about = "query { aboutServer { name version buildType } }"

    public static let sources = """
    query { sources { nodes { id name lang displayName iconUrl isNsfw supportsLatest } } }
    """

    static let mangaFields = "id title thumbnailUrl author artist description genre status url realUrl initialized"

    public static let browse = """
    mutation Browse($source: LongString!, $type: FetchSourceMangaType!, $page: Int!, $query: String) {
      fetchSourceManga(input: { source: $source, type: $type, page: $page, query: $query }) {
        hasNextPage
        mangas { \(mangaFields) }
      }
    }
    """

    public static let manga = """
    mutation Manga($id: Int!) { fetchManga(input: { id: $id }) { manga { \(mangaFields) } } }
    """

    public static let chapters = """
    mutation Chapters($mangaId: Int!) {
      fetchChapters(input: { mangaId: $mangaId }) {
        chapters { id name chapterNumber scanlator uploadDate sourceOrder }
      }
    }
    """

    public static let pages = """
    mutation Pages($chapterId: Int!) { fetchChapterPages(input: { chapterId: $chapterId }) { pages } }
    """

    static let extensionFields = "pkgName name lang versionName iconUrl isInstalled hasUpdate isObsolete isNsfw"

    /// The extension repositories the server reads, and the mutation that replaces them (`settings.extensionRepos`).
    public static let extensionRepos = "query { settings { extensionRepos } }"
    public static let setExtensionRepos = "mutation($repos: [String!]!) { setSettings(input: {settings: "
        + "{extensionRepos: $repos}}) { settings { extensionRepos } } }"
    public static let extensions = "query { extensions { nodes { \(extensionFields) } } }"

    public static let fetchExtensions = """
    mutation { fetchExtensions(input: {}) { extensions { \(extensionFields) } } }
    """

    public static let updateExtension = """
    mutation Update($id: String!, $install: Boolean, $update: Boolean, $uninstall: Boolean) {
      updateExtension(input: { id: $id, patch: { install: $install, update: $update, uninstall: $uninstall } }) {
        extension { pkgName isInstalled hasUpdate }
      }
    }
    """
}

/// Reads the server's answers. Pure, so the fixtures in `contracts/fixtures/suwayomi` test it.
public enum SuwayomiParse {
    /// The local source's id on the server; it is the server's own folder, not something to browse from here.
    public static let localSourceID = "0"

    /// `data` of a GraphQL answer; HTTP 401 → `unauthorized`; another status or a non-GraphQL body → `notSuwayomi`;
    /// `errors` without `data` → their first message.
    public static func response(status: Int, body: Data) throws -> [String: Any] {
        if status == 401 || status == 403 {
            throw SuwayomiError.unauthorized
        }
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw SuwayomiError.notSuwayomi(status: status)
        }
        let data = object["data"] as? [String: Any]
        let errors = object["errors"] as? [[String: Any]] ?? []
        if let data, !data.isEmpty, data.values.contains(where: { !($0 is NSNull) }) {
            return data
        }
        if let message = errors.first?["message"] as? String {
            throw SuwayomiError.server(message)
        }
        throw SuwayomiError.notSuwayomi(status: status)
    }

    public static func about(_ data: [String: Any]) throws -> SuwayomiAbout {
        guard let about = data["aboutServer"] as? [String: Any] else { throw SourceError.parsing("aboutServer") }
        return SuwayomiAbout(
            name: about["name"] as? String ?? "Suwayomi-Server",
            version: about["version"] as? String ?? ""
        )
    }

    public static func sources(_ data: [String: Any]) throws -> [SuwayomiSourceInfo] {
        guard let nodes = (data["sources"] as? [String: Any])?["nodes"] as? [[String: Any]] else {
            throw SourceError.parsing("sources")
        }
        return nodes.compactMap { node -> SuwayomiSourceInfo? in
            guard let id = string(node["id"]), id != localSourceID, let name = node["name"] as? String else {
                return nil
            }
            return SuwayomiSourceInfo(
                id: id,
                name: name,
                lang: node["lang"] as? String ?? "all",
                displayName: node["displayName"] as? String ?? name,
                iconURL: node["iconUrl"] as? String,
                isNSFW: node["isNsfw"] as? Bool ?? false,
                supportsLatest: node["supportsLatest"] as? Bool ?? false
            )
        }
        .sorted { ($0.name.lowercased(), $0.lang) < ($1.name.lowercased(), $1.lang) }
    }

    public static func browse(_ data: [String: Any], base: String) throws -> MangaPage {
        guard let payload = data["fetchSourceManga"] as? [String: Any],
              let mangas = payload["mangas"] as? [[String: Any]] else { throw SourceError.parsing("fetchSourceManga") }
        return MangaPage(
            mangas: mangas.compactMap { manga($0, base: base) },
            hasNextPage: payload["hasNextPage"] as? Bool ?? false
        )
    }

    public static func manga(_ data: [String: Any], base: String) throws -> SManga {
        guard let object = (data["fetchManga"] as? [String: Any])?["manga"] as? [String: Any],
              let manga = manga(object, base: base) else { throw SourceError.parsing("fetchManga") }
        return manga
    }

    /// One `MangaType`: `url` = the server's manga id; genres joined with ", "; status by name.
    static func manga(_ object: [String: Any], base: String) -> SManga? {
        guard let id = int(object["id"]), let title = object["title"] as? String else { return nil }
        let genres = (object["genre"] as? [String])?.filter { !$0.isEmpty } ?? []
        return SManga(
            url: String(id),
            title: title,
            artist: nonEmpty(object["artist"]),
            author: nonEmpty(object["author"]),
            description: nonEmpty(object["description"]),
            genre: genres.isEmpty ? nil : genres.joined(separator: ", "),
            status: status(object["status"] as? String),
            thumbnailURL: SuwayomiRules.absolute(object["thumbnailUrl"] as? String, base: base),
            initialized: object["initialized"] as? Bool ?? false
        )
    }

    /// `MangaStatus` names (`manga/model/table/MangaTable.kt`) to J2K's numbers.
    public static func status(_ name: String?) -> MangaStatus {
        switch name {
        case "ONGOING": .ongoing
        case "COMPLETED": .completed
        case "LICENSED": .licensed
        case "PUBLISHING_FINISHED": .publishingFinished
        case "CANCELLED": .cancelled
        case "ON_HIATUS": .onHiatus
        default: .unknown
        }
    }

    /// Chapters newest first: the server numbers `sourceOrder` from 1 = oldest (`Chapter.kt`), so the highest first.
    /// `url` = the server's chapter id; `uploadDate` is epoch milliseconds as text ("0" = unknown).
    public static func chapters(_ data: [String: Any]) throws -> [SChapter] {
        guard let list = (data["fetchChapters"] as? [String: Any])?["chapters"] as? [[String: Any]] else {
            throw SourceError.parsing("fetchChapters")
        }
        let parsed: [(order: Int, chapter: SChapter)] = list.compactMap { object in
            guard let id = int(object["id"]) else { return nil }
            let chapter = SChapter(
                url: String(id),
                name: object["name"] as? String ?? "Chapter",
                dateUpload: string(object["uploadDate"]).flatMap { Int64($0) } ?? 0,
                chapterNumber: (object["chapterNumber"] as? NSNumber)?.floatValue ?? -1,
                scanlator: nonEmpty(object["scanlator"])
            )
            return (int(object["sourceOrder"]) ?? 0, chapter)
        }
        return parsed.sorted { $0.order > $1.order }.map(\.chapter)
    }

    /// Page image URLs: the server answers paths (`/api/v1/manga/{id}/chapter/{sourceOrder}/page/{n}`).
    public static func pages(_ data: [String: Any], base: String) throws -> [String] {
        guard let pages = (data["fetchChapterPages"] as? [String: Any])?["pages"] as? [String] else {
            throw SourceError.parsing("fetchChapterPages")
        }
        return pages.compactMap { SuwayomiRules.absolute($0, base: base) }
    }

    /// `extensions.nodes` or `fetchExtensions.extensions`, sorted by name; icons made absolute.
    /// `settings.extensionRepos` (the query) or `setSettings.settings.extensionRepos` (the mutation's answer).
    public static func extensionRepos(_ data: [String: Any]) -> [String] {
        let settings = (data["settings"] as? [String: Any])
            ?? ((data["setSettings"] as? [String: Any])?["settings"] as? [String: Any])
        return (settings?["extensionRepos"] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    public static func extensions(_ data: [String: Any], base: String) throws -> [SuwayomiExtension] {
        let list = ((data["extensions"] as? [String: Any])?["nodes"] as? [[String: Any]])
            ?? (data["fetchExtensions"] as? [String: Any])?["extensions"] as? [[String: Any]]
        guard let list else { throw SourceError.parsing("extensions") }
        return list.compactMap { object -> SuwayomiExtension? in
            guard let pkg = object["pkgName"] as? String, let name = object["name"] as? String else { return nil }
            return SuwayomiExtension(
                pkgName: pkg,
                name: name,
                lang: object["lang"] as? String ?? "all",
                versionName: object["versionName"] as? String ?? "",
                iconURL: SuwayomiRules.absolute(object["iconUrl"] as? String, base: base),
                isInstalled: object["isInstalled"] as? Bool ?? false,
                hasUpdate: object["hasUpdate"] as? Bool ?? false,
                isObsolete: object["isObsolete"] as? Bool ?? false,
                isNSFW: object["isNsfw"] as? Bool ?? false
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String {
            return text
        }
        return (value as? NSNumber)?.stringValue
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        return (value as? String).flatMap { Int($0) }
    }

    static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }
}
