package eu.kanade.tachiyomi.ui.browse.source

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.domain.source.interactor.GetEnabledSources
import eu.kanade.domain.source.interactor.ToggleSource
import eu.kanade.domain.source.interactor.ToggleSourcePin
import eu.kanade.presentation.browse.SourceUiModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.WhileSubscribed
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import logcat.LogPriority
import mihon.feature.suwayomi.SuwayomiServers
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.source.model.Pin
import tachiyomi.domain.source.model.Source
import java.util.TreeMap
import kotlin.time.Duration.Companion.seconds

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class SourcesViewModel(
    private val getEnabledSources: GetEnabledSources,
    private val toggleSource: ToggleSource,
    private val toggleSourcePin: ToggleSourcePin,
    private val suwayomiServers: SuwayomiServers,
) : ViewModel() {

    private val _events = Channel<Event>(Int.MAX_VALUE)
    val events = _events.receiveAsFlow()

    private val dialog = MutableStateFlow<Dialog?>(null)

    private val enabledSources = getEnabledSources.subscribe()
        .catch {
            logcat(LogPriority.ERROR, it)
            _events.send(Event.FailedFetchingSources)
        }
        .map { sources -> toSourceUiModels(sources) { suwayomiServers.source(it)?.serverName } }

    val state: StateFlow<State> = combine(
        enabledSources,
        dialog,
    ) { items, dialog ->
        State(dialog = dialog, isLoading = false, items = items)
    }
        .flowOn(Dispatchers.IO)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5.seconds), State())

    fun toggleSource(source: Source) {
        toggleSource.await(source)
    }

    fun togglePin(source: Source) {
        toggleSourcePin.await(source)
    }

    fun showSourceDialog(source: Source) {
        dialog.update { Dialog(source) }
    }

    fun closeDialog() {
        dialog.update { null }
    }

    sealed interface Event {
        data object FailedFetchingSources : Event
    }

    data class Dialog(val source: Source)

    @Immutable
    data class State(
        val dialog: Dialog? = null,
        val isLoading: Boolean = true,
        val items: List<SourceUiModel> = listOf(),
    ) {
        val isEmpty = items.isEmpty()
    }

    companion object {
        const val PINNED_KEY = "pinned"
        const val LAST_USED_KEY = "last_used"

        /**
         * Last used, pinned, then each Suwayomi server's sources under the server's name ([serverName] of a source
         * id, null for any other source), then the other sources by language, those without one last.
         */
        fun toSourceUiModels(sources: List<Source>, serverName: (Long) -> String?): List<SourceUiModel> {
            fun rank(key: String) = when {
                key == LAST_USED_KEY -> 0
                key == PINNED_KEY -> 1
                key.startsWith(SERVER_PREFIX) -> 2
                key == "" -> 4
                else -> 3
            }
            val map = TreeMap<String, MutableList<Source>>(compareBy<String>(::rank).thenBy { it })
            val byKey = sources.groupByTo(map) { source ->
                when {
                    source.isUsedLast -> LAST_USED_KEY
                    Pin.Actual in source.pin -> PINNED_KEY
                    else -> serverName(source.id)?.let { SERVER_PREFIX + it } ?: source.lang
                }
            }
            return byKey.flatMap { (key, list) ->
                val header = if (key.startsWith(SERVER_PREFIX)) {
                    SourceUiModel.Header(language = key, server = key.removePrefix(SERVER_PREFIX))
                } else {
                    SourceUiModel.Header(key)
                }
                listOf(header) + list.map { SourceUiModel.Item(it) }
            }
        }

        private const val SERVER_PREFIX = "suwayomi:"
    }
}
