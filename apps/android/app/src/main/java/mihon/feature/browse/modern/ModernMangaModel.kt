package mihon.feature.browse.modern

import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.paging.PagingSource
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoMap
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import dev.zacsweers.metro.binding
import dev.zacsweers.metrox.viewmodel.ViewModelKey
import eu.kanade.domain.manga.interactor.UpdateManga
import eu.kanade.domain.source.interactor.GetEnabledSources
import eu.kanade.domain.source.interactor.ToggleSourcePin
import eu.kanade.domain.source.service.SourcePreferences
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.WhileSubscribed
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.discover.Loadable
import mihon.feature.media.ui.MediaMode
import mihon.feature.sourcehealth.SourceHealthMonitor
import mihon.feature.sourcehealth.SourceHealthStatus
import tachiyomi.data.source.NoResultsException
import tachiyomi.domain.chapter.interactor.SetMangaDefaultChapterFlags
import tachiyomi.domain.chapter.repository.ChapterRepository
import tachiyomi.domain.history.interactor.GetHistory
import tachiyomi.domain.manga.model.Manga
import tachiyomi.domain.manga.model.asMangaCover
import tachiyomi.domain.manga.repository.MangaRepository
import tachiyomi.domain.source.model.Pin
import tachiyomi.domain.source.model.Source
import tachiyomi.domain.source.repository.SourceRepository
import tachiyomi.source.local.isLocal
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds

/**
 * Manga shelves: a source's first page of Popular or Latest through the same paging source as opening it (so source
 * health, the library link and the source's rate limit apply), three at a time, first 20 titles, kept 20 minutes for
 * the app's lifetime. Every shelf is its own flow, so one loading never touches the others.
 */
@Inject
@SingleIn(AppScope::class)
class MangaShelfStore(
    @AppCoroutineScope private val scope: CoroutineScope,
    private val sourceRepository: SourceRepository,
) {
    private val shelves = ConcurrentHashMap<String, MutableStateFlow<Loadable<List<ShelfItem>>>>()
    private val loadedAt = ConcurrentHashMap<String, Long>()
    private val running = ConcurrentHashMap.newKeySet<String>()
    private val limiter = Semaphore(MAX_LOADING)

    fun shelf(sourceId: Long, latest: Boolean): StateFlow<Loadable<List<ShelfItem>>> = flow(key(sourceId, latest))

    /** Loads a shelf unless a fresh copy is here or it's already loading. A forced refresh keeps the old titles. */
    fun load(sourceId: Long, latest: Boolean, force: Boolean = false) {
        val key = key(sourceId, latest)
        val flow = flow(key)
        val fresh = flow.value is Loadable.Ready &&
            System.currentTimeMillis() - (loadedAt[key] ?: 0L) < FRESH_FOR.inWholeMilliseconds
        if (fresh && !force) return
        if (!running.add(key)) return
        if (flow.value !is Loadable.Ready) flow.value = Loadable.Loading
        scope.launch(Dispatchers.IO) {
            try {
                val result = limiter.withPermit { fetch(sourceId, latest) }
                if (result is Loadable.Ready || flow.value !is Loadable.Ready) flow.value = result
                loadedAt[key] = System.currentTimeMillis()
            } finally {
                running.remove(key)
            }
        }
    }

    /** Marks a title in or out of the library on every shelf showing it. */
    fun setInLibrary(mangaId: Long, inLibrary: Boolean) {
        val id = mangaId.toString()
        shelves.values.forEach { flow ->
            flow.update { state ->
                if (state is Loadable.Ready && state.value.any { it.id == id }) {
                    Loadable.Ready(state.value.map { if (it.id == id) it.copy(inLibrary = inLibrary) else it })
                } else {
                    state
                }
            }
        }
    }

    private fun flow(key: String) = shelves.getOrPut(key) { MutableStateFlow(Loadable.Loading) }

    private suspend fun fetch(sourceId: Long, latest: Boolean): Loadable<List<ShelfItem>> = try {
        val paging = if (latest) sourceRepository.getLatest(sourceId) else sourceRepository.getPopular(sourceId)
        when (val page = paging.load(PagingSource.LoadParams.Refresh(null, PAGE_SIZE, false))) {
            is PagingSource.LoadResult.Page -> Loadable.Ready(page.data.take(PAGE_SIZE).map(::item))
            is PagingSource.LoadResult.Error -> if (page.throwable is NoResultsException) {
                Loadable.Ready(emptyList())
            } else {
                Loadable.Failed(page.throwable)
            }
            is PagingSource.LoadResult.Invalid -> Loadable.Failed(IllegalStateException())
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Loadable.Failed(e)
    }

    companion object {
        private const val MAX_LOADING = 3
        private const val PAGE_SIZE = 20
        private val FRESH_FOR = 20.minutes

        fun key(sourceId: Long, latest: Boolean) = "$sourceId:${if (latest) "latest" else "popular"}"

        fun item(manga: Manga) = ShelfItem(
            id = manga.id.toString(),
            title = manga.title,
            subtitle = manga.author?.takeIf { it.isNotBlank() },
            cover = manga.asMangaCover(),
            inLibrary = manga.favorite,
        )
    }
}

/** A title read recently: the card, and the chapter Continue opens. */
@Immutable
data class ContinueEntry(val item: ShelfItem, val mangaId: Long, val chapterId: Long, val chapterName: String)

/** What the manga page is made of, apart from shelf contents (each shelf collects its own). */
@Immutable
data class MangaPage(
    val loaded: Boolean = false,
    val layout: BrowseLayout = BrowseLayout.Default,
    /** Visible section ids, top to bottom. */
    val sections: List<String> = emptyList(),
    /** Every available section in order, and which are on, for Customize. */
    val available: List<String> = emptyList(),
    val shown: Set<String> = emptySet(),
    val sources: Map<Long, Source> = emptyMap(),
    val strip: List<SourceTileItem> = emptyList(),
    val grid: List<SourceTileItem> = emptyList(),
    val languages: List<String> = emptyList(),
) {
    fun latest(sourceId: Long) = BrowseSection.sourceShelf(sourceId) in layout.latestShelves
}

@Inject
@ViewModelKey
@ContributesIntoMap(AppScope::class, binding = binding<ViewModel>())
class ModernMangaViewModel(
    getEnabledSources: GetEnabledSources,
    getHistory: GetHistory,
    healthMonitor: SourceHealthMonitor,
    private val chapterRepository: ChapterRepository,
    private val mangaRepository: MangaRepository,
    private val sourcePreferences: SourcePreferences,
    private val preferences: BrowseStylePreferences,
    private val toggleSourcePin: ToggleSourcePin,
    private val updateManga: UpdateManga,
    private val setMangaDefaultChapterFlags: SetMangaDefaultChapterFlags,
    val shelves: MangaShelfStore,
) : ViewModel() {

    private val sources = getEnabledSources.subscribe()
        .map { list -> list.filterNot { it.isUsedLast } }
        .distinctUntilChanged()

    private val health = healthMonitor.records
        .map { healthMonitor.snapshot() }
        .distinctUntilChanged()

    val page: StateFlow<MangaPage> = combine(
        sources,
        sourcePreferences.lastUsedSource.changes(),
        preferences.layoutChanges(MediaMode.MANGA),
        health,
    ) { sources, lastUsed, layout, health -> page(sources, lastUsed, layout, health) }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5.seconds), MangaPage())

    /** The most recently read series, newest first. */
    val continueReading: StateFlow<List<ContinueEntry>> = getHistory.subscribe("")
        .map { history ->
            val recent = history.distinctBy { it.mangaId }.take(CONTINUE_COUNT)
            val chapters = chapterRepository.getChaptersByMangaIds(recent.map { it.mangaId })
            recent.map { entry ->
                val list = chapters[entry.mangaId].orEmpty()
                val chapter = list.firstOrNull { it.id == entry.chapterId }
                val read = list.count { it.read }
                ContinueEntry(
                    item = ShelfItem(
                        id = entry.mangaId.toString(),
                        title = entry.title,
                        subtitle = chapter?.name,
                        cover = entry.coverData,
                        progress = if (list.isEmpty()) null else read.toFloat() / list.size,
                    ),
                    mangaId = entry.mangaId,
                    chapterId = entry.chapterId,
                    chapterName = chapter?.name.orEmpty(),
                )
            }
        }
        .flowOn(Dispatchers.IO)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5.seconds), emptyList())

    private val languageFilter = MutableStateFlow<String?>(null)
    val selectedLanguage: StateFlow<String?> = languageFilter.asStateFlow()

    fun selectLanguage(lang: String?) {
        languageFilter.value = lang
    }

    fun togglePin(sourceId: Long) {
        page.value.sources[sourceId]?.let(toggleSourcePin::await)
    }

    fun toggleLatest(sourceId: Long) = preferences.update(MediaMode.MANGA) { layout ->
        val id = BrowseSection.sourceShelf(sourceId)
        layout.copy(
            latestShelves = if (id in
                layout.latestShelves
            ) {
                layout.latestShelves - id
            } else {
                layout.latestShelves + id
            },
        )
    }

    fun setVisible(id: String, visible: Boolean) = preferences.update(MediaMode.MANGA) {
        it.copy(visibility = it.visibility + (id to visible))
    }

    /** Adds the title to the library (default category, as a long press in a source does) or removes it. */
    fun toggleLibrary(mangaId: Long) {
        viewModelScope.launch {
            val manga = withContext(Dispatchers.IO) { mangaRepository.getMangaById(mangaId) }
            val favorite = !manga.favorite
            withContext(Dispatchers.IO) {
                if (favorite) setMangaDefaultChapterFlags.await(manga)
                updateManga.awaitUpdateFavorite(mangaId, favorite)
            }
            shelves.setInLibrary(mangaId, favorite)
        }
    }

    fun refresh() {
        val page = page.value
        page.sections.mapNotNull(BrowseSection::sourceIdOf).forEach { shelves.load(it, page.latest(it), force = true) }
    }

    private fun page(
        all: List<Source>,
        lastUsed: Long,
        layout: BrowseLayout,
        health: Map<Long, SourceHealthStatus>,
    ): MangaPage {
        val pins = all.filter { Pin.Actual in it.pin }.map { it.id.toString() }.toSet()
        val ids = all.map { it.id }
        val defaults = BrowseLayoutLogic.defaultMangaShelves(ids, pins, lastUsed)
            .map(BrowseSection::sourceShelf)
            .toSet()
        val available = BrowseSection.fixed(MediaMode.MANGA) + ids.map(BrowseSection::sourceShelf)
        val defaultVisible = { id: String -> BrowseSection.sourceIdOf(id) == null || id in defaults }
        val ordered = BrowseLayoutLogic.ordered(layout.order, available, BrowseSection.defaultOrder(MediaMode.MANGA))
        val shown = ordered.filter { BrowseLayoutLogic.isVisible(it, layout, defaultVisible) }
        fun tile(source: Source, lastUsedTile: Boolean = false) = SourceTileItem(
            id = source.id.toString(),
            name = source.name,
            lang = if (source.isLocal()) "other" else source.lang,
            pinned = Pin.Actual in source.pin && !lastUsedTile,
            lastUsed = lastUsedTile,
            health = health[source.id],
        )
        val last = all.firstOrNull { it.id == lastUsed }
        val pinned = all.filter { Pin.Actual in it.pin && it.id != lastUsed }
        val strip = listOfNotNull(last?.let { tile(it, lastUsedTile = true) }) +
            (pinned.ifEmpty { if (last == null) all.take(STRIP_FALLBACK) else emptyList() }).map { tile(it) }
        return MangaPage(
            loaded = true,
            layout = layout,
            sections = shown,
            available = ordered,
            shown = shown.toSet(),
            sources = all.associateBy { it.id },
            strip = strip,
            grid = all.map { tile(it) },
            languages = all.map { if (it.isLocal()) "other" else it.lang }.distinct().sorted(),
        )
    }

    private companion object {
        const val CONTINUE_COUNT = 15
        const val STRIP_FALLBACK = 6
    }
}
