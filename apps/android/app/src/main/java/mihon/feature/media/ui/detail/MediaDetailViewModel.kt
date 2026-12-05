package mihon.feature.media.ui.detail

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Assisted
import dev.zacsweers.metro.AssistedFactory
import dev.zacsweers.metro.AssistedInject
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactory
import dev.zacsweers.metrox.viewmodel.ManualViewModelAssistedFactoryKey
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import mihon.feature.media.core.CinemetaClient
import mihon.feature.media.core.EpisodeExtra
import mihon.feature.media.core.EpisodeExtras
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.ShowRelation
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamLookup
import mihon.feature.media.core.SubDubChoice
import mihon.feature.media.download.ChosenDownload
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.DownloadPhase
import mihon.feature.media.download.DownloadStreamFilter
import mihon.feature.media.download.MediaDownloadItem
import mihon.feature.media.download.MediaDownloads
import mihon.feature.media.download.NoDownload
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaSourceHost
import mihon.feature.media.runtime.MediaSourceInfo
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.seasons.AnimeSeason
import mihon.feature.media.seasons.AnimeSeasonFinder
import mihon.feature.media.seasons.AnimeSeasonList
import mihon.feature.media.seasons.AnimeSeasonSourceMap
import mihon.feature.media.seasons.AnimeSeasons
import mihon.feature.media.seasons.AnimeSeasonsStore
import mihon.feature.media.stremio.AnimeDetect
import mihon.feature.media.stremio.AnimeDetector
import mihon.feature.media.stremio.StremioLibrary
import mihon.feature.media.stremio.StremioRef
import mihon.feature.media.switcher.EntryChoice
import mihon.feature.media.switcher.MatchNote
import mihon.feature.media.switcher.MediaSourceSwitcher
import mihon.feature.media.switcher.Switched
import mihon.feature.media.switcher.WatchChoice
import mihon.feature.media.tracking.CatchUp
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.tracking.TrackRow
import mihon.feature.media.tracking.TrackingNotice
import mihon.feature.media.tracking.TrackingRules
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.media.ui.library.MediaCategoryEditor
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.feature.media.ui.library.MediaLibraryGrouping
import mihon.feature.media.ui.library.formatNumber
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaCategory
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import mihon.feature.media.runtime.MediaEpisode as RemoteEpisode

/** An episode row: the source's episode with the user's progress once the entry is stored. */
data class EpisodeRow(
    val url: String,
    val number: Double,
    val season: Double,
    val title: String?,
    val still: String?,
    val durationMs: Long,
    val positionMs: Long,
    val seen: Boolean,
    val filler: Boolean,
    val id: Long?,
    val airDateMs: Long? = null,
    /** Out of 10. */
    val rating: Double? = null,
) {
    val progress: Float get() = if (durationMs > 0 && !seen) positionMs.toFloat() / durationMs else 0f

    /** Fills what the source left out from [extra]: a real title, still, length, air date and rating. */
    fun withExtra(extra: EpisodeExtra?): EpisodeRow {
        if (extra == null) return this
        return copy(
            title = title?.takeUnless { EpisodeExtras.isGeneric(it) } ?: extra.title ?: title,
            still = still ?: extra.image,
            durationMs = durationMs.takeIf { it > 0 } ?: extra.runtimeMinutes?.let { it * 60_000L } ?: 0,
            airDateMs = airDateMs ?: extra.airDateMs,
            rating = rating ?: extra.rating,
        )
    }

    companion object {
        fun stored(episode: MediaEpisode) = EpisodeRow(
            url = episode.url,
            number = episode.episodeNumber,
            season = episode.seasonNumber,
            title = episode.name.ifBlank { null },
            still = episode.previewUrl,
            durationMs = episode.durationMs,
            positionMs = episode.positionMs,
            seen = episode.seen,
            filler = episode.filler,
            id = episode.id,
        )

        fun remote(episode: RemoteEpisode) = EpisodeRow(
            url = episode.url,
            number = episode.number,
            season = MediaSync.seasonOf(episode) ?: -1.0,
            title = episode.title,
            still = episode.thumbnail,
            durationMs = MediaSync.durationMsOf(episode),
            positionMs = 0,
            seen = false,
            filler = MediaSync.isFiller(episode),
            id = null,
        )
    }
}

@AssistedInject
class MediaDetailViewModel(
    @Assisted private val sourceId: Long,
    @Assisted private val url: String,
    /** The AniList entry the season row switched to; trusted over a title lookup (docs/anime-seasons.md). */
    @Assisted private val seasonAnilistId: Long?,
    private val manager: MediaSourceManager,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val sync: MediaSync,
    private val launcher: MediaPlaybackLauncher,
    private val preferences: MediaPreferences,
    private val tracking: MediaTrackingManager,
    private val showInfo: MediaShowInfo,
    private val relationFinder: RelationFinder,
    private val providers: MediaProviders,
    private val categoryRepository: MediaCategoryRepository,
    private val mediaDownloads: MediaDownloads,
    private val seasonsStore: AnimeSeasonsStore,
    private val seasonFinder: AnimeSeasonFinder,
    private val seasonSources: AnimeSeasonSourceMap,
    private val switcher: MediaSourceSwitcher,
    private val animeDetector: AnimeDetector,
) : ViewModel() {

    @AssistedFactory
    @ManualViewModelAssistedFactoryKey
    @ContributesIntoMap(AppScope::class)
    interface Factory : ManualViewModelAssistedFactory {
        fun create(sourceId: Long, url: String, seasonAnilistId: Long?): MediaDetailViewModel
    }

    data class State(
        val loading: Boolean = true,
        val error: Throwable? = null,
        val detail: MediaDetail? = null,
        val media: Media? = null,
        val episodes: List<EpisodeRow> = emptyList(),
        val season: Double? = null,
        val category: String? = null,
        val dubAvailable: Boolean = false,
        val sourceName: String? = null,
        val baseUrl: String? = null,
        val tracks: List<TrackRow> = emptyList(),
        /** Logged-in trackers for this kind of entry that it isn't linked to yet. */
        val unlinked: List<AnimeTrackerApi> = emptyList(),
        val personalScore: Int? = null,
        val catchUp: CatchUp? = null,
        /** The page knows its AniList entry for sure (the source's id, the season row's or a stored link). */
        val anilistLinked: Boolean = false,
        /** "Watching from": the choices (loaded with the page) and the current one; null = all sources. */
        val watchChoices: List<WatchChoice> = emptyList(),
        val watchFrom: String? = null,
        /** The automatic AniList match that brought the title here, until the user dismisses or changes it. */
        val matchNote: MatchNote? = null,
        /** The tracker whose search dialog is open. */
        val searchFor: AnimeTrackerApi? = null,
        val info: ShowInfo? = null,
        val infoLoading: Boolean = false,
        /** Air dates and ratings the source put on its episodes, by episode URL. */
        val sourceExtras: Map<String, EpisodeExtra> = emptyMap(),
        val display: EpisodeDisplay = EpisodeDisplay(),
        val displayIsOwn: Boolean = false,
        val query: String = "",
        /** The entry's kind as its source reports it, before it is stored. */
        val sourceKind: MediaKind? = null,
        /** The YouTube id of the trailer the source gave. */
        val trailer: String? = null,
        /** The categories sheet: every category, and the entry's. */
        val categories: List<MediaCategory> = emptyList(),
        val categoryIds: List<Long> = emptyList(),
        /** The AniList entry the season row opened this page for. */
        val seasonAnilistId: Long? = null,
        /** The franchise's season row (anime with an AniList id); null until looked up or without one. */
        val franchise: AnimeSeasonList? = null,
        val seasonSearching: Long? = null,
        /** The season this source doesn't have, for the "Not on <source>" card. */
        val seasonMissing: AnimeSeason? = null,
        val seasonSearchingOthers: Boolean = false,
        /** A Stremio (Cinemeta) title: its metadata stays Cinemeta's even when it is stored as anime. */
        val fromStremio: Boolean = false,
        /** The Stremio title is anime (docs/stremio-anime-detect.md): AniList's ids for it. */
        val detectedAnime: AnimeDetect.Ids? = null,
    ) {
        /** A library title saved as TV or a movie that is anime: "Move to Anime". */
        val offersMoveToAnime: Boolean
            get() = detectedAnime != null && media?.favorite == true && media.kind != MediaKind.ANIME

        /** The source's AniList id, the one the season row opened the page for, else what the info lookup found. */
        val currentAnilistId: Long? get() = detail?.anilistId ?: seasonAnilistId ?: info?.anilist?.id

        /** Anime whose franchise has two seasons or more (Stremio never gets a row). */
        val showsSeasonRow: Boolean
            get() {
                val id = currentAnilistId ?: return false
                return kind == MediaKind.ANIME && franchise?.isShown(id) == true
            }

        /** "Season 2 of 3" for the header; null for extras and single seasons. */
        val seasonHeader: AnimeSeasonList.Header?
            get() = currentAnilistId?.takeIf { showsSeasonRow }?.let { franchise?.header(it) }

        /** What the page subtracts from the source's numbers when it counts on from the previous season. */
        val episodeOffset: Double
            get() {
                val franchise = franchise ?: return 0.0
                val season = currentAnilistId?.takeIf { showsSeasonRow }?.let(franchise::season) ?: return 0.0
                if (!season.isMain) return 0.0
                return AnimeSeasons.episodeOffset(
                    episodes.map { it.number },
                    season.episodes,
                    franchise.priorEpisodes(season.id),
                ).toDouble()
            }

        /**
         * [row] as the page shows it, renumbered within its season ("Episode 25" reads "Episode 1"); storage,
         * tracking and the player keep the source's numbers.
         */
        fun displayed(row: EpisodeRow, offset: Double = episodeOffset): EpisodeRow {
            if (offset <= 0 || row.number <= offset) return row
            val number = row.number - offset
            val old = formatNumber(row.number)
            val name = row.title?.trim()
            val genericTitle = name.equals("episode $old", ignoreCase = true) || name == "EP $old" || name == old
            return row.copy(
                number = number,
                title = if (genericTitle) "Episode ${formatNumber(number)}" else row.title,
            )
        }

        /** Numbered seasons in order, then Specials (season 0). */
        val seasons: List<Double> get() = SeasonCards.ordered(episodes.map { it.season })

        /** The picked season, else the one to resume in, else the first. */
        val shownSeason: Double?
            get() = season ?: resume?.season?.takeIf { it > 0 } ?: seasons.firstOrNull()
        val visibleEpisodes: List<EpisodeRow>
            get() = if (seasons.size > 1 && shownSeason != null) {
                episodes.filter { it.season == shownSeason }
            } else {
                episodes
            }
        val favorite: Boolean get() = media?.favorite == true
        val kind: MediaKind get() = media?.kind ?: sourceKind ?: MediaKind.ANIME

        /** Sub | Dub beside Play: anime whose source lists both. */
        val showsSubDub: Boolean get() = dubAvailable && kind == MediaKind.ANIME
        val isMovie: Boolean
            get() = kind == MediaKind.MOVIE || (kind != MediaKind.ANIME && detail?.item?.type?.lowercase() == "movie")

        /** An anime film: AniList (or Stremio) calls it a movie and the source has at most one episode. */
        val animeMovie: Boolean
            get() = kind == MediaKind.ANIME && episodes.size <= 1 &&
                (info?.anilist?.format == "MOVIE" || (fromStremio && detail?.item?.type?.lowercase() == "movie"))

        /** The movie page (one Play, no episode list), for movies and anime films alike. */
        val movieLayout: Boolean get() = isMovie || animeMovie

        /** Which part of the app the page belongs to: its accent, hero and tabs. */
        val showKind: ShowKind
            get() = when {
                isMovie -> ShowKind.MOVIE
                kind == MediaKind.TV -> ShowKind.TV
                else -> ShowKind.ANIME
            }

        /** The episode the floating button plays: where the user left off, else the first unwatched. */
        val resume: EpisodeRow?
            get() {
                val inProgress = episodes.firstOrNull { !it.seen && it.positionMs > 0 }
                if (inProgress != null) return inProgress
                val last = episodes.indexOfLast { it.seen }
                return episodes.drop(last + 1).firstOrNull { !it.seen } ?: episodes.firstOrNull()
            }
        val started: Boolean get() = episodes.any { it.seen || it.positionMs > 0 }

        /** The season's episodes with the source's, ani.zip's and Cinemeta's extras filled in. */
        fun decorated(): List<EpisodeRow> {
            val aniZip = info?.episodeExtras.orEmpty()
            val videos = info?.cinemeta?.videos.orEmpty()
            val tmdbRatings = info?.tmdbEpisodeRatings.orEmpty()
            val offset = episodeOffset
            return visibleEpisodes.map { displayed(it, offset) }.map { row ->
                val whole = row.number.toInt().takeIf { it.toDouble() == row.number }
                val code = whole?.let { row.season.toInt().coerceAtLeast(1) to it }
                val fromTmdb = code?.let { tmdbRatings[it] }?.let { EpisodeExtra(rating = it) }
                val fromCatalog = whole?.let { number -> aniZip[number] ?: videos[code] }?.orElse(fromTmdb) ?: fromTmdb
                row.withExtra(sourceExtras[row.url]?.orElse(fromCatalog) ?: fromCatalog)
            }
        }
    }

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    /** Downloads by stored episode id. */
    val downloads: StateFlow<Map<Long, MediaDownloadItem>> = mediaDownloads.items
        .map { items -> items.associateBy { it.info.episodeId } }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyMap())

    private val key = "$sourceId|$url"
    private val displayStore = EpisodeDisplayStore(preferences)
    private val storeLock = Mutex()
    private var remoteEpisodes: List<RemoteEpisode> = emptyList()
    private var synced = false
    private var observeJob: Job? = null

    /** The JS source, for its Cloudflare check; null for Stremio. */
    val host: MediaSourceHost? get() = manager.source(sourceId)

    private var providerInfo: MediaSourceInfo? = null
    private val isStremio = sourceId == MediaSources.STREMIO_ID
    private val server get() = providers.servers.provider(sourceId)

    /** A tracker couldn't be linked: its name and the error. */
    private val _bindFailures = MutableSharedFlow<Pair<String, String>>(extraBufferCapacity = 4)
    val bindFailures: SharedFlow<Pair<String, String>> = _bindFailures

    private var pendingSearch: List<AnimeTrackerApi> = emptyList()
    private var pulled = false

    val trackingNotices get() = tracking.notice

    init {
        _state.update {
            it.copy(
                category = preferences.preferredCategory(key).get().ifBlank { null },
                // Known before loading, so the loading screen is already in the right identity.
                sourceKind = if (sourceId == MediaSources.ANILIST_ID) {
                    MediaKind.ANIME
                } else if (isStremio) {
                    if (StremioRef.parse(url)?.type == "movie") MediaKind.MOVIE else MediaKind.TV
                } else {
                    manager.source(sourceId)?.info?.let { MediaSync.kindOf(it, null) }
                },
                display = displayStore.get(key),
                displayIsOwn = displayStore.hasOwn(key),
                seasonAnilistId = seasonAnilistId,
                fromStremio = isStremio,
            )
        }
        viewModelScope.launch { tracking.revision.collect { refreshTracking() } }
        // The title's Sub / Dub also changes in the player and the source sheet: the page follows.
        viewModelScope.launch {
            preferences.preferredCategory(key).changes().collect { stored ->
                val category = stored.ifBlank { null }
                if (category != _state.value.category) _state.update { it.copy(category = category) }
            }
        }
        viewModelScope.launch {
            mediaRepository.getByUrlAndSourceId(url, sourceId)?.let { observe(it) }
            load()
        }
    }

    fun load() {
        viewModelScope.launch {
            _state.update { it.copy(loading = true, error = null) }
            try {
                val host = providers.require(sourceId)
                providerInfo = host.info
                val options = MediaOptions(category = _state.value.category)
                val detail = host.getDetail(url, options)
                remoteEpisodes = detail.episodes.ifEmpty { host.episodesOf(url, options) }
                synced = false
                val sourceExtras = remoteEpisodes.associate { it.url to EpisodeExtras.fromSource(it.raw) }
                    .filterValues { it != EpisodeExtra() }
                _state.update { state ->
                    state.copy(
                        loading = false,
                        sourceExtras = sourceExtras,
                        detail = detail,
                        sourceName = host.name,
                        baseUrl = host.info.baseUrl,
                        sourceKind = MediaKind.ANIME.takeIf { state.detectedAnime != null && isStremio }
                            ?: MediaSync.kindOf(host.info, detail.item.type),
                        trailer = (detail.raw["trailer"] as? JsonPrimitive)?.content,
                        dubAvailable = (detail.item.dubCount ?: 0) > 0 ||
                            (detail.raw["hasDub"] as? JsonPrimitive)?.booleanOrNull == true,
                        episodes = if (state.media == null) remoteEpisodes.map(EpisodeRow::remote) else state.episodes,
                    )
                }
                refreshTracking()
                loadInfo(detail)
                detectAnime()
                // A stored entry gets the source's latest episodes now; others only once the user acts.
                if (_state.value.media != null) store(null)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e) }
            }
        }
    }

    private fun observe(media: Media) {
        _state.update { it.copy(media = media) }
        if (observeJob != null) return
        viewModelScope.launch {
            refreshTracking()
            pullTracking(media)
        }
        observeJob = viewModelScope.launch {
            episodeRepository.getByMediaIdAsFlow(media.id).collect { stored ->
                val rows = MediaLibraryGrouping.ordered(stored).map(EpisodeRow::stored)
                _state.update { state ->
                    state.copy(
                        episodes = rows.ifEmpty { state.episodes },
                        season = state.season ?: rows.firstOrNull { !it.seen }?.season?.takeIf { it > 0 },
                    )
                }
            }
        }
    }

    /** Writes the entry and episodes to the database the first time the user does something with it. */
    private suspend fun store(favorite: Boolean?): Media = storeLock.withLock {
        val detail = _state.value.detail ?: throw IllegalStateException("Not loaded")
        val current = _state.value.media
        if (current != null && synced && favorite == null) return@withLock current
        val anime = _state.value.detectedAnime?.takeIf {
            AnimeDetect.apply(current?.kind, current?.favorite == true) == AnimeDetect.Apply.STORE_AS_ANIME
        }
        val media = sync.store(
            sourceId,
            url,
            detail,
            providerInfo,
            remoteEpisodes,
            favorite,
            kind = anime?.let { MediaKind.ANIME },
        )
        if (anime != null) writeAnimeIds(media.id, anime)
        synced = true
        observe(media)
        if (current == null) writeSeasonIds(media)
        media
    }

    private fun loadInfo(detail: MediaDetail) {
        if (_state.value.info != null || _state.value.infoLoading) return
        _state.update { it.copy(infoLoading = true) }
        viewModelScope.launch {
            // The source's, the season row's or the stored id, never a title lookup.
            var trusted: Long? = null
            val info = try {
                if (isAnime() && !isStremio) {
                    val ids = _state.value.media?.let { media ->
                        mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
                            .associate { it.provider to it.externalId }
                    }.orEmpty()
                    trusted = detail.anilistId ?: seasonAnilistId ?: ids["anilist"]?.toLongOrNull()
                    showInfo.anime(
                        anilistId = trusted,
                        malId = detail.malId ?: ids["mal"]?.toLongOrNull(),
                        title = detail.item.title.ifBlank { null },
                    )
                } else if (server != null) {
                    // A media server's title: its own cast and details; no other host is asked.
                    ShowInfo(cinemeta = server?.showMeta(url))
                } else {
                    val base = if (isStremio) {
                        ShowInfo(cinemeta = StremioLibrary.showMeta(providers.stremio.meta(url)))
                    } else {
                        CinemetaClient.imdbIdOf(detail.raw, detail.item.id)
                            ?.let { showInfo.tv(it, _state.value.isMovie) }
                            ?: ShowInfo()
                    }
                    val imdb = base.cinemeta?.imdbId?.takeIf { it.startsWith("tt") }
                        ?: CinemetaClient.imdbIdOf(detail.raw, detail.item.id)
                    val kind = if (_state.value.isMovie) MediaKind.MOVIE else MediaKind.TV
                    showInfo.withTmdb(base, kind, detail.tmdbId, imdb)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
            _state.update { it.copy(info = info ?: ShowInfo(), infoLoading = false, anilistLinked = trusted != null) }
            if (isAnime() && !isStremio) loadSeasons(trusted)
        }
    }

    /**
     * The season row from the cache straight away, then fresh from AniList. [trusted] is remembered as this page's
     * entry on its source.
     */
    private suspend fun loadSeasons(trusted: Long?) {
        val id = _state.value.currentAnilistId ?: return
        if (_state.value.franchise?.season(id) == null) {
            val cached = seasonsStore.cached(id)
            _state.update { it.copy(franchise = cached) }
        }
        if (trusted == id) {
            val state = _state.value
            val title = state.detail?.item?.title?.ifBlank { null } ?: state.media?.title.orEmpty()
            val cover = state.detail?.item?.cover ?: state.media?.thumbnailUrl
            seasonSources.remember(sourceId, id, AnimeSeasonSourceMap.Hit(url, title, cover))
            state.media?.let { writeSeasonIds(it) }
        }
        val list = seasonsStore.seasons(id) ?: return
        if (list.season(id) != null) _state.update { it.copy(franchise = list) }
    }

    /**
     * Whether this Stremio title is anime (docs/stremio-anime-detect.md), in the background: a title outside the
     * library becomes anime at once, a library title saved as TV or a movie offers "Move to Anime".
     */
    private fun detectAnime() {
        if (!isStremio || _state.value.detectedAnime != null) return
        viewModelScope.launch {
            val meta = try {
                providers.stremio.meta(url)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                return@launch
            }
            val title = AnimeDetect.title(meta)
            imdbId = title.imdbId
            val ids = (animeDetector.detect(title) as? AnimeDetect.Detection.Anime)?.ids ?: return@launch
            _state.update { it.copy(detectedAnime = ids, sourceKind = MediaKind.ANIME) }
            val media = _state.value.media ?: return@launch
            if (AnimeDetect.apply(media.kind, media.favorite) == AnimeDetect.Apply.STORE_AS_ANIME) markAnime(media)
        }
    }

    private var imdbId: String = ""

    /**
     * Adding a Stremio title to the library waits (a few seconds at most) for whether it is anime, so it is saved in
     * the right library; a slower answer moves it to the Anime library once it comes.
     */
    private suspend fun detectBeforeAdding() {
        if (!isStremio || _state.value.detectedAnime != null) return
        val meta = try {
            providers.stremio.meta(url)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            return
        }
        val title = AnimeDetect.title(meta)
        imdbId = title.imdbId
        val answer = animeDetector.detectForAdd(title, viewModelScope) { late ->
            val ids = (late as? AnimeDetect.Detection.Anime)?.ids ?: return@detectForAdd
            _state.update { it.copy(detectedAnime = ids, sourceKind = MediaKind.ANIME) }
            _state.value.media?.takeIf { it.kind != MediaKind.ANIME }?.let { markAnime(it) }
        }
        val ids = (answer as? AnimeDetect.Detection.Anime)?.ids ?: return
        _state.update { it.copy(detectedAnime = ids, sourceKind = MediaKind.ANIME) }
    }

    private suspend fun writeAnimeIds(mediaId: Long, ids: AnimeDetect.Ids) {
        AnimeDetect.externalIds(ids, imdbId).forEach { (provider, id) ->
            mediaRepository.upsertExternalId(MediaExternalId(mediaId, provider, id))
        }
    }

    private suspend fun markAnime(media: Media) {
        val ids = _state.value.detectedAnime ?: return
        val updated = media.copy(kind = MediaKind.ANIME)
        mediaRepository.update(updated)
        writeAnimeIds(media.id, ids)
        _state.update { it.copy(media = updated) }
        refreshTracking()
    }

    /** "Move to Anime": the library title saved as TV or a movie becomes anime, in the Anime library. */
    fun moveToAnime() {
        viewModelScope.launch { _state.value.media?.let { markAnime(it) } }
    }

    /** A page the season row opened writes the AniList (and MAL) id it was opened for when the entry has none. */
    private suspend fun writeSeasonIds(media: Media) {
        val id = seasonAnilistId?.takeIf { it == _state.value.currentAnilistId } ?: return
        val ids = mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
        if (ids.any { it.provider == "anilist" }) return
        mediaRepository.upsertExternalId(MediaExternalId(media.id, "anilist", id.toString()))
        val mal = _state.value.franchise?.season(id)?.malId ?: _state.value.info?.anilist?.malId
        mal?.let { mediaRepository.upsertExternalId(MediaExternalId(media.id, "mal", it.toString())) }
    }

    /** Loads the "Watching from" choices for an anime that can switch source. */
    fun loadWatchChoices(addonsName: String) {
        if (sourceId == MediaSources.STREMIO_ID || _state.value.watchChoices.isNotEmpty()) return
        viewModelScope.launch {
            val choices = runCatching { switcher.choices(addonsName) }.getOrDefault(emptyList())
            val current = if (sourceId == MediaSources.ANILIST_ID) {
                WatchChoice.ADDONS.takeIf { preferences.addonsOnly(key).get() }
            } else {
                WatchChoice.source(sourceId)
            }
            _state.update {
                it.copy(watchChoices = choices, watchFrom = current, matchNote = switcher.note(sourceId, url))
            }
        }
    }

    /**
     * Moves the title to [choice]'s source; returns the moved entry (the page then opens it there).
     * @throws WatchSourceNotFound when that source doesn't have it.
     */
    suspend fun switchSource(choice: WatchChoice): Switched {
        val switched = switcher.switch(store(null), choice.key, choice.name)
        _state.update { it.copy(watchFrom = switcher.current(switched.media)) }
        return switched
    }

    /** Moves the title to the entry the user chose in a source's search ("Not right?" or a fallback). */
    suspend fun switchToChosen(choice: EntryChoice, url: String): Media {
        switcher.forgetNote(sourceId, this.url)
        val moved = switcher.switchToChosen(store(null), choice.sourceId, choice.sourceName, url, choice.identity)
        _state.update { it.copy(watchFrom = switcher.current(moved), matchNote = null) }
        return moved
    }

    /**
     * "Match with AniList": links the entry to the AniList title the user picked (and its MAL id), so tracking, the
     * season row and the Stremio add-ons on for anime (which need the id) work for it.
     */
    fun linkAniList(anilistId: Long, malId: Long?) {
        viewModelScope.launch {
            val media = runCatching { store(null) }.getOrNull() ?: return@launch
            mediaRepository.upsertExternalId(MediaExternalId(media.id, "anilist", anilistId.toString()))
            malId?.let { mediaRepository.upsertExternalId(MediaExternalId(media.id, "mal", it.toString())) }
            val detail = _state.value.detail ?: return@launch
            _state.update { it.copy(info = null, infoLoading = false, franchise = null) }
            loadInfo(detail)
        }
    }

    /** The season's entry on this page's source (remembered, else searched); null marks it missing. */
    suspend fun findSeason(season: AnimeSeason): AnimeSeasonSourceMap.Hit? {
        val state = _state.value
        val franchise = state.franchise ?: return null
        if (season.id == state.currentAnilistId || state.seasonSearching != null) return null
        _state.update { it.copy(seasonMissing = null, seasonSearching = season.id) }
        val hit = try {
            seasonFinder.find(season, franchise, sourceId)
        } finally {
            _state.update { it.copy(seasonSearching = null) }
        }
        if (hit == null) _state.update { it.copy(seasonMissing = season) }
        return hit
    }

    /** "Search other sources": the Relations tab's finder over every installed anime source. */
    suspend fun findSeasonElsewhere(season: AnimeSeason): RelationFinder.Match? {
        if (_state.value.seasonSearchingOthers) return null
        _state.update { it.copy(seasonSearchingOthers = true) }
        val relation = ShowRelation(
            anilistId = season.id,
            malId = season.malId,
            relation = "SEQUEL",
            type = "ANIME",
            title = season.englishTitle ?: season.title,
            altTitle = season.title.takeIf { season.englishTitle != null },
            cover = season.cover,
            format = season.format,
            status = null,
            year = season.year,
            episodes = season.episodes,
        )
        return try {
            relationFinder.find(relation, null)
        } finally {
            _state.update { it.copy(seasonSearchingOthers = false) }
        }
    }

    fun setQuery(query: String) = _state.update { it.copy(query = query) }

    fun setDisplay(display: EpisodeDisplay) {
        displayStore.set(key, display)
        _state.update { it.copy(display = display, displayIsOwn = true) }
    }

    fun useDisplayAsDefault() {
        displayStore.setDefault(key, _state.value.display)
        _state.update { it.copy(displayIsOwn = false) }
    }

    /** Finds a related title on the installed sources; null when none has it. */
    suspend fun findRelation(relation: ShowRelation): RelationFinder.Match? = relationFinder.find(relation, sourceId)

    fun markAllWatched(seen: Boolean) {
        viewModelScope.launch {
            val media = store(null)
            val changed = episodeRepository.getByMediaId(media.id).filter { it.seen != seen }
            changed.forEach {
                episodeRepository.updateProgress(it.id, seen, if (seen) it.positionMs else 0, it.durationMs)
            }
            markOnServer(changed.map { it.url }, seen)
        }
    }

    fun toggleFavorite() {
        viewModelScope.launch {
            val adding = _state.value.media?.favorite != true
            if (adding) detectBeforeAdding()
            var media = store(null)
            // Saved before as TV or a movie (watched, not in the library): adding it puts it in the Anime library.
            if (adding && _state.value.detectedAnime != null && media.kind != MediaKind.ANIME) {
                markAnime(media)
                media = _state.value.media ?: media
            }
            val updated = media.copy(
                favorite = !media.favorite,
                dateAdded = if (!media.favorite) System.currentTimeMillis() else media.dateAdded,
            )
            mediaRepository.update(updated)
            _state.update { it.copy(media = updated) }
        }
    }

    fun setCategory(category: String) {
        if (category == _state.value.category) return
        preferences.preferredCategory(key).set(category)
        _state.update { it.copy(category = category) }
        load()
    }

    fun selectSeason(season: Double) = _state.update { it.copy(season = season) }

    fun setWatched(row: EpisodeRow, seen: Boolean) {
        viewModelScope.launch {
            store(null)
            val episode = episodeFor(row) ?: return@launch
            episodeRepository.updateProgress(episode.id, seen, if (seen) episode.positionMs else 0, episode.durationMs)
            markOnServer(listOf(episode.url), seen)
        }
    }

    fun markPreviousWatched(row: EpisodeRow) {
        viewModelScope.launch {
            val media = store(null)
            val ordered = MediaLibraryGrouping.ordered(episodeRepository.getByMediaId(media.id))
            val index = ordered.indexOfFirst { it.url == row.url }
            val previous = ordered.take(index.coerceAtLeast(0)).filterNot { it.seen }
            previous.forEach {
                episodeRepository.updateProgress(it.id, true, it.positionMs, it.durationMs)
            }
            markOnServer(previous.map { it.url }, true)
        }
    }

    /** Watched marks set by hand on a media server's episodes go to the server too. */
    private fun markOnServer(urls: List<String>, seen: Boolean) {
        if (server == null || urls.isEmpty()) return
        val servers = providers.servers
        servers.background {
            val client = servers.client(sourceId)
            urls.forEach { runCatching { client.setPlayed(it, seen) } }
        }
    }

    private suspend fun episodeFor(row: EpisodeRow): MediaEpisode? {
        val media = _state.value.media ?: return null
        // The address may carry the other kind (`example://dub/…`) than the stored one: it is the same episode.
        return episodeRepository.getByMediaId(media.id).firstOrNull { SubDubChoice.sameEpisode(it.url, row.url) }
    }

    /** Stores the entry and starts the player at [row] (or where the user left off). */
    suspend fun play(context: Context, row: EpisodeRow?, chosen: MediaStream? = null, onlySource: String? = null) {
        val media = store(null)
        val episodeId = row?.let { episodeFor(it)?.id }
        val state = _state.value
        launcher.play(
            context,
            media,
            episodeId,
            chosen,
            offersSubAndDub =
            state.dubAvailable && state.kind == MediaKind.ANIME,
            onlySource = onlySource,
        )
    }

    /** Where to watch to open by itself: Play couldn't start from the last source, or a card asked. */
    val pickerRequests: StateFlow<MediaPlaybackLauncher.PickerRequest?> = launcher.pickerRequests

    /** The episode a [MediaPlaybackLauncher.PickerRequest] is for, once this page shows its title; consumes it. */
    fun takePickerRequest(request: MediaPlaybackLauncher.PickerRequest): EpisodeRow? {
        val state = _state.value
        if (state.media?.id != request.mediaId) return null
        if (request.stale) {
            launcher.consumePickerRequest(request)
            return null
        }
        val row = state.episodes.firstOrNull { it.id != null && it.id == request.episodeId } ?: state.resume
            ?: return null
        launcher.consumePickerRequest(request)
        return row
    }

    /** The add-on, source or server playback last started from: "Continue with …" and Play. Empty until one did. */
    val playSource: StateFlow<String> = preferences.playSource(key).changes()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), preferences.playSource(key).get())

    fun rememberPlaySource(stream: MediaStream) {
        StreamGroups.provider(stream)?.let { preferences.playSource(key).set(it) }
    }

    /** The episode whose "Download from…" chooser is open. */
    private val _downloadPicker = MutableStateFlow<EpisodeRow?>(null)
    val downloadPicker: StateFlow<EpisodeRow?> = _downloadPicker.asStateFlow()

    /** The add-on or server this title downloads from; empty until one was chosen. */
    val downloadSource: StateFlow<String> = preferences.downloadSource(key).changes()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), preferences.downloadSource(key).get())

    /**
     * Stores the entry if needed and queues [row]'s download from the title's remembered source; without one, opens
     * "Download from…". When the source has nothing for the episode the download fails saying so, with a way back
     * to the chooser.
     */
    fun download(row: EpisodeRow) {
        val source = preferences.downloadSource(key).get()
        if (source.isBlank()) {
            _downloadPicker.value = row
            return
        }
        viewModelScope.launch {
            val media = runCatching { store(null) }.getOrNull() ?: return@launch
            val episode = episodeFor(row) ?: return@launch
            mediaDownloads.enqueue(media, episode, chosenDownload(row, media, episode, null, source))
        }
    }

    /** Opens "Download from…" for [row], to pick (and remember) another source. */
    fun chooseDownload(row: EpisodeRow) {
        _downloadPicker.value = row
    }

    fun dismissDownloadPicker() {
        _downloadPicker.value = null
        pickerBatch = emptyList()
    }

    /** The episodes a bulk download queues once "Download from…" (opened for the first of them) has a source. */
    private var pickerBatch: List<EpisodeRow> = emptyList()

    /**
     * A stream picked in "Download from…": remembered as the title's source and queued. For a bulk download it is
     * the first episode's stream and the rest come from the same source.
     */
    fun downloadWith(row: EpisodeRow, stream: MediaStream) {
        _downloadPicker.value = null
        val source = StreamGroups.provider(stream).orEmpty()
        preferences.downloadSource(key).set(source)
        val batch = pickerBatch.takeIf { it.firstOrNull()?.url == row.url }.orEmpty()
        pickerBatch = emptyList()
        if (batch.size > 1) {
            enqueueAll(batch, source) { if (it.url == row.url) stream else null }
            return
        }
        viewModelScope.launch {
            val media = runCatching { store(null) }.getOrNull() ?: return@launch
            val episode = episodeFor(row) ?: return@launch
            mediaDownloads.enqueue(media, episode, chosenDownload(row, media, episode, stream, source))
        }
    }

    /** The episode list's multi-select: the selected episodes' URLs, or null when not selecting. */
    private val _selection = MutableStateFlow<Set<String>?>(null)
    val selection: StateFlow<Set<String>?> = _selection.asStateFlow()

    /** Starts selecting, with [row] selected (from its long-press menu) or none (from "Download…"). */
    fun startSelection(row: EpisodeRow? = null) {
        _selection.value = setOfNotNull(row?.url)
    }

    fun toggleSelected(row: EpisodeRow) {
        _selection.update { it?.let { selected -> EpisodeBulkDownloads.toggle(selected, row.url) } }
    }

    /** Selects every episode the list shows, or none when all are. */
    fun toggleSelectAll(shown: List<EpisodeRow>) {
        _selection.update { it?.let { selected -> EpisodeBulkDownloads.toggleAll(selected, shown) } }
    }

    fun endSelection() {
        _selection.value = null
    }

    fun downloadSelected() {
        val selected = _selection.value ?: return
        _selection.value = null
        downloadMany(EpisodeBulkDownloads.selected(selected, _state.value.episodes, ::hasDownload))
    }

    /** "Download…": the next 5 or 10, every unwatched or every episode of the title. */
    fun bulkDownload(option: BulkDownload) {
        downloadMany(EpisodeBulkDownloads.pick(option, _state.value.episodes, ::hasDownload))
    }

    /** Downloaded, or on its way; a failed download is tried again. */
    private fun hasDownload(row: EpisodeRow): Boolean =
        row.id?.let { mediaDownloads.item(it) }?.let { it.phase != DownloadPhase.FAILED } == true

    /** Queues [rows] in order from the title's remembered source; without one, asks once with "Download from…". */
    private fun downloadMany(rows: List<EpisodeRow>) {
        if (rows.isEmpty()) return
        val source = preferences.downloadSource(key).get()
        if (source.isBlank()) {
            pickerBatch = rows
            _downloadPicker.value = rows.first()
            return
        }
        enqueueAll(rows, source) { null }
    }

    private fun enqueueAll(rows: List<EpisodeRow>, source: String, stream: (EpisodeRow) -> MediaStream?) {
        viewModelScope.launch {
            val media = runCatching { store(null) }.getOrNull() ?: return@launch
            val stored = episodeRepository.getByMediaId(media.id)
            val episodes = rows.mapNotNull { row ->
                val episode = stored.firstOrNull { SubDubChoice.sameEpisode(it.url, row.url) } ?: return@mapNotNull null
                episode to chosenDownload(row, media, episode, stream(row), source)
            }
            mediaDownloads.enqueueAll(media, episodes)
        }
    }

    /**
     * [stream] the first time; otherwise (a retry, or no stream picked) the [source]'s stream for the episode, looked
     * up again since stream links expire.
     */
    private fun chosenDownload(
        row: EpisodeRow,
        media: Media,
        episode: MediaEpisode,
        stream: MediaStream?,
        source: String,
    ): ChosenDownload {
        var picked = stream
        return ChosenDownload {
            val pick = picked ?: run {
                val offer = StreamLookup.run(lanes(row)) { it.all() }
                DownloadStreamFilter.remembered(offer, source)
                    ?: throw IllegalStateException(NoDownload.message(DownloadStreamFilter.missing(offer), source))
            }
            if (source.isNotBlank()) picked = null
            launcher.startForDownload(media, episode, pick)
        }
    }

    fun downloadAction(row: EpisodeRow, action: DownloadAction) {
        val id = row.id ?: return
        mediaDownloads.act(id, action)
    }

    suspend fun lanes(row: EpisodeRow): List<StreamLane> {
        val media = store(null)
        val episode = episodeFor(row) ?: throw IllegalStateException("No episode")
        // Stremio add-ons take ids per season: the season row's entry and the episode's number within it.
        val state = _state.value
        val offset = state.episodeOffset
        val seasonEpisode = (episode.episodeNumber - offset).takeIf { offset > 0 && it >= 1 }?.toInt()
        return launcher.lanes(
            media,
            episode,
            MediaPlaybackLauncher.AnimeSeasonHint(state.currentAnilistId, seasonEpisode),
        )
    }

    private fun isAnime(): Boolean = _state.value.media?.kind?.let { it == MediaKind.ANIME }
        ?: (MediaSync.kindOf(providerInfo, _state.value.detail?.item?.type) == MediaKind.ANIME)

    /** The entry's kind: anime follows AniList / MAL / Kitsu, Movies & TV Trakt and Simkl. */
    private fun kind(): MediaKind = _state.value.media?.kind
        ?: MediaSync.kindOf(providerInfo ?: host?.info, _state.value.detail?.item?.type)

    private suspend fun refreshTracking() {
        val media = _state.value.media
        val loggedIn = tracking.loggedIn(kind())
        if (media == null) {
            _state.update { it.copy(unlinked = loggedIn) }
            return
        }
        val rows = tracking.rows(media.id)
        val linked = rows.map { it.track.trackerId }.toSet()
        _state.update { state ->
            state.copy(
                tracks = rows,
                unlinked = loggedIn.filter { it.trackerId !in linked },
                personalScore = tracking.personalScore(media),
            )
        }
    }

    /** Two-way sync on opening: only for entries the user keeps or watched, so browsing never writes lists. */
    private suspend fun pullTracking(media: Media) {
        if (pulled) return
        pulled = true
        val keeps = media.favorite || episodeRepository.getByMediaId(media.id).any { it.seen || it.positionMs > 0 }
        if (!keeps && tracking.rows(media.id).isEmpty()) return
        val catchUp = try {
            tracking.pull(media, linkExisting = keeps)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
        _state.update { it.copy(catchUp = catchUp) }
    }

    /** Links every logged-in tracker it can by id, then asks for the rest one search at a time. */
    fun track() {
        viewModelScope.launch {
            val media = try {
                store(null)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                return@launch
            }
            val needsSearch = mutableListOf<AnimeTrackerApi>()
            _state.value.unlinked.forEach { api ->
                when (val result = tracking.autoBind(media, api)) {
                    is MediaTrackingManager.BindResult.Bound -> Unit
                    MediaTrackingManager.BindResult.NeedsSearch -> needsSearch += api
                    is MediaTrackingManager.BindResult.Failed ->
                        _bindFailures.tryEmit(
                            api.name to (result.error.message ?: result.error::class.simpleName.orEmpty()),
                        )
                }
            }
            pendingSearch = needsSearch.drop(1)
            _state.update { it.copy(searchFor = needsSearch.firstOrNull()) }
        }
    }

    /** "Add tracking" (or picking another entry) on one tracker: binds it by id when it can, else opens its search. */
    fun trackWith(trackerId: Long) {
        val api = tracking.api(trackerId) ?: return
        viewModelScope.launch {
            val media = try {
                store(null)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                return@launch
            }
            val linked = _state.value.tracks.any { it.track.trackerId == trackerId }
            val result = if (linked) MediaTrackingManager.BindResult.NeedsSearch else tracking.autoBind(media, api)
            when (result) {
                is MediaTrackingManager.BindResult.Bound -> Unit
                MediaTrackingManager.BindResult.NeedsSearch -> _state.update { it.copy(searchFor = api) }
                is MediaTrackingManager.BindResult.Failed ->
                    _bindFailures.tryEmit(
                        api.name to (result.error.message ?: result.error::class.simpleName.orEmpty()),
                    )
            }
        }
    }

    suspend fun searchTracker(query: String): List<AnimeSearchResult> {
        val api = _state.value.searchFor ?: return emptyList()
        return tracking.search(api, query)
    }

    fun pickSearchResult(result: AnimeSearchResult) {
        val api = _state.value.searchFor ?: return
        nextSearch()
        viewModelScope.launch {
            val media = _state.value.media ?: return@launch
            val bound = tracking.bind(media, api, result)
            if (bound is MediaTrackingManager.BindResult.Failed) {
                _bindFailures.tryEmit(api.name to (bound.error.message ?: bound.error::class.simpleName.orEmpty()))
            }
        }
    }

    fun nextSearch() {
        _state.update { it.copy(searchFor = pendingSearch.firstOrNull()) }
        pendingSearch = pendingSearch.drop(1)
    }

    /** The trackers to ask about before the first play, or empty. */
    suspend fun firstPlayPrompt(): List<AnimeTrackerApi> {
        val media = store(null)
        return tracking.firstPlayPrompt(media)
    }

    fun answerPrompt(track: Boolean) {
        val media = _state.value.media ?: return
        tracking.markPrompted(media.id)
        if (track) track()
    }

    fun setTrackStatus(row: TrackRow, status: AnimeStatus) {
        tracking.launch {
            edit(row.track.mediaId, row.track.trackerId) {
                TrackingRules.withStatus(it, status, System.currentTimeMillis())
            }
        }
    }

    fun setTrackProgress(row: TrackRow, episode: Int) {
        tracking.launch {
            edit(row.track.mediaId, row.track.trackerId) {
                TrackingRules.withProgress(it, episode, System.currentTimeMillis())
            }
        }
    }

    fun setPersonalScore(score: Int?) {
        val media = _state.value.media ?: return
        _state.update { it.copy(personalScore = score) }
        tracking.launch { setScore(media, score) }
    }

    fun retryTrack(row: TrackRow) = tracking.launch { retry(row.track.mediaId, row.track.trackerId) }

    fun removeTrack(row: TrackRow, alsoRemote: Boolean) {
        val media = _state.value.media ?: return
        tracking.launch { unbind(media, row.track.trackerId, alsoRemote) }
    }

    fun answerCatchUp(apply: Boolean) {
        val catchUp = _state.value.catchUp ?: return
        _state.update { it.copy(catchUp = null) }
        if (apply) tracking.launch { applyCatchUp(catchUp) } else tracking.declineCatchUp(catchUp)
    }

    fun actOnNotice(notice: TrackingNotice) = tracking.launch { act(notice) }

    fun dismissNotice(notice: TrackingNotice) = tracking.dismiss(notice)

    /** Loads the categories for the sheet. */
    fun loadCategories() {
        viewModelScope.launch {
            val media = _state.value.media ?: return@launch
            val all = categoryRepository.getAll()
            val own = categoryRepository.getByMediaIds(listOf(media.id))[media.id].orEmpty().map { it.id }
            _state.update { it.copy(categories = all, categoryIds = own) }
        }
    }

    /** The entry as the shared categories sheet expects it. */
    fun categoryEntry(): MediaLibraryEntry? {
        val media = _state.value.media ?: return null
        return MediaLibraryEntry(
            media = media,
            total = 0,
            seen = 0,
            newEpisodes = 0,
            lastWatched = 0,
            resume = null,
            started = false,
            categoryIds = _state.value.categoryIds,
        )
    }

    fun setCategories(checked: Set<Long>, unchecked: Set<Long>) {
        val media = _state.value.media ?: return
        viewModelScope.launch {
            MediaCategoryEditor(categoryRepository).apply(listOf(media.id), checked, unchecked)
            loadCategories()
        }
    }

    fun addCategory(name: String) {
        viewModelScope.launch {
            MediaCategoryEditor(categoryRepository).create(name)
            loadCategories()
        }
    }

    fun shareUrl(): String {
        if (isStremio) return StremioLibrary.webUrl(url, _state.value.detail?.raw)
        server?.webUrl(url)?.let { return it }
        val base = _state.value.baseUrl?.trimEnd('/')
        return if (url.startsWith("http") || base == null) url else "$base/${url.trimStart('/')}"
    }
}
