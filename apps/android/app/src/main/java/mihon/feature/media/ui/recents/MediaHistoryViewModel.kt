package mihon.feature.media.ui.recents

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.datetime.TimeZone
import kotlinx.datetime.toLocalDateTime
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.library.MediaLibraryGrouping
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import kotlin.time.Instant

/** One watched episode in Recents. [next] is what Play continues with for this title. */
data class MediaHistoryItem(
    val media: Media,
    val episode: MediaEpisode,
    val lastSeen: Long,
    val next: MediaEpisode?,
)

object MediaHistoryGrouping {

    /** Every history row of [media], newest first. */
    fun items(
        media: List<Media>,
        episodes: Map<Long, List<MediaEpisode>>,
        history: Map<Long, List<MediaHistory>>,
    ): List<MediaHistoryItem> = media.flatMap { entry ->
        val list = MediaLibraryGrouping.ordered(episodes[entry.id].orEmpty())
        val byId = list.associateBy { it.id }
        val seenAt = history[entry.id].orEmpty().associate { it.episodeId to it.lastSeen }
        val next = MediaLibraryGrouping.resumeEpisode(list, seenAt)
        history[entry.id].orEmpty().mapNotNull { row ->
            byId[row.episodeId]?.let { MediaHistoryItem(entry, it, row.lastSeen, next) }
        }
    }.sortedByDescending { it.lastSeen }

    /** The hero: the newest title that still has something to continue. */
    fun hero(items: List<MediaHistoryItem>): MediaHistoryItem? = items.firstOrNull { it.next != null }

    fun byDay(items: List<MediaHistoryItem>, zone: TimeZone = TimeZone.currentSystemDefault()) =
        items.groupBy { Instant.fromEpochMilliseconds(it.lastSeen).toLocalDateTime(zone).date }
            .toList()
}

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class MediaHistoryViewModel(
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
) : ViewModel() {

    data class State(val loading: Boolean = true, val items: List<MediaHistoryItem> = emptyList())

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    fun refresh() {
        viewModelScope.launch {
            val media = (mediaRepository.getFavorites() + mediaRepository.getWatchedNotInLibrary()).distinctBy { it.id }
            val ids = media.map { it.id }
            val items = MediaHistoryGrouping.items(
                media = media,
                episodes = episodeRepository.getByMediaIds(ids),
                history = episodeRepository.getHistoryByMediaIds(ids),
            )
            _state.value = State(loading = false, items = items)
        }
    }

    fun forMode(mode: MediaMode, items: List<MediaHistoryItem>) = items.filter { it.media.kind in mode.kinds }
}
