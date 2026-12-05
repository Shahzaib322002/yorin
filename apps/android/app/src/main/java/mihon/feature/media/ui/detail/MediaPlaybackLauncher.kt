package mihon.feature.media.ui.detail

import android.content.Context
import android.content.Intent
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.domain.base.BasePreferences
import eu.kanade.tachiyomi.ui.main.MainActivity
import eu.kanade.tachiyomi.ui.player.LiveSources
import eu.kanade.tachiyomi.ui.player.PlaybackEvent
import eu.kanade.tachiyomi.ui.player.PlaybackSession
import eu.kanade.tachiyomi.ui.player.PlayerActivity
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import eu.kanade.tachiyomi.ui.player.SourceChoice
import eu.kanade.tachiyomi.ui.player.SourceSwitch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.transformWhile
import mihon.domain.source.health.SourceOperation
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.core.CinemetaClient
import mihon.feature.media.core.LaneState
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SharedStep
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamLookup
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.SubDubChoice
import mihon.feature.media.core.isOffer
import mihon.feature.media.core.map
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.AnimeLookup
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.download.MediaDownloads
import mihon.feature.media.jellyfin.JellyfinPlayerHooks
import mihon.feature.media.nuvio.NuvioMediaType
import mihon.feature.media.nuvio.NuvioPlugins
import mihon.feature.media.nuvio.NuvioRequest
import mihon.feature.media.nuvio.NuvioTitleHint
import mihon.feature.media.nuvio.NuvioTitles
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.stremio.AnimeStremio
import mihon.feature.media.stremio.AnimeStremioBridge
import mihon.feature.media.stremio.KitsuMappingClient
import mihon.feature.media.stremio.StremioRef
import mihon.feature.media.switcher.MediaSourceSwitcher
import mihon.feature.media.torbox.TorBox
import mihon.feature.media.torrent.TorrentStreaming
import mihon.feature.media.tracking.MediaTrackingManager
import mihon.feature.media.tracking.TrackingPlayerHooks
import mihon.feature.media.tracking.TrackingTexts
import mihon.feature.media.tracking.tv.TvTrackers
import mihon.feature.media.ui.MediaPreferences
import mihon.feature.sourcehealth.SourceHealthMonitor
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import java.io.IOException

/** The source this entry came from is not installed (any more). */
class MediaSourceMissingException(val sourceId: Long) : Exception("Media source $sourceId is not installed")

/** Starts the player for a stored entry: from the library, Recents or the detail page. */
@Inject
@SingleIn(AppScope::class)
class MediaPlaybackLauncher(
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val providers: MediaProviders,
    private val showInfo: MediaShowInfo,
    private val preferences: MediaPreferences,
    private val basePreferences: BasePreferences,
    private val tracking: MediaTrackingManager,
    private val appContext: Context,
    private val downloads: MediaDownloads,
    private val health: SourceHealthMonitor,
    private val kitsu: KitsuMappingClient,
    private val switcher: MediaSourceSwitcher,
    private val torrents: TorrentStreaming,
    private val plugins: NuvioPlugins,
    private val tvTrackers: TvTrackers,
    private val torBox: TorBox,
    private val catalog: AniListCatalogClient,
    private val playerPreferences: PlayerPreferences,
) {

    /** Where to watch the title page opens by itself, for [episodeId] (null: where the user left off). */
    data class PickerRequest(
        val mediaId: Long,
        val episodeId: Long?,
        val note: PlayPress.Note?,
        val atMs: Long = System.currentTimeMillis(),
    ) {
        /** A request the page never took (the user went elsewhere) must not pop up when the title opens later. */
        val stale: Boolean get() = System.currentTimeMillis() - atMs > STALE_MS

        private companion object {
            const val STALE_MS = 60_000L
        }
    }

    private val _pickerRequests = MutableStateFlow<PickerRequest?>(null)
    val pickerRequests: StateFlow<PickerRequest?> = _pickerRequests.asStateFlow()

    fun consumePickerRequest(request: PickerRequest) {
        _pickerRequests.compareAndSet(request, null)
    }

    /**
     * Play on a Continue watching card or a Recents row: the same rule as Play on the title page ([PlayPress]).
     * Where to watch lives on the title page, so asking opens it there.
     */
    suspend fun pressPlay(context: Context, media: Media, episodeId: Long?) {
        val remembered = preferences.playSource(mediaKey(media)).get()
        when (val action = PlayPress.decide(playerPreferences.playButton.get(), remembered)) {
            PlayPress.Action.PlayBest -> play(context, media, episodeId)
            is PlayPress.Action.PlayFrom -> play(context, media, episodeId, onlySource = action.source)
            is PlayPress.Action.Ask -> {
                _pickerRequests.value = PickerRequest(media.id, episodeId, action.note)
                context.startActivity(
                    Intent(context, MainActivity::class.java)
                        .setAction(MainActivity.INTENT_OPEN_MEDIA)
                        .putExtra(MainActivity.INTENT_MEDIA_SOURCE, media.sourceId)
                        .putExtra(MainActivity.INTENT_MEDIA_URL, media.url)
                        .putExtra(MainActivity.INTENT_MEDIA_TITLE, media.title)
                        .putExtra(MainActivity.INTENT_MEDIA_COVER, media.thumbnailUrl)
                        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                )
            }
        }
    }

    /**
     * What the page knows about the anime season it shows: the season row's AniList entry and the episode's number
     * within that season (when the source counts on from the previous season).
     */
    data class AnimeSeasonHint(val anilistId: Long?, val seasonEpisode: Int?)

    fun mediaKey(media: Media) = "${media.sourceId}|${media.url}"

    /**
     * A stream picked for a download, ready to save: a TorBox stream gets its link now, a source's pending stream is
     * resolved (a P2P torrent never starts).
     */
    suspend fun startForDownload(media: Media, episode: MediaEpisode, stream: MediaStream): MediaStream {
        stream.pending?.takeIf { stream.isOffer }?.let { pending ->
            val resolved = providers.require(pending.sourceId).resolvePending(stream)
            return if (resolved.debrid != null) startForDownload(media, episode, resolved) else resolved
        }
        if (stream.debrid == null || stream.url.startsWith("http")) return stream
        val seasonEpisode = episode.takeIf { media.kind == MediaKind.TV && it.seasonNumber > 0 }
            ?.let { it.seasonNumber.toInt() to it.episodeNumber.toInt() }
        return torBox.start(stream, seasonEpisode)
    }

    /**
     * Everyone asked for one episode's streams, as lanes the source picker and Play share (each answers on its own):
     * the title's source (each add-on for a Stremio title, each anime source for an AniList one); for anime every
     * Stremio add-on that takes anime ids, asked by the Kitsu or IMDb id it takes (`docs/stremio-anime.md`); and every
     * plugin (`docs/NUVIO_PLUGINS.md`): movies and shows by their TMDB id, anime by ani.zip's. Torrents TorBox has
     * cached are TorBox streams (docs/TORBOX.md).
     */
    suspend fun lanes(
        media: Media,
        episode: MediaEpisode,
        season: AnimeSeasonHint? = null,
        category: String? = preferences.preferredCategory(mediaKey(media)).get().ifBlank { null },
        url: String = episode.url,
    ): List<StreamLane> {
        val options = MediaOptions(category = category)
        val own = when (media.sourceId) {
            MediaSources.STREMIO_ID -> providers.stremio.lanes(url)
            MediaSources.ANILIST_ID -> providers.anilist.lanes(url, options)
            else -> {
                val host = providers.require(media.sourceId)
                listOf(
                    StreamLane("$OWN_SOURCE_KEY${media.sourceId}|$url|$category", host.name, OWN_SOURCE_TIMEOUT_MS) {
                        var offer = StreamOffer.EMPTY
                        streamsWithHealth(media.sourceId) { host.offer(url, options).also { offer = it }.streams }
                        offer
                    },
                )
            }
        }
        val asked = when (category) {
            "sub" -> StreamKind.SUB
            "dub" -> StreamKind.DUB
            else -> null
        }
        val extra = if (media.kind == MediaKind.ANIME && media.sourceId == MediaSources.STREMIO_ID) {
            // A Stremio title that is anime (docs/stremio-anime-detect.md): its add-ons and plugins as a Stremio
            // title, plus the anime sources matched through AniList.
            val movie = StremioRef.parse(media.url)?.type == "movie"
            stremioAnimeLanes(media, episode, movie, options) +
                pluginLanes(media, episode, if (movie) MediaKind.MOVIE else MediaKind.TV)
        } else if (media.kind == MediaKind.ANIME) {
            val ids = SharedStep { animeIds(media, episode, season) }
            // A Stremio title's add-ons are already its source.
            val addons = if (media.sourceId == MediaSources.STREMIO_ID) {
                emptyList()
            } else {
                providers.stremio.lanes(
                    SharedStep { ids.get()?.refs.orEmpty() },
                    "anime:${media.id}:${episode.id}:${season?.anilistId}",
                    could = { AnimeStremio.useForAnime(it.manifest) },
                )
            }
            (addons + animePluginLanes(media, episode, ids)).map { lane ->
                lane.map { AnimeStremio.classified(it, media.title, asked) }
            }
        } else {
            pluginLanes(media, episode)
        }
        return (own + extra).map { lane -> lane.map { torBox.withCached(it) } }
    }

    /** The streams the player lists: TorBox and web ones, then torrents when torrent streaming lists them. */
    private fun playable(offer: StreamOffer): List<MediaStream> =
        offer.streams + offer.torrents.takeIf { torrents.offersTorrents() }.orEmpty()

    /** Waits for every lane: for a caller that needs the whole list. */
    suspend fun offer(media: Media, episode: MediaEpisode, season: AnimeSeasonHint? = null): StreamOffer =
        StreamLookup.run(lanes(media, episode, season)) { it.all() }

    /** What anime add-ons and plugins are asked by: the Stremio ids, ani.zip's TMDB id and TVDB numbering. */
    private class AnimeIds(
        val refs: List<StremioRef>,
        val movie: Boolean,
        val tmdb: String?,
        val imdb: String?,
        val tvdbSeason: Int?,
        val tvdbEpisode: Int?,
        val entryEpisode: Int,
    )

    private suspend fun animeIds(media: Media, episode: MediaEpisode, season: AnimeSeasonHint?): AnimeIds? {
        val number = episode.episodeNumber.takeIf { it >= 1 && it == Math.floor(it) }?.toInt() ?: return null
        val ids = externalIds(media)
        // The season the page is on wins over the stored id: Kitsu ids are per season. An AniList title's url holds
        // its id, also before the title is stored with its external ids.
        var anilist = season?.anilistId ?: ids["anilist"]?.toLongOrNull()
            ?: AniListAnimeProvider.idOf(media.url)?.toLong()?.takeIf { media.sourceId == MediaSources.ANILIST_ID }
        var mal = ids["mal"]?.toLongOrNull()
        // A title opened from a source's search has no anime id: AniList identifies it by its title (kept on the
        // title for the next episodes). AniList unavailable or unsure: nothing is asked, as before.
        val identified = if (anilist == null && mal == null && ids["kitsu"] == null && ids["imdb"] == null) {
            identify(media)
        } else {
            null
        }
        if (identified != null) {
            anilist = identified.id.toLong()
            mal = identified.idMal
        }
        val kitsuEntry = kitsu.entry(anilist, mal)
        val aniZip = showInfo.aniZipJson(anilist, mal)?.let(AnimeStremioBridge::parse)
        // Last resort when AniList knows it but neither Kitsu nor ani.zip map it: Cinemeta's search, accepted only on
        // the exact title and year.
        val cinemetaImdb = identified?.takeIf { kitsuEntry == null && aniZip?.kitsu == null && aniZip?.imdb == null }
            ?.let { found ->
                showInfo.cinemetaImdb(
                    listOfNotNull(found.english, found.romaji),
                    found.seasonYear ?: found.year,
                    media.kind == MediaKind.MOVIE,
                )
            }
            ?.also { mediaRepository.upsertExternalId(MediaExternalId(media.id, "imdb", it)) }
        val (bridge, movie) = AnimeStremio.ids(
            known = AnimeStremioBridge.Ids(
                kitsu = ids["kitsu"]?.toLongOrNull(),
                mal = mal,
                imdb = cinemetaImdb,
                tmdb = ids["tmdb"],
            ),
            kitsu = kitsuEntry,
            aniZip = aniZip,
            movie = media.kind == MediaKind.MOVIE,
        )
        // Sources that number episodes on from the previous season: the season row's number, else ani.zip's.
        val entryEpisode = season?.seasonEpisode ?: bridge.mapper?.resolveSourceNumber(number) ?: number
        val tvdb = bridge.mapper?.forEntry(entryEpisode)
        return AnimeIds(
            refs = if (bridge.isEmpty) emptyList() else AnimeStremioBridge.videoRefs(bridge, entryEpisode, movie),
            movie = movie,
            tmdb = bridge.tmdb,
            imdb = bridge.imdb,
            tvdbSeason = tvdb?.tvdbSeason,
            tvdbEpisode = tvdb?.tvdbEpisode,
            entryEpisode = entryEpisode,
        )
    }

    /**
     * The anime sources for a Stremio title that is anime, by its AniList id. The IMDb id maps to the franchise's first
     * entry, so only season 1 (and season-less) episodes are asked.
     */
    private suspend fun stremioAnimeLanes(
        media: Media,
        episode: MediaEpisode,
        movie: Boolean,
        options: MediaOptions,
    ): List<StreamLane> {
        val anilist = externalIds(media)["anilist"]?.toIntOrNull() ?: return emptyList()
        if (episode.seasonNumber > 1) return emptyList()
        val number = if (movie) 1 else episode.episodeNumber.takeIf { it >= 1 && it == Math.floor(it) }?.toInt()
        return number?.let { providers.anilist.lanes(AniListAnimeProvider.episodeUrl(anilist, it), options) }.orEmpty()
    }

    /** AniList's confident match for the title by its name, saved on it; null when AniList can't say. */
    private suspend fun identify(media: Media): CatalogMedia? {
        val lookup = AnimeLookup.resolve(
            anilistId = null,
            titles = listOf(media.title),
            byId = catalog::media,
            search = { catalog.search(it, adult = false) },
        )
        val found = (lookup as? AnimeLookup.Found)?.media ?: return null
        mediaRepository.upsertExternalId(MediaExternalId(media.id, "anilist", found.id.toString()))
        found.idMal?.let { mediaRepository.upsertExternalId(MediaExternalId(media.id, "mal", it.toString())) }
        return found
    }

    private suspend fun externalIds(media: Media): Map<String, String> =
        mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
            .associate { it.provider to it.externalId }

    /**
     * The plugins' lanes for a movie or an episode, asked by the title's TMDB id (looked up once from IMDb).
     * SkyStream plugins also get the title's name, year and ids to search for.
     */
    private suspend fun pluginLanes(
        media: Media,
        episode: MediaEpisode,
        kind: MediaKind = media.kind,
    ): List<StreamLane> {
        val type = NuvioTitles.type(kind) ?: return emptyList()
        val request = SharedStep<Pair<NuvioRequest, NuvioTitleHint?>?> {
            val ids = externalIds(media)
            val asked = NuvioTitles.request(type, ids, episode.url, episode.seasonNumber, episode.episodeNumber) {
                lookupTmdb(media, it, type)
            } ?: return@SharedStep null
            val imdb = (ids["imdb"] ?: StremioRef.parse(episode.url)?.id?.substringBefore(':'))
                ?.takeIf { it.startsWith("tt") }
            asked to NuvioTitleHint(media.title, year = media.year, tmdbId = asked.tmdbId, imdbId = imdb)
        }
        return plugins.lanes(setOf(type), "plugins:${media.id}:${episode.url}", request)
    }

    /**
     * The plugins' lanes for an anime episode: ani.zip's TMDB id (else its IMDb id looked up), with its TVDB season
     * and episode (else season 1 and the entry's episode). Whether it is a film is known only once ani.zip answered,
     * so both kinds of provider are listed and those that don't fit answer nothing.
     */
    private suspend fun animePluginLanes(
        media: Media,
        episode: MediaEpisode,
        anime: SharedStep<AnimeIds?>,
    ): List<StreamLane> {
        val request = SharedStep<Pair<NuvioRequest, NuvioTitleHint?>?> {
            val ids = anime.get() ?: return@SharedStep null
            val type = if (ids.movie) NuvioMediaType.MOVIE else NuvioMediaType.TV
            val tmdb = ids.tmdb ?: ids.imdb?.let { lookupTmdb(media, it, type) }
            val asked = NuvioTitles.animeRequest(tmdb, ids.movie, ids.tvdbSeason, ids.tvdbEpisode, ids.entryEpisode)
                ?: return@SharedStep null
            asked to NuvioTitleHint(media.title, year = media.year, tmdbId = asked.tmdbId, imdbId = ids.imdb)
        }
        return plugins.lanes(
            setOf(NuvioMediaType.TV, NuvioMediaType.MOVIE),
            "plugins:${media.id}:${episode.url}",
            request,
        )
    }

    private suspend fun lookupTmdb(media: Media, imdb: String, type: NuvioMediaType): String? {
        val kind = if (type == NuvioMediaType.MOVIE) MediaKind.MOVIE else MediaKind.TV
        val found = plugins.tmdbFromImdb(imdb, type)
            ?: tvTrackers.tmdb.takeIf { it.enabled }?.findByImdb(kind, imdb)?.toString()
        return found?.also { mediaRepository.upsertExternalId(MediaExternalId(media.id, "tmdb", it)) }
    }

    /** A JS source's stream lookups feed its source health; Stremio add-ons and AniList titles don't. */
    private suspend fun streamsWithHealth(sourceId: Long, block: suspend () -> List<MediaStream>): List<MediaStream> {
        if (sourceId == MediaSources.STREMIO_ID || sourceId == MediaSources.ANILIST_ID) return block()
        if (providers.servers.isServer(sourceId)) return block()
        return try {
            block().also {
                health.record(sourceId, SourceOperation.Pages, if (it.isEmpty()) NoStreamsException() else null)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            health.record(sourceId, SourceOperation.Pages, e)
            throw e
        }
    }

    private class NoStreamsException : Exception("No streams")

    suspend fun play(
        context: Context,
        media: Media,
        episodeId: Long? = null,
        chosen: MediaStream? = null,
        offersSubAndDub: Boolean = false,
        onlySource: String? = null,
    ) {
        context.startActivity(
            PlayerActivity.newIntent(context, session(media, episodeId, chosen, offersSubAndDub, onlySource)),
        )
    }

    /** "Switch source for this show": the choices, and the switch that restarts on the moved entry. */
    private suspend fun sourceSwitch(media: Media, offersSubAndDub: Boolean): SourceSwitch? {
        if (!switcher.supports(media)) return null
        val choices = runCatching { switcher.choices(appContext.stringResource(MR.strings.media_watch_addons)) }
            .getOrNull().orEmpty()
        if (choices.isEmpty()) return null
        val current = switcher.current(media)
        return SourceSwitch(
            choices = choices.map { SourceChoice(it.key, it.name) },
            current = current,
            currentName = choices.firstOrNull { it.key == current }?.name
                ?: appContext.stringResource(MR.strings.media_watch_all_sources),
            switch = { key, episode ->
                val name = choices.first { it.key == key }.name
                val moved = switcher.switch(media, key, name).media
                // The rows survive the move: the same episode number goes on.
                val start = episodeRepository.getByMediaId(moved.id)
                    .firstOrNull { it.episodeNumber == episode.number }?.id
                session(moved, start, null, offersSubAndDub)
            },
        )
    }

    private suspend fun session(
        media: Media,
        episodeId: Long?,
        chosen: MediaStream?,
        offersSubAndDub: Boolean,
        onlySource: String? = null,
    ): PlaybackSession {
        val host = providers.require(media.sourceId)
        val key = mediaKey(media)
        val playSource = preferences.playSource(key)
        // The first lookup (the start episode) waits for the last source's answer instead of the quickest ones.
        var waitForSource = onlySource
        val category = preferences.preferredCategory(key)
        // A sub or dub server picked in the source sheet becomes the title's choice.
        chosen?.takeIf { media.kind == MediaKind.ANIME && !SubDubChoice.isMultiAudio(it) }
            ?.let { SubDubChoice.category(SubDubChoice.effectiveKind(it)) }
            ?.let(category::set)
        val episodes = episodeRepository.getByMediaId(media.id)
        if (episodes.isEmpty()) throw IllegalStateException("No episodes")
        // A listed torrent starts when it plays: P2P through the gate (it throws when that blocks), TorBox by fetching
        // its link. The season and episode pick a season pack's file. A source's pending stream is resolved first and
        // may turn out to be a torrent.
        suspend fun startOffer(stream: MediaStream, episode: MediaEpisode?): MediaStream {
            stream.pending?.let { pending ->
                val resolved = providers.require(pending.sourceId).resolvePending(stream).copy(pending = null)
                return if (resolved.isOffer) startOffer(resolved, episode) else resolved
            }
            val seasonEpisode = episode?.takeIf { media.kind == MediaKind.TV && it.seasonNumber > 0 }
                ?.let { it.seasonNumber.toInt() to it.episodeNumber.toInt() }
            return if (stream.debrid != null) {
                torBox.start(stream, seasonEpisode)
            } else {
                torrents.start(stream, seasonEpisode, media.title)
            }
        }

        // A torrent picked in the source picker starts now; nothing else starts one.
        val picked = chosen?.takeIf { it.isOffer }?.let { stream ->
            startOffer(stream, episodes.firstOrNull { it.id == episodeId })
        }
        // Until the player owns the started torrent, a failure or cancel must not leak it.
        try {
            val externalIds = mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
            val malId = externalIds.firstOrNull { it.provider == "mal" }?.externalId?.toIntOrNull()
            val imdbId = externalIds.firstOrNull { it.provider == "imdb" }?.externalId?.takeIf { it.startsWith("tt") }
            val label = preferences.rememberedLabel(key)
            val hooks = TrackingPlayerHooks(tracking, media)
            val server = providers.servers.provider(media.sourceId)?.let { JellyfinPlayerHooks(providers.servers, it) }
            val subtitleLanguage = preferences.subtitleLanguage(key)
            val audioLanguage = preferences.audioLanguage(key)
            return MediaPlayback.session(
                media = media,
                episodes = episodes,
                startEpisodeId = episodeId,
                repository = episodeRepository,
                // The add-ons' torrents follow the web streams (the player plays them last, as on desktop) and start only
                // when one plays: Play works with torrent-only add-ons, and Sources lists them.
                // Play starts with the best streams so far; the providers still being asked join the list (live).
                resolve = { url, category ->
                    val episode = episodes.firstOrNull { SubDubChoice.sameEpisode(it.url, url) } ?: error("No episode")
                    val source = waitForSource.also { waitForSource = null }
                    val offer = StreamLookup.run(lanes(media, episode, category = category, url = url)) { lookup ->
                        if (source != null) return@run lookup.answeredWith { StreamGroups.provider(it) == source }
                        val best = lookup.best(preferred = { it.key.startsWith(OWN_SOURCE_KEY) })
                        // Nothing anywhere: the title's own source's error is the dead end's.
                        val failed = lookup.state.value.lanes.firstNotNullOfOrNull { (lane, state) ->
                            (state as? LaneState.Failed)?.takeIf { lane.key.startsWith(OWN_SOURCE_KEY) }
                        }
                        if (failed != null && best.streams.isEmpty() && best.torrents.isEmpty()) {
                            throw IOException(failed.message)
                        }
                        best
                    }
                    playable(offer)
                },
                live = { url, category ->
                    val episode = episodes.firstOrNull { SubDubChoice.sameEpisode(it.url, url) }
                    if (episode == null) {
                        emptyFlow()
                    } else {
                        channelFlow {
                            StreamLookup(lanes(media, episode, category = category, url = url), this).state
                                .transformWhile { live ->
                                    emit(live)
                                    !live.complete
                                }
                                .collect { send(LiveSources(playable(it.offer), it.pending)) }
                        }
                    }
                },
                downloaded = { downloads.downloadedStream(it) },
                fallback = { url, category ->
                    val episode = episodes.firstOrNull { SubDubChoice.sameEpisode(it.url, url) }
                    if (episode == null) {
                        emptyList()
                    } else {
                        playable(StreamLookup.run(lanes(media, episode, category = category, url = url)) { it.all() })
                    }
                },
                category = category.get().ifBlank { null },
                offersSubAndDub = offersSubAndDub && media.kind == MediaKind.ANIME,
                onKindChosen = { kind -> SubDubChoice.category(kind)?.let(category::set) },
                rememberedLabel = chosen?.takeIf { it.torrent == null }?.label ?: label.get(),
                malId = malId,
                incognito = basePreferences.incognitoMode.get(),
                chosen = picked ?: chosen,
                // Called once a stream plays (any start: Play, Where to watch, autoplay, Sources): the title's last
                // source for Play and Continue with, P2P too (Continue with Seeder then finds its torrents).
                onStreamChosen = { stream ->
                    if (stream.downloadId == null) {
                        if (stream.torrent == null) stream.label?.let(label::set)
                        StreamGroups.provider(stream)?.let(playSource::set)
                    }
                },
                imdbId = imdbId,
                // Stremio titles carry their IMDb id in the address rather than as an external id.
                logoUrl = (imdbId ?: IMDB_ID.find(media.url)?.value)?.let(CinemetaClient::logoUrl),
                memory = TrackMemory(
                    subtitle = subtitleLanguage.get(),
                    audio = audioLanguage.get(),
                    onSubtitle = subtitleLanguage::set,
                    onAudio = audioLanguage::set,
                ),
                onEpisodeWatched = {
                    downloads.onWatched(it.id)
                    hooks.onWatched(it.id.toString(), it.episodeNumber, it.seasonNumber)
                    server?.onWatched(it.url)
                },
                onPlayback = { episode, event, position, duration ->
                    when (event) {
                        PlaybackEvent.PLAY -> downloads.flushWatched(playing = episode.id)
                        PlaybackEvent.CLOSE -> downloads.flushWatched()
                        PlaybackEvent.PAUSE -> Unit
                    }
                    hooks.onPlayback(
                        episode.id.toString(),
                        episode.episodeNumber,
                        episode.seasonNumber,
                        event,
                        position,
                        duration,
                    )
                    server?.onPlayback(episode.url, event, position)
                },
                onProgressWritten = { episode, position -> server?.onProgress(episode.url, position) },
                notices = tracking.notice.map { notice ->
                    notice?.takeIf { it.mediaId == media.id }?.let { TrackingTexts.playerNotice(appContext, it) }
                },
                onNoticeAction = { shown ->
                    tracking.notice.value?.takeIf { it.id == shown.id }?.let { tracking.launch { act(it) } }
                },
                onNoticeDismiss = { shown ->
                    tracking.notice.value?.takeIf { it.id == shown.id }?.let(tracking::dismiss)
                },
                sourceSwitch = sourceSwitch(media, offersSubAndDub),
                onStreamClosed = torrents::close,
                torrentStatus = torrents::status,
                torrentFreeSpace = torrents::freeSpace,
                // The picked torrent, also when the player closed before it played (closing twice is a no-op).
                onClose = { picked?.takeIf { it.torrent != null }?.let(torrents::close) },
                startOffer = { episode, stream ->
                    startOffer(stream, episodes.firstOrNull { it.id.toString() == episode.id })
                },
                torrentWarningSeen = { torrents.warningSeen },
                acceptTorrentWarning = torrents::acceptWarning,
                onlySource = onlySource,
                onSourceUnavailable = { episodeId, source, missing ->
                    val note = if (missing) PlayPress.Note.Missing(source) else PlayPress.Note.Failed(source)
                    _pickerRequests.value = PickerRequest(media.id, episodeId, note)
                },
            )
        } catch (e: Throwable) {
            picked?.let(torrents::close)
            throw e
        }
    }

    private companion object {
        /** The title's own source answers slower than add-ons (it may search first). */
        const val OWN_SOURCE_TIMEOUT_MS = 20_000L
        const val OWN_SOURCE_KEY = "source:"
        val IMDB_ID = Regex("tt\\d{5,}")
    }
}
