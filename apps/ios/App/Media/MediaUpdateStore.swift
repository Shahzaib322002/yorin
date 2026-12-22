import Foundation
import MangaData
import MediaCore
import MediaRuntime

/// Writes a source's fresh detail and episode list into the media tables: the detail page and the episode update
/// service share it, so both store the same way.
enum MediaUpdateStore {
    struct Result {
        var media: MediaRecord
        /// Episodes that were new; 0 on a title's first sync.
        var added: Int
    }

    /// Asks the source for the detail (and the episode list when the detail has none).
    static func fetch(host: MediaSourceHost, url: String) async throws -> (MediaDetail, [MediaEpisode]) {
        let fresh = try await host.getDetail(url: url)
        let list = fresh.episodes.isEmpty ? try await host.getEpisodes(url: url) : fresh.episodes
        return (fresh, list)
    }

    @MainActor
    static func store(
        _ fresh: MediaDetail,
        episodes list: [MediaEpisode],
        target: MediaTarget,
        database: AppDatabase,
        now: Millis = .now
    ) async throws -> Result {
        var record = MediaRecord(kind: target.kind, sourceID: target.sourceID, url: target.url, title: fresh.title)
        record.thumbnailURL = fresh.item.cover ?? target.coverURL
        var saved = try await database.networkToLocalMedia(record)
        saved.title = fresh.title.isEmpty ? saved.title : fresh.title
        saved.description = fresh.description ?? saved.description
        saved.genre = fresh.item.genres.isEmpty ? saved.genre : fresh.item.genres.joined(separator: ", ")
        saved.thumbnailURL = fresh.item.cover ?? saved.thumbnailURL
        saved.year = fresh.item.year.flatMap { Int($0.prefix(4)) } ?? saved.year
        saved.initialized = true
        saved = try await database.save(saved)
        guard let id = saved.id else { return Result(media: saved, added: 0) }
        var ids: [String: String] = [:]
        if let mal = fresh.malId {
            ids[MediaExternalProvider.mal] = String(mal)
        }
        if let anilist = fresh.anilistId {
            ids[MediaExternalProvider.anilist] = String(anilist)
        }
        if let tmdb = fresh.tmdbId {
            ids[MediaExternalProvider.tmdb] = String(tmdb)
        }
        if !ids.isEmpty {
            try await database.setExternalIDs(mediaID: id, ids)
        }
        let added = try await database.syncEpisodes(
            records(list, mediaID: id, kind: target.kind),
            mediaID: id,
            now: now
        )
        return Result(media: saved, added: added)
    }

    /// A source's episodes as rows, in its order. Anime lists that are several seasons get season numbers (the
    /// source's,
    /// the names', a restart in the numbers), so the page shows the seasons picker as a Movies & TV show does; a single
    /// season stays unnumbered, as before.
    static func records(_ list: [MediaEpisode], mediaID id: Int64, kind: MediaKind = .anime) -> [MediaEpisodeRecord] {
        let seasons = kind == .anime
            ? EpisodeSeasonInference.seasons(list.map {
                EpisodeSeasonInference.Entry(
                    title: $0.title,
                    number: $0.number,
                    season: ($0.extra["season"] ?? $0.extra["seasonNumber"])?.double
                )
            })
            : []
        return list.enumerated().map { index, episode in
            var row = MediaEpisodeRecord(
                mediaID: id,
                url: episode.url,
                name: episode.title
                    ?? "Episode \(MediaTimeText.episodeLabel(number: episode.number, season: nil).dropFirst())",
                episodeNumber: episode.number,
                sourceOrder: index
            )
            row.filler = episode.filler
            if index < seasons.count {
                row.seasonNumber = seasons[index]
            }
            row.previewURL = episode.thumbnail
            return row
        }
    }
}
