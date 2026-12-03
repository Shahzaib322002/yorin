import Foundation
import MangaData

/// AniList's anime side, on the same login: `type: ANIME` search, list entries and the user's whole anime list.
/// `SaveMediaListEntry` and `DeleteMediaListEntry` are the same mutations as manga; progress is episodes.
extension AniListAPI {
    /// Variables for `SaveMediaListEntry`: the list entry id when there is one, otherwise the anime id (which adds
    /// it). A date of -1 clears it (Undo of a first episode), 0 leaves it alone.
    static func animeSaveVariables(_ track: MediaTrackRecord) -> [String: Any] {
        var variables: [String: Any] = [
            "progress": track.progress,
            "status": track.animeStatus.aniListName,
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

    func animeSearch(_ query: String) async throws -> [TrackerMedia] {
        try await run(AnimeQueries.search, variables: ["query": query], as: AnimePageResponse.self).page.media
            .map(\.media)
    }

    /// One anime by AniList or MAL id, for auto-binding; public, so it works without a login.
    func anime(id: Int64? = nil, malID: Int64? = nil) async throws -> AniListAnime? {
        var variables: [String: Any] = [:]
        if let id {
            variables["id"] = id
        }
        if let malID {
            variables["idMal"] = malID
        }
        guard !variables.isEmpty else { return nil }
        return try await run(AnimeQueries.byID, variables: variables, as: AnimeByIDResponse.self).media
    }

    /// The user's list entry for an anime, if any.
    func animeEntry(mediaID: Int64, userID: Int) async throws -> RemoteAnimeEntry? {
        try await run(
            AnimeQueries.libraryEntry,
            variables: ["id": userID, "media_id": mediaID],
            as: AnimeLibraryResponse.self
        ).page.mediaList.first?.entry
    }

    /// Adds or updates; returns the list entry id and AniList's `updatedAt`.
    func saveAnime(_ track: MediaTrackRecord) async throws -> (listID: Int64, updatedAt: Millis) {
        let saved = try await run(
            AnimeQueries.save,
            variables: Self.animeSaveVariables(track),
            as: AnimeSaveResponse.self
        ).entry
        return (saved.id, Millis(saved.updatedAt ?? 0) * 1000)
    }

    /// Every anime on the user's lists, for "Track your library".
    func animeList(userID: Int) async throws -> [RemoteAnimeEntry] {
        let collection = try await run(
            AnimeQueries.list,
            variables: ["userId": userID],
            as: AnimeListResponse.self
        ).collection
        var seen = Set<Int64>()
        return collection.lists.flatMap(\.entries).map(\.entry).filter { seen.insert($0.remoteID).inserted }
    }

    enum AnimeQueries {
        static let media = """
        id idMal title { userPreferred romaji english native } synonyms coverImage { large } format status episodes \
        description startDate { year month day }
        """

        static let entry = """
        id status scoreRaw: score(format: POINT_100) progress private updatedAt \
        startedAt { year month day } completedAt { year month day } media { \(media) }
        """

        static let search = """
        query Search($query: String) { Page (perPage: 50) { media(search: $query, type: ANIME) { \(media) } } }
        """

        static let byID = """
        query ($id: Int, $idMal: Int) { Media(id: $id, idMal: $idMal, type: ANIME) { \(media) } }
        """

        static let libraryEntry = """
        query ($id: Int!, $media_id: Int!) {
          Page { mediaList(userId: $id, type: ANIME, mediaId: $media_id) { \(entry) } }
        }
        """

        static let save = """
        mutation SaveAnime($listId: Int, $mediaId: Int, $progress: Int, $status: MediaListStatus, $score: Int, \
        $private: Boolean, $startedAt: FuzzyDateInput, $completedAt: FuzzyDateInput) {
          SaveMediaListEntry (id: $listId, mediaId: $mediaId, progress: $progress, status: $status, scoreRaw: $score, \
        private: $private, startedAt: $startedAt, completedAt: $completedAt) { id status progress updatedAt }
        }
        """

        static let list = """
        query ($userId: Int) { MediaListCollection(userId: $userId, type: ANIME) { lists { entries { \(entry) } } } }
        """
    }
}

/// An anime as AniList sends it.
struct AniListAnime: Decodable, Hashable {
    let id: Int64
    let idMal: Int64?
    let title: String
    let altTitles: [String]
    let cover: String?
    let format: String?
    let status: String?
    let episodes: Int?
    let summary: String?
    let year: Int?

    private enum CodingKeys: String, CodingKey {
        case id, idMal, title, synonyms, coverImage, format, status, episodes, description, startDate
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
        episodes = try container.decodeIfPresent(Int.self, forKey: .episodes)
        summary = try container.decodeIfPresent(String.self, forKey: .description)
        year = try? container.decodeIfPresent(FuzzyDate.self, forKey: .startDate)?.year
    }

    var url: String {
        "https://anilist.co/anime/\(id)"
    }

    /// AniList's `RELEASING` / `NOT_YET_RELEASED` mean the show isn't finished.
    var airing: Bool? {
        status.map { $0 == "RELEASING" || $0 == "NOT_YET_RELEASED" }
    }

    var media: TrackerMedia {
        var media = TrackerMedia(
            tracker: .aniList,
            id: id,
            title: title,
            cover: cover,
            format: format,
            status: status?.replacingOccurrences(of: "_", with: " ").capitalized,
            chapters: episodes,
            summary: summary,
            url: url,
            year: year,
            altTitles: altTitles
        )
        media.malID = idMal
        return media
    }
}

private struct AnimeListEntry: Decodable {
    let id: Int64
    let status: String
    let scoreRaw: Int
    let progress: Int
    let `private`: Bool?
    let updatedAt: Int64?
    let startedAt: FuzzyDate?
    let completedAt: FuzzyDate?
    let media: AniListAnime

    var entry: RemoteAnimeEntry {
        RemoteAnimeEntry(
            tracker: .aniList,
            remoteID: media.id,
            animeID: media.id,
            libraryID: id,
            title: media.title,
            progress: progress,
            totalEpisodes: media.episodes ?? 0,
            status: AnimeStatus(aniListName: status),
            score: Double(scoreRaw) / 10,
            startDate: startedAt?.millis ?? 0,
            finishDate: completedAt?.millis ?? 0,
            updatedAt: (updatedAt ?? 0) * 1000,
            isPrivate: self.private ?? false,
            url: media.url,
            airing: media.airing,
            malID: media.idMal,
            altTitles: media.altTitles,
            cover: media.cover,
            year: media.year
        )
    }
}

private struct AnimePageResponse: Decodable {
    struct Page: Decodable {
        let media: [AniListAnime]
    }

    let page: Page

    enum CodingKeys: String, CodingKey {
        case page = "Page"
    }
}

private struct AnimeByIDResponse: Decodable {
    let media: AniListAnime?

    enum CodingKeys: String, CodingKey {
        case media = "Media"
    }
}

private struct AnimeLibraryResponse: Decodable {
    struct Page: Decodable {
        let mediaList: [AnimeListEntry]
    }

    let page: Page

    enum CodingKeys: String, CodingKey {
        case page = "Page"
    }
}

private struct AnimeSaveResponse: Decodable {
    struct Entry: Decodable {
        let id: Int64
        let updatedAt: Int64?
    }

    let entry: Entry

    enum CodingKeys: String, CodingKey {
        case entry = "SaveMediaListEntry"
    }
}

private struct AnimeListResponse: Decodable {
    struct Collection: Decodable {
        let lists: [List]
    }

    struct List: Decodable {
        let entries: [AnimeListEntry]
    }

    let collection: Collection

    enum CodingKeys: String, CodingKey {
        case collection = "MediaListCollection"
    }
}
