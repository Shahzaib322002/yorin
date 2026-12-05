import Foundation
import MangaData
import MediaCore

/// The show page's tabs, in order. A tab with nothing to show is left out.
enum ShowTab: String, CaseIterable, Identifiable {
    case episodes = "Episodes"
    case moreLikeThis = "More like this"
    case cast = "Cast"
    case relations = "Relations"
    case details = "Details"

    var id: String {
        rawValue
    }
}

/// A title in More like this.
struct ShowSimilarTitle: Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var year: Int?
    var posterURL: String?
    var isMovie: Bool
    /// Known straight away (Trakt); TMDB titles look it up when tapped.
    var imdbID: String?
    var tmdb: TMDBTitle?
}

/// What the tabbed show page adds to the detail model: AniList / Cinemeta / TMDB info, the kind's identity, the
/// header's facts, the tabs and the Episodes tab's decorated, filtered rows.
extension MediaDetailModel {
    var isAnime: Bool {
        mediaKind == .anime
    }

    var anilist: AniListShow? {
        info?.anilist
    }

    var cinemeta: CinemetaMeta? {
        info?.cinemeta
    }

    var tmdb: TMDBDetails? {
        info?.tmdb
    }

    /// The page's identity: anime films (AniList format MOVIE, at most one episode) get the movie layout.
    var showKind: ShowKind {
        // A Stremio movie stored as anime is an anime film.
        let format = anilist?.format ?? (isStremio && target.url.hasPrefix("movie/") ? "MOVIE" : nil)
        return ShowKind(kind: mediaKind, aniListFormat: format, episodeCount: episodes.count)
    }

    /// The source's year, AniList's, then Cinemeta's / TMDB's.
    var year: String? {
        if let year = anilist?.seasonYear ?? anilist?.startDate?.year {
            return String(year)
        }
        if let year = detail?.item.year.map({ String($0.prefix(4)) }) ?? media?.year.map(String.init) {
            return year
        }
        if let year = tmdb?.firstYear {
            return String(year)
        }
        return cinemeta?.releaseInfo.map { String($0.prefix(4)) }
    }

    /// The anime and TV header's facts, one per line.
    var facts: [ShowFact] {
        if isAnime {
            let facts = ShowFacts.anime(
                year: year,
                format: AniListShowClient.humanize(anilist?.format) ?? detail?.item.type,
                episodes: anilist?.episodes ?? (episodes.isEmpty ? nil : episodes.count),
                status: anilist?.status ?? detail?.status,
                studio: anilist?.studios.first ?? detail?.studios.first
            )
            return seasonHeader.map { [ShowFact(icon: "square.stack", text: $0)] + facts } ?? facts
        }
        let seasonCount = Set(episodes.map(\.seasonNumber).filter { $0 > 0 }).count
        let ended = tmdb?.status.map { $0 == "Ended" || $0 == "Canceled" } ?? false
        return ShowFacts.tv(
            years: ShowFacts.years(cinemeta?.releaseInfo, first: tmdb?.firstYear, last: tmdb?.lastYear, ended: ended)
                ?? year,
            certification: tmdb?.certification,
            seasons: tmdb?.seasons ?? (seasonCount > 0 ? seasonCount : nil),
            episodes: tmdb?.episodes ?? (episodes.isEmpty ? nil : episodes.count),
            status: tmdb?.status ?? detail?.status,
            network: tmdb?.networks.first ?? detail?.studios.first,
            runtimeMinutes: tmdb?.runtimeMinutes ?? ShowFacts.minutes(cinemeta?.runtime)
        )
    }

    /// The movie page's line: `2021 · 2h 35m · PG-13` (anime films: AniList's year and length).
    var movieFacts: String {
        let minutes = tmdb?.runtimeMinutes ?? anilist?.durationMinutes ?? ShowFacts.minutes(cinemeta?.runtime)
        return ShowFacts.movie(year: year, runtimeMinutes: minutes, certification: tmdb?.certification)
    }

    /// The source's poster, else AniList's cover, else the meta's.
    var posterURL: String? {
        coverURL ?? anilist?.cover ?? cinemeta?.poster
    }

    /// The art behind the header, blurred as on the manga page for every kind (v55 feedback): the wide art
    /// (AniList's banner, the backdrop) when there is one, else the poster.
    var hero: ShowHero {
        .blurred(anilist?.banner ?? cinemeta?.background ?? media?.backgroundURL ?? posterURL)
    }

    /// The movie header's facts: `2021 · PG-13`, the runtime `2h 35m`, the director (an anime film: its studio).
    var movieFactsList: [ShowFact] {
        var facts: [ShowFact] = []
        let first = [year, tmdb?.certification].compactMap(\.self).joined(separator: " · ")
        if !first.isEmpty {
            facts.append(ShowFact(icon: "calendar", text: first))
        }
        let minutes = tmdb?.runtimeMinutes ?? anilist?.durationMinutes ?? ShowFacts.minutes(cinemeta?.runtime)
        if let runtime = minutes.flatMap(ShowFacts.hoursAndMinutes) {
            facts.append(ShowFact(icon: "clock", text: runtime))
        }
        let maker = isAnime ? anilist?.studios.first ?? detail?.studios.first : cinemeta?.directors.first
        if let maker, !maker.isEmpty {
            facts.append(ShowFact(icon: isAnime ? "paintbrush" : "person", text: maker))
        }
        return facts
    }

    var longDescription: String? {
        descriptionText ?? anilist?.description ?? cinemeta?.description
    }

    var shownGenres: [String] {
        let own = genres
        if !own.isEmpty {
            return own
        }
        return anilist?.genres ?? cinemeta?.genres ?? []
    }

    /// The source's trailer (Stremio `trailers` / `trailerStreams`), else TMDB's official one. YouTube.
    var trailerURL: URL? {
        let key = cinemeta?.trailers.first ?? tmdb?.trailerKey
        return key.flatMap { URL(string: "https://www.youtube.com/watch?v=\($0)") }
    }

    var hasCast: Bool {
        if isAnime {
            return !(anilist?.characters ?? []).isEmpty
        }
        return !(tmdb?.cast ?? []).isEmpty || !(cinemeta?.cast ?? []).isEmpty
    }

    var tabs: [ShowTab] {
        var tabs: [ShowTab] = []
        let kind = showKind
        if !kind.usesMovieLayout {
            tabs.append(.episodes)
        }
        if !kind.isAnime {
            tabs.append(.moreLikeThis)
        }
        if hasCast {
            tabs.append(.cast)
        }
        if kind.isAnime, !(info?.relations ?? []).isEmpty {
            tabs.append(.relations)
        }
        tabs.append(.details)
        return tabs
    }

    /// The movie's (or anime film's) single episode.
    var movieEpisode: PlayerEpisode? {
        MediaPlaybackBuilder.playerEpisodes(episodes).first
    }

    /// "Play", "Resume · 52 min left", "Play · Watched".
    var moviePlayTitle: String {
        guard let episode = movieEpisode else { return "Play" }
        if episode.seen {
            return "Play · Watched"
        }
        if episode.positionMs > 0 {
            let left = episode.durationMs > episode.positionMs
                ? MediaTimeText.left(episode.durationMs - episode.positionMs) : nil
            return left.map { "Resume · \($0)" } ?? "Resume"
        }
        return "Play"
    }

    var movieProgress: Double {
        guard let episode = movieEpisode, !episode.seen, episode.durationMs > 0 else { return 0 }
        return Double(episode.positionMs) / Double(episode.durationMs)
    }

    /// The picked season's episodes with the source's, ani.zip's and Cinemeta's extras filled in.
    var decoratedEpisodes: [ShowEpisode] {
        let catalogues = EpisodeExtras.Catalogues(
            source: sourceExtras,
            aniZip: info?.episodeExtras ?? [:],
            cinemeta: cinemeta?.videos ?? [:]
        )
        let urls = Dictionary(episodes.compactMap { row in row.id.map { ($0, row.url) } }) { first, _ in first }
        let offset = episodeOffset
        return shownEpisodes.map { episode in
            let episode = displayed(episode, offset: offset)
            let extra = EpisodeExtras.merged(
                url: urls[episode.id] ?? "",
                number: episode.number,
                season: Double(episode.season ?? 0),
                from: catalogues
            )
            return ShowEpisode(episode, extra: extra)
        }
    }

    /// The rows the Episodes tab lists, after search, filters and sort.
    var visibleEpisodes: [ShowEpisode] {
        display.apply(decoratedEpisodes, query: query)
    }

    /// The title's page: IMDb for Stremio items (else Stremio's web page), otherwise the source's page.
    var webURL: URL? {
        if isStremio {
            return URL(string: StremioLibrary.webURL(entryURL: target.url))
        }
        if let url = URL(string: target.url), url.scheme != nil {
            return url
        }
        guard var base = baseURL, !base.isEmpty else { return nil }
        while base.hasSuffix("/") {
            base.removeLast()
        }
        return URL(string: base + (target.url.hasPrefix("/") ? "" : "/") + target.url)
    }

    // MARK: Actions

    func setDisplay(_ new: EpisodeDisplay) {
        display = new
        displayStore.set(Self.displayKey(target), new)
        displayIsOwn = true
    }

    /// Makes the current options the default for every title and drops this title's own copy.
    func useDisplayForAll() {
        displayStore.setDefault(Self.displayKey(target), display)
        displayIsOwn = false
    }

    func markAll(seen: Bool, database: AppDatabase) async {
        let ids = episodes.filter { $0.seen != seen }.compactMap(\.id)
        guard !ids.isEmpty else { return }
        await setSeen(ids, seen, database: database)
    }

    /// AniList for anime (by the source's AniList / MAL id, the stored ids, else the title), Cinemeta (plus TMDB
    /// with a token) for Movies & TV with an IMDb id. Once per page.
    func loadInfo(app: AppModel) async {
        guard info == nil, !infoLoading else { return }
        infoLoading = true
        defer { infoLoading = false }
        let ids = await (try? app.database.externalIDs(mediaID: media?.id ?? 0)) ?? [:]
        // A Stremio title stored as anime keeps Cinemeta's info: its episodes are Cinemeta's seasons.
        if isAnime, !isStremio {
            let trusted = detail?.anilistId.map(Int64.init) ?? seasonAniListID
                ?? ids[MediaExternalProvider.anilist].flatMap(Int64.init)
            anilistLinked = trusted != nil
            info = await ShowInfoStore.anime(
                anilistID: trusted,
                malID: detail?.malId.map(Int64.init) ?? ids[MediaExternalProvider.mal].flatMap(Int64.init),
                title: detail?.title ?? media?.title
            )
            await loadSeasons(app: app, trustedID: trusted)
        } else if let meta = stremioMeta {
            info = await ShowInfoStore.tv(meta: meta, movie: isMovie)
        } else if let imdb = detail.flatMap(CinemetaMeta.imdbID(of:)) ?? ids[MediaExternalProvider.imdb]
            ?? StremioLibrary.imdbID(fromURL: target.url) {
            info = await ShowInfoStore.tv(imdbID: imdb, movie: isMovie)
        } else {
            info = ShowInfo()
        }
    }

    /// More like this: TMDB's recommendations (with a token), else Trakt's related titles. Once per page.
    func loadSimilar(app: AppModel) async {
        guard similar == nil, !similarLoading else { return }
        similarLoading = true
        defer { similarLoading = false }
        if let recommended = tmdb?.recommendations, !recommended.isEmpty {
            similar = recommended.prefix(30).map { title in
                ShowSimilarTitle(
                    id: "tmdb:\(title.isTV ? "tv" : "movie"):\(title.id)",
                    title: title.title,
                    year: title.year,
                    posterURL: title.posterURL,
                    isMovie: !title.isTV,
                    tmdb: title
                )
            }
            return
        }
        let imdb = cinemeta?.imdbID ?? StremioLibrary.imdbID(fromURL: target.url)
        guard let imdb, imdb.hasPrefix("tt") else {
            similar = []
            return
        }
        similar = await ShowSimilarLoader.related(app: app, imdbID: imdb, movie: isMovie)
    }
}
