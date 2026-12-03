import Foundation
import MangaData

/// MyAnimeList's anime side, on the same login: `/v2/anime` search and detail with `my_list_status`, and
/// `PATCH /v2/anime/{id}/my_list_status`. Rewatching is watching with `is_rewatching` set.
extension MyAnimeListAPI {
    static let animeFields =
        "id,title,alternative_titles,synopsis,num_episodes,main_picture,status,media_type,start_date"

    func animeSearchRequest(_ query: String) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/anime")!
        components.queryItems = [
            URLQueryItem(name: "q", value: String(query.prefix(64))),
            URLQueryItem(name: "nsfw", value: "true"),
            URLQueryItem(name: "fields", value: Self.animeFields),
        ]
        return authorized(components.url!)
    }

    /// The anime with the user's list status (dates and `updated_at` included).
    func animeDetailRequest(animeID: Int64) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/anime/\(animeID)")!
        components.queryItems = [
            URLQueryItem(
                name: "fields",
                value: Self.animeFields + ",my_list_status{start_date,finish_date,updated_at}"
            ),
        ]
        return authorized(components.url!)
    }

    /// Adds or updates the list entry. An empty date clears it on MAL.
    func animeUpdateRequest(_ track: MediaTrackRecord) -> URLRequest {
        let status = track.animeStatus
        var request = Self.formRequest(animeStatusURL(track.remoteID), method: "PATCH", fields: [
            ("status", status.malName),
            ("is_rewatching", status == .rewatching ? "true" : "false"),
            ("score", String(Int(track.score))),
            ("num_watched_episodes", String(track.progress)),
            ("start_date", Self.isoDate(fromMillis: track.startDate)),
            ("finish_date", Self.isoDate(fromMillis: track.finishDate)),
        ])
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func animeRemoveRequest(animeID: Int64) -> URLRequest {
        var request = authorized(animeStatusURL(animeID))
        request.httpMethod = "DELETE"
        return request
    }

    /// One page of the user's anime list, for "Track your library".
    func animeListRequest(offset: Int) -> URLRequest {
        var components = URLComponents(string: "\(Self.apiBase)/users/@me/animelist")!
        components.queryItems = [
            URLQueryItem(
                name: "fields",
                value: "list_status{start_date,finish_date,updated_at},num_episodes,alternative_titles,status,"
                    + "main_picture,start_date"
            ),
            URLQueryItem(name: "limit", value: "500"),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "nsfw", value: "true"),
        ]
        return authorized(components.url!)
    }

    // MARK: Calls

    func animeSearch(_ query: String) async throws -> [TrackerMedia] {
        if query.hasPrefix("id:"), let id = Int64(query.dropFirst(3)) {
            return try await [Self.parseAnime(send(animeDetailRequest(animeID: id))).media]
        }
        return try await JSONDecoder().decode(MALAnimeSearchPage.self, from: send(animeSearchRequest(query))).data
            .map(\.node.media)
    }

    /// The anime and the user's entry, nil entry when it isn't on their list.
    func animeEntry(animeID: Int64) async throws -> (anime: MALAnime, entry: RemoteAnimeEntry?) {
        let anime = try await Self.parseAnime(send(animeDetailRequest(animeID: animeID)))
        return (anime, anime.listStatus.map { anime.entry($0) })
    }

    /// Saves the entry; returns MAL's copy.
    func updateAnime(_ track: MediaTrackRecord) async throws -> MALAnimeListStatus {
        try await JSONDecoder().decode(MALAnimeListStatus.self, from: send(animeUpdateRequest(track)))
    }

    func removeAnime(animeID: Int64) async throws {
        _ = try await send(animeRemoveRequest(animeID: animeID))
    }

    func animeList() async throws -> [RemoteAnimeEntry] {
        var entries: [RemoteAnimeEntry] = []
        var offset = 0
        while true {
            let page = try await JSONDecoder().decode(
                MALAnimeListPage.self,
                from: send(animeListRequest(offset: offset), step: "Loading your MyAnimeList anime list")
            )
            entries += page.data.compactMap { item in item.listStatus.map { item.node.entry($0) } }
            guard page.paging?.next != nil, !page.data.isEmpty, offset < 20000 else { break }
            offset += page.data.count
        }
        return entries
    }

    static func parseAnime(_ data: Data) throws -> MALAnime {
        try JSONDecoder().decode(MALAnime.self, from: data)
    }

    static func millis(fromISODateTime string: String?) -> Millis {
        guard let string, let date = ISO8601DateFormatter().date(from: string) else { return 0 }
        return Millis(date.timeIntervalSince1970 * 1000)
    }

    private func animeStatusURL(_ animeID: Int64) -> URL {
        URL(string: "\(Self.apiBase)/anime/\(animeID)/my_list_status")!
    }
}

/// The user's entry on their MAL anime list. MAL answers with `num_episodes_watched`; the update takes
/// `num_watched_episodes`.
struct MALAnimeListStatus: Decodable, Equatable {
    let status: String
    let score: Int
    let episodesWatched: Int
    let isRewatching: Bool
    let startDate: String?
    let finishDate: String?
    let updatedAt: String?

    private enum CodingKeys: String, CodingKey {
        case status, score
        case episodesWatched = "num_episodes_watched"
        case isRewatching = "is_rewatching"
        case startDate = "start_date"
        case finishDate = "finish_date"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "watching"
        score = try container.decodeIfPresent(Int.self, forKey: .score) ?? 0
        episodesWatched = try container.decodeIfPresent(Int.self, forKey: .episodesWatched) ?? 0
        isRewatching = try container.decodeIfPresent(Bool.self, forKey: .isRewatching) ?? false
        startDate = try container.decodeIfPresent(String.self, forKey: .startDate)
        finishDate = try container.decodeIfPresent(String.self, forKey: .finishDate)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    var animeStatus: AnimeStatus {
        AnimeStatus(malName: status, rewatching: isRewatching)
    }

    /// Copies MAL's saved copy onto a local row.
    func applied(to track: MediaTrackRecord) -> MediaTrackRecord {
        var track = track
        track.status = animeStatus.stored(for: .myAnimeList)
        track.lastEpisodeSeen = Double(episodesWatched)
        track.score = Double(score)
        let started = MyAnimeListAPI.millis(fromISODate: startDate)
        if track.startDate <= 0 || started > 0 {
            track.startDate = started
        }
        let finished = MyAnimeListAPI.millis(fromISODate: finishDate)
        if track.finishDate <= 0 || finished > 0 {
            track.finishDate = finished
        }
        return track
    }
}

/// An anime as MAL's API sends it.
struct MALAnime: Decodable {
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
    let numEpisodes: Int?
    let mainPicture: Picture?
    let status: String?
    let mediaType: String?
    let alternativeTitles: AlternativeTitles?
    let startDate: String?
    let listStatus: MALAnimeListStatus?

    enum CodingKeys: String, CodingKey {
        case id, title, synopsis, status
        case numEpisodes = "num_episodes"
        case mainPicture = "main_picture"
        case mediaType = "media_type"
        case alternativeTitles = "alternative_titles"
        case startDate = "start_date"
        case listStatus = "my_list_status"
    }

    var url: String {
        "https://myanimelist.net/anime/\(id)"
    }

    var altTitles: [String] {
        ([alternativeTitles?.en, alternativeTitles?.ja].compactMap(\.self) + (alternativeTitles?.synonyms ?? []))
            .filter { !$0.isEmpty && $0 != title }
    }

    /// `currently_airing` / `not_yet_aired` mean it isn't finished.
    var airing: Bool? {
        status.map { $0 != "finished_airing" }
    }

    var media: TrackerMedia {
        TrackerMedia(
            tracker: .myAnimeList,
            id: id,
            title: title,
            cover: mainPicture?.large ?? mainPicture?.medium,
            format: mediaType.map { $0.replacingOccurrences(of: "_", with: " ").uppercased() },
            status: status.map { $0.replacingOccurrences(of: "_", with: " ").capitalized },
            chapters: numEpisodes.flatMap { $0 > 0 ? $0 : nil },
            summary: synopsis,
            url: url,
            year: startDate.flatMap { Int($0.prefix(4)) },
            altTitles: altTitles
        )
    }

    func entry(_ status: MALAnimeListStatus) -> RemoteAnimeEntry {
        RemoteAnimeEntry(
            tracker: .myAnimeList,
            remoteID: id,
            animeID: id,
            title: title,
            progress: status.episodesWatched,
            totalEpisodes: numEpisodes ?? 0,
            status: status.animeStatus,
            score: Double(status.score),
            startDate: MyAnimeListAPI.millis(fromISODate: status.startDate),
            finishDate: MyAnimeListAPI.millis(fromISODate: status.finishDate),
            updatedAt: MyAnimeListAPI.millis(fromISODateTime: status.updatedAt),
            url: url,
            airing: airing,
            malID: id,
            altTitles: altTitles,
            cover: mainPicture?.large ?? mainPicture?.medium,
            year: startDate.flatMap { Int($0.prefix(4)) }
        )
    }
}

private struct MALAnimeSearchPage: Decodable {
    struct Item: Decodable {
        let node: MALAnime
    }

    let data: [Item]
}

private struct MALAnimeListItem: Decodable {
    let node: MALAnime
    let listStatus: MALAnimeListStatus?

    enum CodingKeys: String, CodingKey {
        case node
        case listStatus = "list_status"
    }
}

private struct MALAnimeListPage: Decodable {
    struct Paging: Decodable {
        let next: String?
    }

    let data: [MALAnimeListItem]
    let paging: Paging?
}
