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
    /// A Stremio item's meta, as the show page reads it.
    var stremioMeta: CinemetaMeta?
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

    /// Seasons above 0, when there is more than one.
    var seasons: [Double] {
        let all = Set(episodes.map(\.seasonNumber).filter { $0 > 0 })
        return all.count > 1 ? all.sorted() : []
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

    /// The player's session for `episode` (nil = resume), with the stored episodes.
    func session(
        app: AppModel,
        episode: PlayerEpisode?,
        startOver: Bool = false,
        incognito: Bool,
        streams override: [MediaStream]? = nil
    ) async throws -> PresentedPlayback {
        guard let media else { throw MediaPlaybackError.noEpisodes }
        let live: MediaPlaybackBuilder.StreamLoader
        if isStremio {
            live = Self.stremioLoader(hub: app.media.stremio, entryURL: target.url)
        } else if isAniList {
            live = AniListStreams.loader(app: app)
        } else {
            guard let host = await app.media.host(for: target.sourceID) else {
                throw MediaPlaybackError.sourceMissing(app.media.sourceName(id: target.sourceID))
            }
            live = MediaPlaybackBuilder.loader(host: host, sourceID: target.sourceID)
        }
        let ids = await (try? app.database.externalIDs(mediaID: media.id ?? 0)) ?? [:]
        let malID = detail?.malId ?? ids[MediaExternalProvider.mal].flatMap(Int.init)
        let startURL = episode.flatMap { picked in episodes.first { $0.id == picked.id }?.url }
        let loader: MediaPlaybackBuilder.StreamLoader = if let override, let startURL {
            { url, category in
                SubDubChoice.sameEpisode(url, startURL) ? override : try await live(url, category)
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
        }
        session.playsAsMovie = showKind == .animeFilm || (isAnime && episodes.count <= 1)
        session.offersSubAndDub = isAnime && hasSubAndDub
        session.sourceSwitch = playerSourceSwitch(app: app, incognito: incognito)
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
