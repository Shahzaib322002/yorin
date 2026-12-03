package mihon.feature.media.ui.recents

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.core.AniListAiring
import mihon.feature.media.core.NextAiring
import mihon.feature.media.tracking.TvEpisodeCode
import mihon.feature.media.tracking.tv.TvTrackers
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.update.MediaUpdateJob
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository

/** Recents › Updates in a media mode: new episodes by day, then AniList's upcoming ones. */
@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class MediaUpdatesViewModel(
    private val context: Context,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val trackRepository: MediaTrackRepository,
    private val tvTrackers: TvTrackers,
    network: NetworkHelper,
) : ViewModel() {

    data class State(
        val loading: Boolean = true,
        val groups: List<Pair<UpdateBucket, List<MediaUpdateItem>>> = emptyList(),
        val upcoming: List<UpcomingItem> = emptyList(),
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    val refreshing: StateFlow<Boolean> = MediaUpdateJob.isRunning(context)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)

    private val airing = AniListAiring(OkHttpMediaHttp(network.client))

    init {
        viewModelScope.launch {
            // Reload when a run finishes.
            refreshing.collect { running -> if (!running) refresh() }
        }
    }

    fun refresh() {
        viewModelScope.launch {
            val media = mediaRepository.getFavorites()
            val ids = media.map { it.id }
            val groups = MediaUpdates.grouped(media, episodeRepository.getByMediaIds(ids), System.currentTimeMillis())
            _state.update { it.copy(loading = false, groups = groups) }
            val anilist = mediaRepository.getExternalIdsByMediaIds(ids)
                .mapNotNull { (mediaId, list) ->
                    list.firstOrNull { it.provider == "anilist" }?.externalId?.toIntOrNull()
                        ?.let { id -> media.firstOrNull { it.id == mediaId }?.let { id to it } }
                }
                .toMap()
            val next = cachedAiring(anilist.keys.toList())
            val fromAniList = MediaUpdates.upcoming(anilist, next, System.currentTimeMillis())
            _state.update { it.copy(upcoming = fromAniList) }
            val fromTrakt = traktUpcoming(media.filter { it.kind == MediaKind.TV })
            if (fromTrakt.isNotEmpty()) {
                _state.update { it.copy(upcoming = (fromAniList + fromTrakt).sortedBy { item -> item.airingAtMs }) }
            }
        }
    }

    fun startUpdate() = MediaUpdateJob.startNow(context)

    fun forMode(mode: MediaMode, groups: List<Pair<UpdateBucket, List<MediaUpdateItem>>>) =
        groups.mapNotNull { (bucket, items) ->
            items.filter { it.media.kind in mode.kinds }.takeIf { it.isNotEmpty() }?.let { bucket to it }
        }

    /** TV shows tracked on Trakt: the next episode from their watched progress, when it hasn't aired yet. */
    private suspend fun traktUpcoming(shows: List<Media>): List<UpcomingItem> {
        if (shows.isEmpty() || !tvTrackers.traktAccount.isLoggedIn) return emptyList()
        val now = System.currentTimeMillis()
        val tracks = trackRepository.getByMediaIds(shows.map { it.id })
        return shows.take(TRAKT_UPCOMING_MAX).mapNotNull { show ->
            val traktId = tracks[show.id]?.firstOrNull { it.trackerId == AnimeTrackers.TRAKT }?.remoteId
                ?: return@mapNotNull null
            val cached = traktCache[traktId]?.takeIf { now - it.first < AIRING_TTL_MS }
            val next = cached?.second ?: runCatching { tvTrackers.trakt.nextEpisode(traktId) }.getOrNull()
                .also { traktCache[traktId] = now to it }
            val (code, airsAt) = next ?: return@mapNotNull null
            if (airsAt <= now) return@mapNotNull null
            UpcomingItem(show, TvEpisodeCode.episode(code), airsAt, TvEpisodeCode.label(code))
        }
    }

    private suspend fun cachedAiring(ids: List<Int>): List<NextAiring> {
        val now = System.currentTimeMillis()
        val cached = airingCache
        if (cached != null && cached.first == ids.toSet() && now - cached.second < AIRING_TTL_MS) return cached.third
        return airing.nextAiring(ids).also { airingCache = Triple(ids.toSet(), now, it) }
    }

    companion object {
        private const val AIRING_TTL_MS = 30 * 60_000L

        /** AniList is rate-limited; switching tabs shouldn't ask again every time. */
        private var airingCache: Triple<Set<Int>, Long, List<NextAiring>>? = null

        private const val TRAKT_UPCOMING_MAX = 40
        private val traktCache = java.util.concurrent.ConcurrentHashMap<Long, Pair<Long, Pair<Int, Long>?>>()
    }
}
