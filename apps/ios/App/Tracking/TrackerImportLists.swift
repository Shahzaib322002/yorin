import Foundation
import MangaData
import MediaCore

/// A manga on a tracker list, for "Import from trackers": the entry to match and the track row to save.
struct TrackerMangaListItem {
    var entry: TrackerImport.Entry
    /// The local row, `mangaID` 0 until it's linked.
    var track: TrackRecord
}

extension AniListAPI {
    /// Every manga on the user's lists (novels left out: manga sources don't carry them).
    func mangaList(userID: Int) async throws -> [TrackerMangaListItem] {
        let collection = try await run(
            Self.mangaListQuery, variables: ["userId": userID], as: MangaListResponse.self
        ).collection
        return collection.lists.flatMap(\.entries).compactMap { entry -> TrackerMangaListItem? in
            guard entry.media.format != "NOVEL", let status = TrackerImport.Status(aniList: entry.status) else {
                return nil
            }
            let track = TrackRecord(
                mangaID: 0,
                syncID: TrackerID.aniList.rawValue,
                mediaID: entry.media.id,
                libraryID: entry.id,
                title: entry.media.title,
                lastChapterRead: Double(entry.progress),
                totalChapters: entry.media.chapters ?? 0,
                status: AniListStatus(apiName: entry.status).rawValue,
                score: Double(entry.scoreRaw),
                trackingURL: entry.media.url,
                startDate: entry.startedAt?.millis ?? 0,
                finishDate: entry.completedAt?.millis ?? 0,
                isPrivate: entry.private ?? false
            )
            return TrackerMangaListItem(
                entry: TrackerImport.Entry(
                    tracker: TrackerID.aniList.rawValue, kind: .manga, remoteID: entry.media.id,
                    title: entry.media.title, altTitles: entry.media.altTitles, status: status,
                    progress: entry.progress, year: entry.media.year
                ),
                track: track
            )
        }
    }

    static let mangaListQuery = """
    query ($userId: Int) { MediaListCollection(userId: $userId, type: MANGA) { lists { entries { \
    id status scoreRaw: score(format: POINT_100) progress private \
    startedAt { year month day } completedAt { year month day } media { \(Queries.media) } } } } }
    """
}

private struct MangaListResponse: Decodable {
    struct Collection: Decodable {
        let lists: [List]
    }

    struct List: Decodable {
        let entries: [Entry]
    }

    struct Entry: Decodable {
        let id: Int64
        let status: String
        let scoreRaw: Int
        let progress: Int
        let `private`: Bool?
        let startedAt: FuzzyDate?
        let completedAt: FuzzyDate?
        let media: AniListMedia
    }

    let collection: Collection

    enum CodingKeys: String, CodingKey {
        case collection = "MediaListCollection"
    }
}

extension MyAnimeListAPI {
    /// Every manga on the user's MyAnimeList list.
    func mangaList() async throws -> [TrackerMangaListItem] {
        var items: [TrackerMangaListItem] = []
        var offset = 0
        while true {
            var components = URLComponents(string: "\(Self.apiBase)/users/@me/mangalist")!
            components.queryItems = [
                URLQueryItem(name: "fields", value: "list_status,num_chapters,alternative_titles,media_type"),
                URLQueryItem(name: "limit", value: "500"),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "nsfw", value: "true"),
            ]
            let page = try await JSONDecoder().decode(
                MALMangaListPage.self,
                from: send(authorized(components.url!), step: "Loading your MyAnimeList manga list")
            )
            for item in page.data {
                guard let list = item.listStatus, item.node.mediaType != "light_novel", item.node.mediaType != "novel",
                      let status = TrackerImport.Status(myAnimeList: list.status) else { continue }
                let node = item.node
                let alt = [node.alternativeTitles?.en, node.alternativeTitles?.ja].compactMap(\.self)
                    + (node.alternativeTitles?.synonyms ?? [])
                let track = list.applied(to: TrackRecord(
                    mangaID: 0,
                    syncID: TrackerID.myAnimeList.rawValue,
                    mediaID: node.id,
                    title: node.title,
                    totalChapters: node.numChapters ?? 0,
                    trackingURL: "https://myanimelist.net/manga/\(node.id)"
                ))
                items.append(TrackerMangaListItem(
                    entry: TrackerImport.Entry(
                        tracker: TrackerID.myAnimeList.rawValue, kind: .manga, remoteID: node.id, title: node.title,
                        altTitles: alt.filter { !$0.isEmpty }, status: status, progress: Int(list.chaptersRead)
                    ),
                    track: track
                ))
            }
            guard page.paging?.next != nil, !page.data.isEmpty, offset < 20000 else { break }
            offset += page.data.count
        }
        return items
    }
}

private struct MALMangaListPage: Decodable {
    struct Paging: Decodable {
        let next: String?
    }

    struct Item: Decodable {
        let node: Node
        let listStatus: MALListStatus?

        enum CodingKeys: String, CodingKey {
            case node
            case listStatus = "list_status"
        }
    }

    struct Node: Decodable {
        struct Titles: Decodable {
            let synonyms: [String]?
            let en: String?
            let ja: String?
        }

        let id: Int64
        let title: String
        let numChapters: Int?
        let mediaType: String?
        let alternativeTitles: Titles?

        enum CodingKeys: String, CodingKey {
            case id, title
            case numChapters = "num_chapters"
            case mediaType = "media_type"
            case alternativeTitles = "alternative_titles"
        }
    }

    let data: [Item]
    let paging: Paging?
}
