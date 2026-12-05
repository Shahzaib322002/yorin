import Foundation
import MangaData
import MediaCore
import MediaRuntime

/// Stremio titles that are anime (`docs/stremio-anime-detect.md`): detected when the page opens, stored as anime with
/// their AniList, MAL, Kitsu and IMDb ids (so the library puts them under Anime), "Move to Anime" for ones already in
/// the library as TV or a movie, and the anime sources matched through AniList next to the add-ons.
extension MediaDetailModel {
    /// The Stremio meta as the detection reads it.
    var animeDetectTitle: AnimeDetect.Title? {
        guard isStremio, let meta = stremioMeta, meta.imdbID.hasPrefix("tt") else { return nil }
        return AnimeDetect.Title(
            imdbID: meta.imdbID,
            isMovie: target.url.hasPrefix("movie/"),
            name: meta.name ?? title,
            year: AnimeDetect.year(meta.releaseInfo),
            genres: meta.genres,
            country: meta.country
        )
    }

    func detectAnime(app: AppModel) async {
        guard isStremio, let id = media?.id else { return }
        if mediaKind == .anime {
            let ids = await (try? app.database.externalIDs(mediaID: id)) ?? [:]
            linkedAniListID = ids[MediaExternalProvider.anilist].flatMap(Int64.init)
            return
        }
        guard let title = animeDetectTitle,
              let ids = await AnimeDetectStore.shared.detect(title).ids,
              media?.id == id else { return }
        await receive(ids, database: app.database)
    }

    /// A detected anime: stored as anime when it isn't in the library yet, else offered as "Move to Anime".
    func receive(_ ids: AnimeDetect.IDs, database: AppDatabase) async {
        guard mediaKind != .anime else { return }
        if inLibrary {
            animeSuggestion = ids
        } else {
            await applyAnime(ids, database: database)
        }
    }

    /// Add to library on a Stremio title: the detection first (at most `AnimeOnAdd.wait`), so an anime is saved as
    /// anime; when it takes longer the title is added as it is and moved to Anime if the detection still finds it.
    func detectBeforeAdding(database: AppDatabase) async {
        guard isStremio, mediaKind != .anime, let title = animeDetectTitle else { return }
        switch await AnimeDetectStore.shared.planForAdding(title) {
        case let .saveAsAnime(ids):
            await applyAnime(ids, database: database)
        case .saveAsIs:
            break
        case .saveAndRecheck:
            let id = media?.id
            Task {
                guard let ids = await AnimeDetectStore.shared.detect(title).ids, media?.id == id,
                      mediaKind != .anime else { return }
                await applyAnime(ids, database: database)
            }
        }
    }

    /// "Move to Anime" on a title the library keeps as TV or a movie.
    func moveToAnime(database: AppDatabase) async {
        guard let ids = animeSuggestion else { return }
        await applyAnime(ids, database: database)
        Haptics.play(.success)
    }

    func applyAnime(_ found: AnimeDetect.IDs, database: AppDatabase) async {
        guard let record = media else { return }
        do {
            media = try await StremioAnimeLibrary.markAnime(
                found,
                record: record,
                imdbID: stremioMeta?.imdbID ?? StremioLibrary.imdbID(fromURL: target.url),
                database: database
            )
            linkedAniListID = Int64(found.anilistID)
            animeSuggestion = nil
            MediaModeStore.shared.libraryChanged()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The anime sources are asked for the first season only: the IMDb id maps to the franchise's first AniList entry.
    func asksAnimeSources(season: Int?) -> Bool {
        isStremio && isAnime && linkedAniListID != nil && (season ?? 1) <= 1
    }

    /// Play on a Stremio anime: the add-ons first; when none has the episode, the anime sources matched through
    /// AniList (season 1 only).
    func withAnimeSources(
        _ loader: @escaping MediaPlaybackBuilder.StreamLoader,
        app: AppModel
    ) -> MediaPlaybackBuilder.StreamLoader {
        guard isStremio, isAnime, let anilistID = linkedAniListID else { return loader }
        return { url, category in
            let streams = try await loader(url, category)
            guard streams.isEmpty, let ref = StremioRef.parse(url) else { return streams }
            let movie: (season: Int, number: Int)? = ref.type == "movie" ? (season: 1, number: 1) : nil
            let episode = await Self.episode(of: ref) ?? movie
            guard let episode, episode.season <= 1 else { return streams }
            return await AniListStreams.streams(
                app: app,
                episodeURL: AniListTitle.episodeURL(Int(anilistID), episode.number),
                category: category
            )
        }
    }
}

/// Saving a Stremio title as anime, from its page or from a catalog card.
enum StremioAnimeLibrary {
    /// The stored title as anime, with its AniList, MAL, Kitsu and IMDb ids.
    static func markAnime(
        _ found: AnimeDetect.IDs,
        record: MediaRecord,
        imdbID: String?,
        database: AppDatabase
    ) async throws -> MediaRecord {
        guard let id = record.id else { return record }
        var record = record
        record.kind = .anime
        record = try await database.save(record)
        var ids = [MediaExternalProvider.anilist: String(found.anilistID)]
        ids[MediaExternalProvider.mal] = found.malID.map(String.init)
        ids["kitsu"] = found.kitsuID.map(String.init)
        ids[MediaExternalProvider.imdb] = imdbID
        try await database.setExternalIDs(mediaID: id, ids)
        return record
    }
}
