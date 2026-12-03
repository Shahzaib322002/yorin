import Foundation
import MangaData
import MediaCore

/// The show page for a Stremio item (`series/tt…`, `movie/tt…`): the first meta add-on that answers fills the
/// entry and its episodes (season 0 left out), and streams come from every enabled stream add-on.
extension MediaDetailModel {
    func loadStremio(app: AppModel) async {
        guard let ref = StremioRef.parse(target.url) else {
            error = "This title's link is broken."
            return
        }
        loading = true
        defer { loading = false }
        let hub = app.media.stremio
        guard let meta = await hub.meta(type: ref.type, id: ref.id) else {
            if media == nil || episodes.isEmpty {
                error = hub.addons.contains { $0.ref.isUsable && $0.manifest.serves(resource: "meta") }
                    ? "None of your add-ons has this title."
                    : "No add-on gives show info. Add Cinemeta back in Extensions & Add-ons."
            }
            return
        }
        stremioMeta = CinemetaMeta(stremio: meta)
        do {
            let result = try await StremioEntryStore.store(meta, target: target, database: app.database)
            media = result.media
            if let id = result.media.id {
                episodes = try await app.database.episodes(mediaID: id)
            }
            if result.added > 0 {
                MediaModeStore.shared.libraryChanged()
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await loadInfo(app: app)
    }

    /// Streams for one Stremio episode url, merged across add-ons; the remembered add-on's first.
    static func stremioLoader(hub: StremioHub, entryURL: String) -> MediaPlaybackBuilder.StreamLoader {
        { url, _ in
            guard let ref = StremioRef.parse(url) else { return [] }
            let result = await hub.streams(type: ref.type, videoID: ref.id)
            let remembered = await hub.rememberedAddon(for: entryURL)
            let streams = result.streams
            guard let remembered else { return streams }
            return streams.filter { $0.label == remembered } + streams.filter { $0.label != remembered }
        }
    }
}

/// Writes a Stremio meta into the media tables, the same way the episode update service would.
enum StremioEntryStore {
    @MainActor
    static func store(
        _ meta: StremioMeta,
        target: MediaTarget,
        database: AppDatabase,
        now: Millis = .now
    ) async throws -> MediaUpdateStore.Result {
        let kind: MediaKind = meta.isMovie ? .movie : .tv
        var record = MediaRecord(kind: kind, sourceID: MediaRecord.stremioSourceID, url: target.url, title: meta.name)
        record.thumbnailURL = meta.poster ?? target.coverURL
        var saved = try await database.networkToLocalMedia(record)
        saved.kind = kind
        saved.title = meta.name.isEmpty ? saved.title : meta.name
        saved.description = meta.description ?? saved.description
        saved.genre = meta.genres.isEmpty ? saved.genre : meta.genres.joined(separator: ", ")
        saved.thumbnailURL = meta.poster ?? saved.thumbnailURL
        saved.backgroundURL = meta.background ?? saved.backgroundURL
        saved.year = meta.year ?? saved.year
        saved.initialized = true
        saved = try await database.save(saved)
        guard let id = saved.id else { return MediaUpdateStore.Result(media: saved, added: 0) }
        let ids = Dictionary(StremioLibrary.externalIDs(meta).map { ($0.key, $0.value) }) { first, _ in first }
        try await database.setExternalIDs(mediaID: id, ids)
        let records = StremioLibrary.episodes(meta).enumerated().map { index, episode in
            var row = MediaEpisodeRecord(
                mediaID: id,
                url: episode.url,
                name: episode.title ?? (meta.isMovie ? meta.name : "Episode \(MediaTimeText.number(episode.number))"),
                episodeNumber: episode.number,
                sourceOrder: index
            )
            row.seasonNumber = episode.season.map(Double.init) ?? -1
            row.previewURL = episode.thumbnail
            row.summary = episode.overview
            row.dateUpload = episode.releasedMs ?? 0
            return row
        }
        let added = try await database.syncEpisodes(records, mediaID: id, now: now)
        return MediaUpdateStore.Result(media: saved, added: added)
    }
}

extension CinemetaMeta {
    /// The show page's view of a Stremio meta (from Cinemeta or another meta add-on).
    init(stremio meta: StremioMeta) {
        self.init(imdbID: meta.imdbID ?? meta.id)
        cast = meta.cast
        directors = meta.directors
        writers = meta.writers
        genres = meta.genres
        imdbRating = meta.imdbRating.flatMap { $0 > 0 ? $0 : nil }
        runtime = meta.runtime
        releaseInfo = meta.releaseInfo
        country = meta.country
        awards = meta.awards
        background = meta.background
        name = meta.name
        poster = meta.poster
        description = meta.description
        tmdbID = meta.tmdbID.map(Int.init)
        trailers = meta.trailers
        for video in meta.videos {
            guard let season = video.season, let episode = video.episode else { continue }
            videos[Key(season: season, episode: episode)] = EpisodeExtra(
                airDate: video.releasedMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                rating: video.rating.flatMap { $0 > 0 ? $0 : nil },
                title: video.title,
                image: video.thumbnail
            )
        }
    }
}
