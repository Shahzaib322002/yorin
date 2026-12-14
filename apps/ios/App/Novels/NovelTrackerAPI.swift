import Foundation
import MangaData

// Novels on AniList and MyAnimeList, through the logins manga already uses. AniList files novels under type MANGA
// with format NOVEL; MyAnimeList under /manga with media_type `light_novel` or `novel`. The list statuses are the
// media ones (`AnimeStatus`, Reading is "watching" there), and entries come back as `RemoteAnimeEntry`, whose
// progress is a chapter count here.

extension AnimeStatus {
    /// The title in a novel's tracking sheet.
    var novelTitle: String {
        switch self {
        case .watching: "Reading"
        case .completed: "Completed"
        case .onHold: "On hold"
        case .dropped: "Dropped"
        case .planToWatch: "Plan to read"
        case .rewatching: "Rereading"
        }
    }

    /// MyAnimeList's manga list statuses; rereading is reading with `is_rereading` set.
    var malNovelName: String {
        switch self {
        case .watching, .rewatching: "reading"
        case .completed: "completed"
        case .onHold: "on_hold"
        case .dropped: "dropped"
        case .planToWatch: "plan_to_read"
        }
    }

    init(malNovelName: String, rereading: Bool) {
        if rereading {
            self = .rewatching
            return
        }
        self = AnimeStatus.allCases.first { $0.malNovelName == malNovelName && $0 != .rewatching } ?? .watching
    }
}

/// Whether a MyAnimeList `media_type` is a novel.
enum NovelMediaType {
    static func isNovel(_ mediaType: String?) -> Bool {
        (mediaType ?? "").contains("novel")
    }
}

// MARK: AniList

extension AniListAPI {
    enum NovelQueries {
        static let media = """
        id idMal title { userPreferred romaji english native } synonyms coverImage { large } format status chapters \
        description startDate { year month day }
        """

        static let entry = """
        id status scoreRaw: score(format: POINT_100) progress private updatedAt \
        startedAt { year month day } completedAt { year month day } media { \(media) }
        """

        static let search = """
        query Search($query: String) { Page (perPage: 50) { media(search: $query, type: MANGA, format: NOVEL) \
        { \(media) } } }
        """

        static let libraryEntry = """
        query ($id: Int!, $media_id: Int!) {
          Page { mediaList(userId: $id, type: MANGA, mediaId: $media_id) { \(entry) } }
        }
        """

        static let list = """
        query ($userId: Int) { MediaListCollection(userId: $userId, type: MANGA, format: NOVEL) \
        { lists { entries { \(entry) } } } }
        """
    }

    /// Variables for `SaveMediaListEntry`: the list entry id when there is one, otherwise the novel's id (which
    /// adds it). A date of -1 clears it, 0 leaves it alone.
    static func novelSaveVariables(_ track: NovelTrackRecord) -> [String: Any] {
        var variables: [String: Any] = [
            "progress": Int(track.lastChapterRead),
            "status": AnimeStatus(rawValue: track.status)?.aniListName ?? "CURRENT",
            "score": Int((track.score * 10).rounded()),
            "private": track.isPrivate,
        ]
        if let listID = track.libraryID, listID > 0 {
            variables["listId"] = listID
        } else {
            variables["mediaId"] = track.remoteID
        }
        if let started = FuzzyDate.from(millis: track.startDate) {
            variables["startedAt"] = started.dictionary
        }
        if let completed = FuzzyDate.from(millis: track.finishDate) {
            variables["completedAt"] = completed.dictionary
        }
        return variables
    }

    func novelSearch(_ query: String) async throws -> [TrackerMedia] {
        try await run(NovelQueries.search, variables: ["query": query], as: NovelPageResponse.self).page.media
            .map(\.media)
    }

    /// The user's list entry for a novel, if any.
    func novelEntry(mediaID: Int64, userID: Int) async throws -> RemoteAnimeEntry? {
        try await run(
            NovelQueries.libraryEntry,
            variables: ["id": userID, "media_id": mediaID],
            as: NovelLibraryResponse.self
        ).page.mediaList.first?.entry
    }

    /// Adds or updates; returns the list entry id and AniList's `updatedAt`.
    func saveNovel(_ track: NovelTrackRecord) async throws -> (listID: Int64, updatedAt: Millis) {
        let saved = try await run(
            AnimeQueries.save,
            variables: Self.novelSaveVariables(track),
            as: NovelSaveResponse.self
        ).entry
        return (saved.id, Millis(saved.updatedAt ?? 0) * 1000)
    }

    /// Every novel on the user's lists, for "Track your library".
    func novelList(userID: Int) async throws -> [RemoteAnimeEntry] {
        let collection = try await run(
            NovelQueries.list,
            variables: ["userId": userID],
            as: NovelListResponse.self
        ).collection
        var seen = Set<Int64>()
        return collection.lists.flatMap(\.entries).map(\.entry).filter { seen.insert($0.remoteID).inserted }
    }
}

/// A novel as AniList sends it.
struct AniListNovel: Decodable, Hashable {
    let id: Int64
    let idMal: Int64?
    let title: String
    let altTitles: [String]
    let cover: String?
    let format: String?
    let status: String?
    let chapters: Int?
    let summary: String?
    let year: Int?

    private enum CodingKeys: String, CodingKey {
        case id, idMal, title, synonyms, coverImage, format, status, chapters, description, startDate
    }

    private struct Title: Decodable {
        let userPreferred: String
        let romaji: String?
        let english: String?
        let native: String?
    }

    private struct Cover: Decodable {
        let large: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int64.self, forKey: .id)
        idMal = try container.decodeIfPresent(Int64.self, forKey: .idMal)
        let titles = try container.decode(Title.self, forKey: .title)
        title = titles.userPreferred
        let synonyms = try container.decodeIfPresent([String].self, forKey: .synonyms) ?? []
        altTitles = ([titles.romaji, titles.english, titles.native].compactMap(\.self) + synonyms)
            .filter { !$0.isEmpty && $0 != titles.userPreferred }
        cover = try container.decodeIfPresent(Cover.self, forKey: .coverImage)?.large
        format = try container.decodeIfPresent(String.self, forKey: .format)?.replacingOccurrences(of: "_", with: " ")
        status = try container.decodeIfPresent(String.self, forKey: .status)
        chapters = try container.decodeIfPresent(Int.self, forKey: .chapters)
        summary = try container.decodeIfPresent(String.self, forKey: .description)
        year = try? container.decodeIfPresent(FuzzyDate.self, forKey: .startDate)?.year
    }

    var url: String {
        "https://anilist.co/manga/\(id)"
    }

    var media: TrackerMedia {
        var media = TrackerMedia(
            tracker: .aniList,
            id: id,
            title: title,
            cover: cover,
            format: format?.capitalized,
            status: status?.replacingOccurrences(of: "_", with: " ").capitalized,
            chapters: chapters.flatMap { $0 > 0 ? $0 : nil },
            summary: summary,
            url: url,
            year: year,
            altTitles: altTitles
        )
        media.malID = idMal
        return media
    }
}

private struct NovelListEntry: Decodable {
    let id: Int64
    let status: String
    let scoreRaw: Int
    let progress: Int
    let `private`: Bool?
    let updatedAt: Int64?
    let startedAt: FuzzyDate?
    let completedAt: FuzzyDate?
    let media: AniListNovel

    var entry: RemoteAnimeEntry {
        RemoteAnimeEntry(
            tracker: .aniList,
            remoteID: media.id,
            animeID: media.id,
            libraryID: id,
            title: media.title,
            progress: progress,
            totalEpisodes: media.chapters ?? 0,
            status: AnimeStatus(aniListName: status),
            score: Double(scoreRaw) / 10,
            startDate: startedAt?.millis ?? 0,
            finishDate: completedAt?.millis ?? 0,
            updatedAt: (updatedAt ?? 0) * 1000,
            isPrivate: self.private ?? false,
            url: media.url,
            malID: media.idMal,
            altTitles: media.altTitles,
            cover: media.cover,
            year: media.year
        )
    }
}

private struct NovelPageResponse: Decodable {
    struct Page: Decodable {
        let media: [AniListNovel]
    }

    let page: Page

    enum CodingKeys: String, CodingKey {
        case page = "Page"
    }
}

private struct NovelLibraryResponse: Decodable {
    struct Page: Decodable {
        let mediaList: [NovelListEntry]
    }

    let page: Page

    enum CodingKeys: String, CodingKey {
        case page = "Page"
    }
}

private struct NovelSaveResponse: Decodable {
    struct Entry: Decodable {
        let id: Int64
        let updatedAt: Int64?
    }

    let entry: Entry

    enum CodingKeys: String, CodingKey {
        case entry = "SaveMediaListEntry"
    }
}

private struct NovelListResponse: Decodable {
    struct Collection: Decodable {
        let lists: [List]
    }

    struct List: Decodable {
        let entries: [NovelListEntry]
    }

    let collection: Collection

    enum CodingKeys: String, CodingKey {
        case collection = "MediaListCollection"
    }
}

// MARK: MyAnimeList

extension MyAnimeListAPI {
    static let novelFields =
        "id,title,alternative_titles,synopsis,num_chapters,main_picture,status,media_type,start_date"

    func novelSearchRequest(_ query: String) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/manga")!
        components.queryItems = [
            URLQueryItem(name: "q", value: String(query.prefix(64))),
            URLQueryItem(name: "nsfw", value: "true"),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "fields", value: Self.novelFields),
        ]
        return authorized(components.url!)
    }

    /// The novel with the user's list status (dates and `updated_at` included).
    func novelDetailRequest(mediaID: Int64) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/manga/\(mediaID)")!
        components.queryItems = [
            URLQueryItem(
                name: "fields",
                value: Self.novelFields + ",my_list_status{start_date,finish_date,updated_at}"
            ),
        ]
        return authorized(components.url!)
    }

    /// Adds or updates the list entry. An empty date clears it on MAL.
    func novelUpdateRequest(_ track: NovelTrackRecord) -> URLRequest {
        let status = AnimeStatus(rawValue: track.status) ?? .watching
        var request = Self.formRequest(listStatusURL(track.remoteID), method: "PUT", fields: [
            ("status", status.malNovelName),
            ("is_rereading", status == .rewatching ? "true" : "false"),
            ("score", String(Int(track.score))),
            ("num_chapters_read", String(Int(track.lastChapterRead))),
            ("start_date", Self.isoDate(fromMillis: track.startDate)),
            ("finish_date", Self.isoDate(fromMillis: track.finishDate)),
        ])
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func novelListRequest(offset: Int) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/users/@me/mangalist")!
        components.queryItems = [
            URLQueryItem(
                name: "fields",
                value: "list_status{start_date,finish_date,updated_at},num_chapters,alternative_titles,status,"
                    + "main_picture,start_date,media_type"
            ),
            URLQueryItem(name: "limit", value: "500"),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "nsfw", value: "true"),
        ]
        return authorized(components.url!)
    }

    func novelSearch(_ query: String) async throws -> [TrackerMedia] {
        if query.hasPrefix("id:"), let id = Int64(query.dropFirst(3)) {
            return try await [JSONDecoder().decode(MALNovel.self, from: send(novelDetailRequest(mediaID: id))).media]
        }
        return try await JSONDecoder().decode(MALNovelSearchPage.self, from: send(novelSearchRequest(query))).data
            .map(\.node).filter { NovelMediaType.isNovel($0.mediaType) }.map(\.media)
    }

    /// The novel and the user's entry, nil entry when it isn't on their list.
    func novelEntry(mediaID: Int64) async throws -> RemoteAnimeEntry? {
        let novel = try await JSONDecoder().decode(MALNovel.self, from: send(novelDetailRequest(mediaID: mediaID)))
        return novel.listStatus.map { novel.entry($0) }
    }

    /// Saves the entry; returns MAL's copy.
    func updateNovel(_ track: NovelTrackRecord) async throws -> MALNovelListStatus {
        try await JSONDecoder().decode(MALNovelListStatus.self, from: send(novelUpdateRequest(track)))
    }

    func removeNovel(mediaID: Int64) async throws {
        _ = try await send(authorizedDelete(listStatusURL(mediaID)))
    }

    func novelList() async throws -> [RemoteAnimeEntry] {
        var entries: [RemoteAnimeEntry] = []
        var offset = 0
        while true {
            let page = try await JSONDecoder().decode(
                MALNovelListPage.self,
                from: send(novelListRequest(offset: offset), step: "Loading your MyAnimeList novel list")
            )
            entries += page.data.compactMap { item in
                NovelMediaType.isNovel(item.node.mediaType) ? item.listStatus.map { item.node.entry($0) } : nil
            }
            guard page.paging?.next != nil, !page.data.isEmpty, offset < 20000 else { break }
            offset += page.data.count
        }
        return entries
    }

    private func authorizedDelete(_ url: URL) -> URLRequest {
        var request = authorized(url)
        request.httpMethod = "DELETE"
        return request
    }
}

/// The user's entry on their MAL manga list, as it applies to a novel.
struct MALNovelListStatus: Decodable, Equatable {
    let status: String
    let score: Int
    let chaptersRead: Int
    let isRereading: Bool
    let startDate: String?
    let finishDate: String?
    let updatedAt: String?

    private enum CodingKeys: String, CodingKey {
        case status, score
        case chaptersRead = "num_chapters_read"
        case isRereading = "is_rereading"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "reading"
        score = try container.decodeIfPresent(Int.self, forKey: .score) ?? 0
        chaptersRead = try container.decodeIfPresent(Int.self, forKey: .chaptersRead) ?? 0
        isRereading = try container.decodeIfPresent(Bool.self, forKey: .isRereading) ?? false
        startDate = try container.decodeIfPresent(String.self, forKey: .startDate)
        finishDate = try container.decodeIfPresent(String.self, forKey: .finishDate)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    var listStatus: AnimeStatus {
        AnimeStatus(malNovelName: status, rereading: isRereading)
    }
}

/// A novel as MAL's API sends it.
struct MALNovel: Decodable {
    struct Picture: Decodable {
        let large: String?
        let medium: String?
    }

    struct AlternativeTitles: Decodable {
        let synonyms: [String]?
        let en: String?
        let ja: String?
    }

    let id: Int64
    let title: String
    let synopsis: String?
    let numChapters: Int?
    let mainPicture: Picture?
    let status: String?
    let mediaType: String?
    let alternativeTitles: AlternativeTitles?
    let startDate: String?
    let listStatus: MALNovelListStatus?

    enum CodingKeys: String, CodingKey {
        case id, title, synopsis, status
        case numChapters = "num_chapters"
        case mainPicture = "main_picture"
        case mediaType = "media_type"
        case alternativeTitles = "alternative_titles"
        case startDate = "start_date"
        case listStatus = "my_list_status"
    }

    var url: String {
        "https://myanimelist.net/manga/\(id)"
    }

    var altTitles: [String] {
        ([alternativeTitles?.en, alternativeTitles?.ja].compactMap(\.self) + (alternativeTitles?.synonyms ?? []))
            .filter { !$0.isEmpty && $0 != title }
    }

    var media: TrackerMedia {
        TrackerMedia(
            tracker: .myAnimeList,
            id: id,
            title: title,
            cover: mainPicture?.large ?? mainPicture?.medium,
            format: mediaType.map { $0.replacingOccurrences(of: "_", with: " ").capitalized },
            status: status.map { $0.replacingOccurrences(of: "_", with: " ").capitalized },
            chapters: numChapters.flatMap { $0 > 0 ? $0 : nil },
            summary: synopsis,
            url: url,
            year: startDate.flatMap { Int($0.prefix(4)) },
            altTitles: altTitles
        )
    }

    func entry(_ status: MALNovelListStatus) -> RemoteAnimeEntry {
        RemoteAnimeEntry(
            tracker: .myAnimeList,
            remoteID: id,
            animeID: id,
            title: title,
            progress: status.chaptersRead,
            totalEpisodes: numChapters ?? 0,
            status: status.listStatus,
            score: Double(status.score),
            startDate: MyAnimeListAPI.millis(fromISODate: status.startDate),
            finishDate: MyAnimeListAPI.millis(fromISODate: status.finishDate),
            updatedAt: MyAnimeListAPI.millis(fromISODateTime: status.updatedAt),
            url: url,
            malID: id,
            altTitles: altTitles,
            cover: mainPicture?.large ?? mainPicture?.medium,
            year: startDate.flatMap { Int($0.prefix(4)) }
        )
    }
}

private struct MALNovelSearchPage: Decodable {
    struct Item: Decodable {
        let node: MALNovel
    }

    let data: [Item]
}

private struct MALNovelListItem: Decodable {
    let node: MALNovel
    let listStatus: MALNovelListStatus?

    enum CodingKeys: String, CodingKey {
        case node
        case listStatus = "list_status"
    }
}

private struct MALNovelListPage: Decodable {
    struct Paging: Decodable {
        let next: String?
    }

    let data: [MALNovelListItem]
    let paging: Paging?
}
