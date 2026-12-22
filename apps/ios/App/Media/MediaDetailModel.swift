import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Observation

/// The detail page's state: the stored entry and episodes first, then the source's fresh detail, written back to the
/// media tables so progress and the library have rows to point at.
@MainActor
@Observable
final class MediaDetailModel {
    let target: MediaTarget
    var media: MediaRecord?
    var detail: MediaDetail?
    var episodes: [MediaEpisodeRecord] = []
    var loading = false
    var error: String?
    /// A Cloudflare or captcha page to pass in the WebView, then the load is retried.
    var challenge: WebPage?
    var season: Double?
    var kind: StreamKind
    /// AniList (anime) or Cinemeta (Movies & TV); nil until looked up.
    var info: ShowInfo?
    var infoLoading = false
    /// Air dates and ratings the source put on its episodes, by episode URL.
    var sourceExtras: [String: EpisodeExtra] = [:]
    /// The source's site, for Open on web.
    var baseURL: String?
    var display: EpisodeDisplay
    var displayIsOwn: Bool
    var query = ""
    /// "Select episodes": the list's rows tick instead of playing, for "Download selected".
    var selectingEpisodes = false
    var selectedEpisodes: Set<Int64> = []
    /// Play starts on the title's remembered add-on; "Play best match" turns it off for that one play.
    @ObservationIgnored private var prefersRememberedSource = true
    /// A Stremio item's meta, as the show page reads it.
    var stremioMeta: CinemetaMeta?
    /// The manifest URL of the add-on whose meta opened this Stremio title: its lane leads "Where to watch".
    var stremioOriginURL: String?
    /// More like this; nil until looked up.
    var similar: [ShowSimilarTitle]?
    var similarLoading = false
    /// The trackers of the title's kind it is linked to, for the Tracking tile.
    var trackedCount = 0
    /// The AniList entry the season row switched to; trusted over a title lookup (docs/anime-seasons.md).
    let seasonAniListID: Int64?
    /// The franchise's season row (anime with an AniList id); nil until looked up or without one.
    var franchise: AnimeSeasonList?
    /// The season the row is looking up on this source.
    var seasonSearching: Int64?
    /// The season this source doesn't have, for the "Not on <source>" card.
    var seasonMissing: AnimeSeason?
    /// "Watching from": the switcher's choices, loaded with the page (anime that can switch source).
    var watchChoices: [WatchChoice] = []
    /// The page knows its AniList entry for sure (the source's id, the season row's or a stored link).
    var anilistLinked = false
    /// A Stremio title stored as anime: its AniList id (`docs/stremio-anime-detect.md`).
    var linkedAniListID: Int64?
    /// A Stremio title in the library as TV or a movie that AniList knows as anime: "Move to Anime".
    var animeSuggestion: AnimeDetect.IDs?
    @ObservationIgnored let displayStore: EpisodeDisplayStore

    init(
        target: MediaTarget,
        seasonAniListID: Int64? = nil,
        franchise: AnimeSeasonList? = nil,
        preferredKind: StreamKind? = PlayerSettings.shared.preferredKind,
        displayStore: EpisodeDisplayStore = EpisodeDisplayStore()
    ) {
        self.target = target
        self.seasonAniListID = seasonAniListID
        self.franchise = franchise
        kind = preferredKind == .dub ? .dub : .sub
        self.displayStore = displayStore
        display = displayStore.get(Self.displayKey(target))
        displayIsOwn = displayStore.hasOwn(Self.displayKey(target))
    }

    static func displayKey(_ target: MediaTarget) -> String {
        "\(target.sourceID)|\(target.url)"
    }

    var title: String {
        media?.title ?? detail?.title ?? target.title
    }

    var coverURL: String? {
        media?.thumbnailURL ?? detail?.item.cover ?? target.coverURL
    }

    var backdropURL: String? {
        media?.backgroundURL ?? coverURL
    }

    var inLibrary: Bool {
        media?.favorite ?? false
    }

    /// The stored kind, else what the target says (Stremio urls start with `movie/` or `series/`).
    var mediaKind: MediaKind {
        media?.kind ?? ShowKind.guess(target: target)
    }

    var isMovie: Bool {
        mediaKind == .movie
    }

    var isStremio: Bool {
        target.sourceID == MediaRecord.stremioSourceID
    }

    var descriptionText: String? {
        detail?.description ?? media?.description
    }

    var genres: [String] {
        let fromDetail = detail?.item.genres ?? []
        return fromDetail.isEmpty ? media?.genres ?? [] : fromDetail
    }

    /// The seasons in order with Specials (season 0) last, when there is more than one.
    var seasons: [Double] {
        ShowSeasons.ordered(episodes.map(\.seasonNumber))
    }

    /// Episodes per season, for the season cards.
    var seasonEpisodeCounts: [Double: Int] {
        ShowSeasons.episodeCounts(episodes.map(\.seasonNumber))
    }

    /// "Season 2", or "Specials" for season 0.
    static func seasonTitle(_ season: Double) -> String {
        season == 0 ? "Specials" : "Season \(MediaTimeText.number(season))"
    }

    /// The season card's name: TMDB's when it has its own ("Book One: Water"), else "Season 2" / "Specials".
    func seasonName(_ season: Double) -> String {
        tmdb?.seasonArt[Int(season)]?.name ?? Self.seasonTitle(season)
    }

    /// The season's poster from TMDB, else the show's.
    func seasonPoster(_ season: Double) -> String? {
        tmdb?.seasonArt[Int(season)]?.posterURL ?? coverURL
    }

    /// The episodes shown: the picked season's, in watching order.
    var shownEpisodes: [PlayerEpisode] {
        let list = MediaPlaybackBuilder.playerEpisodes(episodes)
        guard let season, !seasons.isEmpty else { return list }
        return list.filter { Double($0.season ?? 0) == season }
    }

    var hasSubAndDub: Bool {
        (detail?.item.dubCount ?? 0) > 0 && (detail?.item.subCount ?? 0) > 0
    }

    /// Sub | Dub shows for anime whose source lists both.
    var showsSubDub: Bool {
        isAnime && hasSubAndDub
    }

    /// The title's key in the per-title track memory, which the player reads too.
    var kindKey: String? {
        media?.id.map { TitleTrackMemory.key(mediaID: $0, title: title) }
    }

    /// The viewer's Sub / Dub for this title: one value for the show page, the source sheet and the player.
    func chooseKind(_ kind: StreamKind) {
        guard kind == .sub || kind == .dub else { return }
        self.kind = kind
        if let kindKey {
            TitleTrackMemory.shared.setKind(kind, for: kindKey)
        }
    }

    /// The title's remembered choice (also after the player changed it).
    func restoreKind() {
        guard let kindKey, let stored = TitleTrackMemory.shared.kind(for: kindKey), stored == .sub || stored == .dub
        else { return }
        kind = stored
    }

    /// The last episode with progress, for resuming.
    var lastWatchedID: Int64? {
        MediaPlaybackBuilder.playerEpisodes(episodes).last { $0.seen || $0.positionMs > 0 }?.id
    }

    var resumeEpisode: PlayerEpisode? {
        MediaPlaybackBuilder.resumeEpisode(MediaPlaybackBuilder.playerEpisodes(episodes), lastWatchedID: lastWatchedID)
    }

    /// "Resume S1·E5", "Play S1·E6", "Play".
    var playLabel: String {
        guard let episode = resumeEpisode else { return "Play" }
        if isMovie {
            return episode.positionMs > 0 && !episode.seen ? "Resume" : "Play"
        }
        let verb = episode.positionMs > 0 && !episode.seen ? "Resume" : "Play"
        let label = displayed(episode).shortLabel
        return lastWatchedID == nil && episode.id == episodes.first?.id ? verb : "\(verb) \(label)"
    }

    // MARK: Loading

    func load(app: AppModel) async {
        await loadStored(database: app.database)
        if isStremio {
            await loadStremio(app: app)
            return
        }
        if isJellyfin {
            await loadJellyfin(app: app)
            return
        }
        if isShare {
            await loadShare(app: app)
            return
        }
        if isLocalVideo {
            await loadLocalVideo(app: app)
            return
        }
        if isAniList {
            await app.media.start()
            await loadAniList(app: app)
            return
        }
        await app.media.start()
        guard let host = await app.media.host(for: target.sourceID) else {
            if media == nil {
                error = MediaPlaybackError.sourceMissing("This source").localizedDescription
            }
            return
        }
        loading = true
        defer { loading = false }
        baseURL = host.description.info.baseUrl
        do {
            let (fresh, list) = try await MediaUpdateStore.fetch(host: host, url: target.url)
            detail = fresh
            sourceExtras = Dictionary(
                list.map { ($0.url, EpisodeExtras.fromSource($0)) }.filter { !$0.1.isEmpty },
                uniquingKeysWith: { first, _ in first }
            )
            try await store(fresh, episodes: list, database: app.database)
            error = nil
            Task { await loadInfo(app: app) }
        } catch let challenge as ChallengeRequired {
            self.challenge = WebPage(url: challenge.url)
        } catch is CancellationError {
            return
        } catch {
            if media == nil || episodes.isEmpty {
                self.error = error.localizedDescription
            }
            Task { await loadInfo(app: app) }
        }
    }

    func loadStored(database: AppDatabase) async {
        guard let stored = try? await database.media(sourceID: target.sourceID, url: target.url) else { return }
        media = stored
        restoreKind()
        if let id = stored.id {
            episodes = await (try? database.episodes(mediaID: id)) ?? []
        }
    }

    private func store(_ fresh: MediaDetail, episodes list: [MediaEpisode], database: AppDatabase) async throws {
        let result = try await MediaUpdateStore.store(fresh, episodes: list, target: target, database: database)
        media = result.media
        restoreKind()
        if let id = result.media.id {
            episodes = try await database.episodes(mediaID: id)
        }
        if result.added > 0 {
            MediaModeStore.shared.libraryChanged()
        }
    }

    // MARK: Actions

    func toggleLibrary(database: AppDatabase) async {
        guard let id = media?.id else { return }
        let adding = !inLibrary
        if adding, isStremio {
            // A Stremio anime goes straight into the Anime library (`AnimeOnAdd`).
            await detectBeforeAdding(database: database)
        }
        do {
            try await database.setMediaFavorite(mediaID: id, adding)
            media = try await database.media(id: id)
            Haptics.play(adding ? .success : .toggle)
            MediaModeStore.shared.libraryChanged()
        } catch {
            Haptics.play(.failure)
            self.error = error.localizedDescription
        }
    }

    func setSeen(_ ids: [Int64], _ seen: Bool, database: AppDatabase) async {
        try? await database.setSeen(episodeIDs: ids, seen)
        if isJellyfin {
            let items = episodes.filter { $0.id.map(ids.contains) ?? false }.map(\.url)
            JellyfinHub.current?.markPlayed(sourceID: target.sourceID, itemIDs: items, seen)
        }
        Haptics.play(.toggle)
        await reloadEpisodes(database: database)
        MediaModeStore.shared.libraryChanged()
    }

    /// Marks every episode before `episode` (in watching order) watched.
    func markPreviousSeen(before episode: PlayerEpisode, database: AppDatabase) async {
        let ordered = MediaPlaybackBuilder.playerEpisodes(episodes)
        guard let index = ordered.firstIndex(where: { $0.id == episode.id }) else { return }
        await setSeen(ordered[..<index].map(\.id), true, database: database)
    }

    func reloadEpisodes(database: AppDatabase) async {
        guard let id = media?.id else { return }
        episodes = await (try? database.episodes(mediaID: id)) ?? episodes
    }

    private func stremioPlay(app: AppModel) -> (
        loader: MediaPlaybackBuilder.StreamLoader,
        rest: @Sendable (String) async -> [MediaStream]
    ) {
        Self.stremioPlay(
            app: app,
            entryURL: target.url,
            mediaID: media?.id,
            title: title,
            cinemetaTMDB: cinemeta?.tmdbID,
            cinemetaIMDb: cinemeta?.imdbID,
            year: year.flatMap { Int($0.prefix(4)) },
            prefersRemembered: prefersRememberedSource
        )
    }

    /// Where the title's streams come from, and the server reports for a media server title.
    private func liveLoader(
        app: AppModel,
        incognito: Bool
    ) async throws -> (MediaPlaybackBuilder.StreamLoader, JellyfinReporter?) {
        if isStremio {
            return (withAnimeSources(stremioPlay(app: app).loader, app: app), nil)
        }
        if isJellyfin {
            return try jellyfinPlayback(app: app, incognito: incognito)
        }
        if isShare {
            return try (ShareHub.loader(app.media.shares.browser(target.sourceID)), nil)
        }
        if isLocalVideo {
            return (LocalVideos.loader(), nil)
        }
        if isAniList {
            return (AniListStreams.loader(app: app), nil)
        }
        guard let host = await app.media.host(for: target.sourceID) else {
            throw MediaPlaybackError.sourceMissing(app.media.sourceName(id: target.sourceID))
        }
        return (MediaPlaybackBuilder.loader(host: host, sourceID: target.sourceID), nil)
    }

    /// The player's session for `episode` (nil = resume), with the stored episodes.
    func session(
        app: AppModel,
        episode: PlayerEpisode?,
        startOver: Bool = false,
        incognito: Bool,
        streams override: [MediaStream]? = nil,
        prefersRemembered: Bool = true
    ) async throws -> PresentedPlayback {
        guard let media else { throw MediaPlaybackError.noEpisodes }
        prefersRememberedSource = prefersRemembered
        let (live, reporter) = try await liveLoader(app: app, incognito: incognito)
        let ids = await (try? app.database.externalIDs(mediaID: media.id ?? 0)) ?? [:]
        let malID = detail?.malId ?? ids[MediaExternalProvider.mal].flatMap(Int.init)
        let startURL = episode.flatMap { picked in episodes.first { $0.id == picked.id }?.url }
        // The picked streams first; the rest of the episode's list stays in the player's Sources (a picked torrent's
        // own listing is left out).
        let loader: MediaPlaybackBuilder.StreamLoader = if let override, let startURL {
            { url, category in
                guard SubDubChoice.sameEpisode(url, startURL) else { return try await live(url, category) }
                let rest = await (try? live(url, category)) ?? []
                return await MainActor.run {
                    let key = { (stream: MediaStream) in StreamOffers.torrent(for: stream.url)?.key ?? stream.url }
                    let picked = Set(override.map(key))
                    return override + rest.filter { !picked.contains(key($0)) }
                }
            }
        } else {
            live
        }
        let options = MediaPlaybackBuilder.Options(
            startEpisodeID: episode?.id,
            startPositionMs: startOver ? 0 : nil,
            lastWatchedID: lastWatchedID,
            malID: malID,
            preferredKind: kind,
            incognito: incognito
        )
        var session = try MediaPlaybackBuilder.session(
            media: media,
            episodes: episodes,
            options: options,
            store: MediaPlaybackStore(database: app.database),
            loader: loader
        )
        if isStremio {
            session.imdbID = StremioLibrary.imdbID(fromURL: target.url)
            session = MediaPlaybackBuilder.withRest(session, records: episodes, rest: stremioPlay(app: app).rest)
        } else if isJellyfin {
            session.imdbID = ids[MediaExternalProvider.imdb]
            session = JellyfinEntryStore.withReports(session, reporter: reporter)
        }
        session.playsAsMovie = showKind == .animeFilm || (isAnime && episodes.count <= 1)
        session.offersSubAndDub = isAnime && hasSubAndDub
        session.sourceSwitch = playerSourceSwitch(app: app, incognito: incognito)
        session.knownSources = MediaSourceSwitcher.infos(app: app)
        session.pinnedStreamURL = override?.first?.url
        let database = app.database
        session.callbacks.onClose = { [weak self] in
            self?.restoreKind()
            Task { await self?.reloadEpisodes(database: database) }
        }
        session = MediaPlaybackBuilder.withOffline(session, app: app, animeFilm: showKind == .animeFilm)
        return PresentedPlayback(session: MediaPlaybackBuilder.withTracking(
            MediaPlaybackBuilder.withLibraryRefresh(session),
            app: app
        ))
    }
}
