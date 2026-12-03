package mihon.feature.media.discover.schedule

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import mihon.feature.media.discover.AiringEntry
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.CatalogLibrary
import mihon.feature.media.discover.DiscoverPreferences
import mihon.feature.media.discover.LibraryLinks
import mihon.feature.media.discover.Loadable
import java.time.LocalDate
import java.time.ZoneId

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class ScheduleViewModel(
    private val client: AniListCatalogClient,
    private val library: CatalogLibrary,
    private val preferences: DiscoverPreferences,
) : ViewModel() {

    data class State(
        val days: List<LocalDate> = ScheduleModel.week(LocalDate.now()),
        val selected: LocalDate = LocalDate.now(),
        val entries: Map<LocalDate, Loadable<List<AiringEntry>>> = emptyMap(),
        val links: LibraryLinks = LibraryLinks(),
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    init {
        viewModelScope.launch { _state.update { it.copy(links = library.links()) } }
        select(LocalDate.now())
    }

    fun select(day: LocalDate) {
        _state.update { it.copy(selected = day) }
        if (_state.value.entries[day] !is Loadable.Ready) load(day)
    }

    fun load(day: LocalDate) {
        _state.update { it.copy(entries = it.entries + (day to Loadable.Loading)) }
        viewModelScope.launch {
            val (from, to) = ScheduleModel.bounds(day, ZoneId.systemDefault())
            val adult = preferences.adult.get()
            val result = try {
                Loadable.Ready(client.schedule(from, to).filter { adult || !it.media.isAdult })
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Loadable.Failed(e)
            }
            _state.update { it.copy(entries = it.entries + (day to result)) }
        }
    }
}
