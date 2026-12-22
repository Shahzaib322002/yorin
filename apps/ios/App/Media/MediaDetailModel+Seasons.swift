import Foundation
import MangaData
import MediaCore

/// The anime season row (docs/anime-seasons.md): which AniList entry the page is, its franchise's seasons, the
/// renumbered episodes and finding another season on the same source.
extension MediaDetailModel {
    /// The source's AniList id, the one the season row opened the page for, else what the info lookup found.
    var currentAniListID: Int64? {
        detail?.anilistId.map(Int64.init) ?? seasonAniListID ?? anilist?.id ?? linkedAniListID
    }

    var currentSeason: AnimeSeason? {
        currentAniListID.flatMap { franchise?.season($0) }
    }

    /// Anime from a source (not Stremio) whose franchise has two seasons or more.
    var showsSeasonRow: Bool {
        guard isAnime, !isStremio, let franchise, let id = currentAniListID else { return false }
        return franchise.isShown(current: id)
    }

    /// "Season 2 of 3" for the header; nil for extras and single seasons.
    var seasonHeader: String? {
        guard showsSeasonRow, let id = currentAniListID else { return nil }
        return franchise?.headerText(for: id)
    }

    /// What the page subtracts from the source's numbers when it counts on from the previous season.
    var episodeOffset: Double {
        guard showsSeasonRow, seasons.isEmpty, let franchise, let season = currentSeason, season.isMain else { return 0 }
        let offset = AnimeSeasons.episodeOffset(
            numbers: episodes.map(\.episodeNumber),
            count: season.episodes,
            prior: franchise.priorEpisodes(before: season.id)
        )
        return Double(offset)
    }

    /// `episode` as the page shows it: renumbered within its season ("Episode 25" → "Episode 1").
    func displayed(_ episode: PlayerEpisode, offset: Double? = nil) -> PlayerEpisode {
        let offset = offset ?? episodeOffset
        guard offset > 0, episode.number > offset else { return episode }
        var shown = episode
        let old = MediaTimeText.number(episode.number)
        shown.number = episode.number - offset
        let name = episode.title.trimmingCharacters(in: .whitespaces)
        if name.lowercased() == "episode \(old)" || name == "EP \(old)" || name == old {
            shown.title = "Episode \(MediaTimeText.number(shown.number))"
        }
        return shown
    }

    /// The row from the cache straight away, then fresh from AniList. `trustedID` (the source's, the stored or the
    /// row's id, never a title lookup) is remembered as this page's entry on its source and written back as the
    /// entry's external ids when it has none.
    func loadSeasons(app: AppModel, trustedID: Int64?) async {
        guard isAnime, !isStremio, let id = currentAniListID else { return }
        if franchise?.season(id) == nil {
            franchise = AnimeSeasonsStore.cached(id)
        }
        if let trustedID, trustedID == id {
            AnimeSeasonSourceMap.remember(
                sourceID: target.sourceID,
                anilistID: id,
                hit: AnimeSeasonSourceMap.Hit(url: target.url, title: title, cover: coverURL)
            )
            if let mediaID = media?.id, seasonAniListID == id {
                let ids = await (try? app.database.externalIDs(mediaID: mediaID)) ?? [:]
                if ids[MediaExternalProvider.anilist] == nil {
                    var fresh = [MediaExternalProvider.anilist: String(id)]
                    if let mal = franchise?.season(id)?.malID ?? anilist?.malID {
                        fresh[MediaExternalProvider.mal] = String(mal)
                    }
                    try? await app.database.setExternalIDs(mediaID: mediaID, fresh)
                }
            }
        }
        if let list = await AnimeSeasonsStore.seasons(anilistID: id), list.season(id) != nil {
            franchise = list
        }
    }

    /// The season's entry on this page's source (remembered, else searched); nil marks it missing.
    func findSeason(_ season: AnimeSeason, app: AppModel) async -> AnimeSeasonSourceMap.Hit? {
        guard let franchise else { return nil }
        seasonMissing = nil
        seasonSearching = season.id
        defer { seasonSearching = nil }
        let hit = await AnimeSeasonFinder.find(season, in: franchise, sourceID: target.sourceID, media: app.media)
        if hit == nil {
            seasonMissing = season
        }
        return hit
    }
}
