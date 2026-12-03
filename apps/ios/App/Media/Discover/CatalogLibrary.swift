import Foundation
import MangaData

/// How the library relates to AniList ids: which titles it has, and which are bound to a tracker.
struct LibraryLinks: Equatable, Sendable {
    /// AniList id → library entry id.
    var inLibrary: [Int: Int64] = [:]
    /// AniList ids with an AniList track, or a MAL track on the same entry.
    var tracked: Set<Int> = []
}

/// A "Because you watched" seed.
struct DiscoverSeed: Hashable, Sendable {
    var anilistID: Int
    var title: String
}

enum PlanResult: Equatable {
    case added, addedOnAniList, already, notFound

    func message(_ title: String) -> String {
        switch self {
        case .added: "Added \(title) to Plan to watch"
        case .addedOnAniList: "None of your sources has \(title) yet, so it's on your AniList Planning list"
        case .already: "\(title) is already in your library"
        case .notFound:
            "Couldn't find \(title) on your sources. Use Find on sources, or log in to AniList to plan it there."
        }
    }
}

enum DiscoverSeeds {
    static let highScore = 8.0

    struct Candidate: Equatable {
        var mediaID: Int64
        var title: String
        var seen: Int
        var total: Int
        var lastSeen: Millis
        var dateAdded: Millis
    }

    /// Up to `limit` library anime, most recent first, that were finished or scored 8+ on a tracker.
    static func pick(
        _ entries: [Candidate],
        anilistIDs: [Int64: Int],
        scores: [Int64: Double],
        limit: Int = 3
    ) -> [DiscoverSeed] {
        entries
            .filter { anilistIDs[$0.mediaID] != nil }
            .filter { ($0.total > 0 && $0.seen >= $0.total) || (scores[$0.mediaID] ?? 0) >= highScore }
            .sorted { max($0.lastSeen, $0.dateAdded) > max($1.lastSeen, $1.dateAdded) }
            .prefix(limit)
            .compactMap { entry in anilistIDs[entry.mediaID].map { DiscoverSeed(anilistID: $0, title: entry.title) } }
    }
}

/// Library-side work for catalog titles: links, Because-you-watched seeds and "Add to Plan to watch".
@MainActor
struct CatalogLibrary {
    let app: AppModel

    private var database: AppDatabase {
        app.database
    }

    func links() async -> LibraryLinks {
        let library = await (try? database.mediaLibrary(kinds: [.anime])) ?? []
        let ids = await anilistIDs(library.map(\.id))
        var links = LibraryLinks()
        for (mediaID, anilist) in ids {
            links.inLibrary[anilist] = mediaID
        }
        let aniListTracks = await (try? database.mediaTracks(trackerID: TrackerID.aniList.rawValue)) ?? []
        let malTracks = await (try? database.mediaTracks(trackerID: TrackerID.myAnimeList.rawValue)) ?? []
        let favorites = Set(library.map(\.id))
        for track in aniListTracks where favorites.contains(track.mediaID) {
            links.tracked.insert(Int(track.remoteID))
        }
        for track in malTracks where favorites.contains(track.mediaID) {
            if let anilist = ids[track.mediaID] {
                links.tracked.insert(anilist)
            }
        }
        return links
    }

    func seeds(limit: Int = 3) async -> [DiscoverSeed] {
        let library = await (try? database.mediaLibrary(kinds: [.anime])) ?? []
        let ids = await anilistIDs(library.map(\.id))
        var scores: [Int64: Double] = [:]
        for tracker in [TrackerID.aniList, .myAnimeList, .kitsu] {
            for track in await (try? database.mediaTracks(trackerID: tracker.rawValue)) ?? [] {
                // AniList and Kitsu keep 0–100 on some formats; anything above 10 is read as a percentage.
                let score = track.score > 10 ? track.score / 10 : track.score
                scores[track.mediaID] = max(scores[track.mediaID] ?? 0, score)
            }
        }
        let candidates = library.map {
            DiscoverSeeds.Candidate(
                mediaID: $0.id,
                title: $0.media.title,
                seen: $0.seen,
                total: $0.totalEpisodes,
                lastSeen: $0.lastSeen,
                dateAdded: $0.media.dateAdded
            )
        }
        return DiscoverSeeds.pick(candidates, anilistIDs: ids, scores: scores, limit: limit)
    }

    /// In the library from its matched source (Plan to watch), else on the user's AniList list, else not found.
    func addToPlanToWatch(_ catalog: CatalogMedia) async -> PlanResult {
        if await links().inLibrary[catalog.id] != nil {
            return .already
        }
        if let match = await CatalogMatcher(app: app).match(catalog) {
            return await add(match, catalog: catalog) ? .added : .notFound
        }
        guard app.mediaTracking.loggedInTrackers(for: .anime).contains(.aniList) else { return .notFound }
        var track = MediaTrackRecord(
            mediaID: 0,
            trackerID: TrackerID.aniList.rawValue,
            remoteID: Int64(catalog.id),
            title: catalog.title
        )
        track.totalEpisodes = catalog.episodes ?? 0
        track.status = AnimeStatus.planToWatch.stored(for: .aniList)
        track.remoteURL = "https://anilist.co/anime/\(catalog.id)"
        do {
            _ = try await app.mediaTracking.service.save(track)
            return .addedOnAniList
        } catch {
            return .notFound
        }
    }

    /// Stores the matched title, favourites it in Plan to watch and keeps its AniList and MAL ids.
    private func add(_ match: CatalogMatch, catalog: CatalogMedia) async -> Bool {
        guard let host = await app.media.host(for: match.sourceID) else { return false }
        do {
            let (fresh, episodes) = try await MediaUpdateStore.fetch(host: host, url: match.url)
            let stored = try await MediaUpdateStore.store(
                fresh,
                episodes: episodes,
                target: match.target,
                database: database
            )
            guard let id = stored.media.id else { return false }
            var ids = [MediaExternalProvider.anilist: String(catalog.id)]
            if let mal = catalog.idMal {
                ids[MediaExternalProvider.mal] = String(mal)
            }
            try await database.setExternalIDs(mediaID: id, ids)
            let categories = try await database.mediaCategories()
            let plan = categories.first { $0.name == MediaStatus.planToWatch.rawValue }?.id
            try await database.setMediaFavorite(mediaID: id, true, categories: plan.map { [$0] } ?? [])
            MediaModeStore.shared.libraryChanged()
            return true
        } catch {
            return false
        }
    }

    /// Library entry id → AniList id, from the stored external ids or else an AniList track.
    private func anilistIDs(_ mediaIDs: [Int64]) async -> [Int64: Int] {
        var result: [Int64: Int] = [:]
        let tracks = await (try? database.mediaTracks(trackerID: TrackerID.aniList.rawValue)) ?? []
        let wanted = Set(mediaIDs)
        for track in tracks where wanted.contains(track.mediaID) {
            result[track.mediaID] = Int(track.remoteID)
        }
        for id in mediaIDs {
            if let value = await (try? database.externalIDs(mediaID: id))?[MediaExternalProvider.anilist],
               let anilist = Int(value) {
                result[id] = anilist
            }
        }
        return result
    }
}
