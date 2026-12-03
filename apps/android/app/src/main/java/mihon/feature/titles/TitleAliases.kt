package mihon.feature.titles

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.data.track.TrackerManager
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.myanimelist.MyAnimeListApi
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.Json
import logcat.LogPriority
import mihon.app.di.appGraph
import mihon.core.metro.AppCoroutineScope
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.TitleAlias
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository
import shiori.domain.media.repository.TitleAliasRepository
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.library.service.LibraryPreferences
import tachiyomi.domain.manga.interactor.GetLibraryManga
import tachiyomi.domain.track.repository.TrackRepository

/** The switch and the cached English titles, by [key]. */
data class TitleAliasState(
    val englishOn: Boolean = false,
    val english: Map<String, String> = emptyMap(),
) {
    fun english(title: String, kind: TitleKind?): String? = kind?.let { english[key(it, title)] }

    /** The title to show for a series of [kind] (null for movies, TV and anything else without English titles). */
    fun display(title: String, kind: TitleKind?): String =
        TitleAliasRules.display(title, kind, englishOn, english(title, kind))

    /** A series page's second line, or null. */
    fun otherName(title: String, kind: TitleKind?): String? =
        TitleAliasRules.otherName(title, kind, englishOn, english(title, kind))

    /** Whether [query] is in the title or its cached English title, whether or not the switch is on. */
    fun matches(title: String, kind: TitleKind?, query: String): Boolean =
        title.contains(query, ignoreCase = true) ||
            english(title, kind)?.contains(query, ignoreCase = true) == true

    companion object {
        fun key(kind: TitleKind, title: String) = "${kind.value}|${TitleAliasRules.normalise(title)}"
    }
}

/** A library series that may need its English title looked up. */
private data class Subject(val title: String, val kind: TitleKind, val aniListId: Long?, val malId: Long?) {
    val key = TitleAliasRules.normalise(title)
    val wanted = TitleAliasRules.wanted(aniListId, malId)
}

/**
 * English titles for library manga and anime (`docs/english-titles.md` in the monorepo): the cached titles as
 * [state], and the refresh passes that fill the cache from AniList and MyAnimeList while the switch is on.
 */
@OptIn(FlowPreview::class)
@Inject
@SingleIn(AppScope::class)
class TitleAliases(
    private val repository: TitleAliasRepository,
    private val libraryPreferences: LibraryPreferences,
    private val getLibraryManga: GetLibraryManga,
    private val trackRepository: TrackRepository,
    private val trackerManager: TrackerManager,
    private val mediaRepository: MediaRepository,
    private val mediaTrackRepository: MediaTrackRepository,
    network: NetworkHelper,
    json: Json,
    @AppCoroutineScope private val scope: CoroutineScope,
) {
    private val fetcher = TitleAliasFetcher(OkHttpMediaHttp(network.client), json, MyAnimeListApi.CLIENT_ID)
    private val running = Mutex()

    val state: StateFlow<TitleAliasState> = combine(
        libraryPreferences.englishTitles.changes(),
        repository.getAllAsFlow(),
    ) { on, rows ->
        TitleAliasState(
            englishOn = on,
            english = rows.mapNotNull { row ->
                val english = row.english ?: return@mapNotNull null
                "${row.kind}|${row.titleKey}" to english
            }.toMap(),
        )
    }
        .stateIn(scope, SharingStarted.Eagerly, TitleAliasState(englishOn = libraryPreferences.englishTitles.get()))

    fun display(title: String, kind: TitleKind?): String = state.value.display(title, kind)

    /**
     * Refreshes on launch and when the switch goes on, then whenever the library or its tracker links change.
     * Nothing is fetched while the switch is off.
     */
    fun start() {
        val library = combine(
            getLibraryManga.subscribe().map { list -> list.map { it.manga.id to it.manga.title }.toSet() },
            trackRepository.getTracksAsFlow().map { list ->
                list.map { Triple(it.mangaId, it.trackerId, it.remoteId) }
            },
            mediaRepository.getFavoritesAsFlow().map { list -> list.map { it.id to it.title }.toSet() },
        ) { manga, tracks, media -> Triple(manga, tracks.toSet(), media) }
            .distinctUntilChanged()
        combine(libraryPreferences.englishTitles.changes(), library) { on, _ -> on }
            .debounce(LIBRARY_SETTLE_MS)
            .filter { it }
            .onEach { refresh() }
            .launchIn(scope)
    }

    private fun refresh() {
        if (!running.tryLock()) return
        scope.launch {
            try {
                pass()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Offline or rate limited: whatever is still due waits for the next pass
                logcat(LogPriority.WARN, e) { "English titles pass stopped" }
            } finally {
                running.unlock()
            }
        }
    }

    private suspend fun pass() {
        val now = System.currentTimeMillis()
        val rows = repository.getAll().associateBy { "${it.kind}|${it.titleKey}" }
        val due = subjects()
            .filter { TitleAliasRules.isDue(rows["${it.kind.value}|${it.key}"], it.wanted, now) }
            .take(MAX_PER_PASS)
        if (due.isEmpty()) return

        val search = mutableListOf<Subject>()
        val viaMal = mutableListOf<Subject>()

        due.filter { it.wanted is WantedSource.AniList }.chunked(TitleAliasFetcher.ID_BATCH).forEach { batch ->
            val found = fetcher.aniListByIds(batch.map { it.aniListId!! to it.kind })
            repository.upsert(
                batch.mapNotNull { subject ->
                    val media = found[subject.aniListId]
                    if (media == null) {
                        if (subject.malId != null && subject.malId > 0) viaMal += subject else search += subject
                        return@mapNotNull null
                    }
                    alias(subject, TitleAliasRules.cleaned(media.english), TitleAliasSource.ANILIST, media.id)
                },
            )
        }

        (due.filter { it.wanted is WantedSource.MyAnimeList } + viaMal).forEach { subject ->
            when (val result = fetcher.malEnglish(subject.malId!!, subject.kind)) {
                is TitleAliasFetcher.MalResult.Found ->
                    repository.upsert(listOf(alias(subject, result.english, TitleAliasSource.MAL, subject.malId)))
                TitleAliasFetcher.MalResult.NotFound -> search += subject
            }
        }

        (due.filter { it.wanted is WantedSource.Search } + search).chunked(TitleAliasFetcher.SEARCH_BATCH)
            .forEach { batch ->
                val results = fetcher.aniListSearch(batch.map { it.title to it.kind })
                repository.upsert(
                    batch.mapIndexed { i, subject ->
                        val match = TitleAliasRules.match(
                            subject.title,
                            subject.kind,
                            results.getOrElse(i) {
                                emptyList()
                            },
                        )
                        if (match == null) {
                            alias(subject, null, TitleAliasSource.NONE, null)
                        } else {
                            alias(subject, match.english, TitleAliasSource.SEARCH, match.id)
                        }
                    },
                )
            }
    }

    private fun alias(subject: Subject, english: String?, source: String, remoteId: Long?) = TitleAlias(
        titleKey = subject.key,
        kind = subject.kind.value,
        english = english,
        source = source,
        remoteId = remoteId,
        fetchedAt = System.currentTimeMillis(),
    )

    /** Library manga and anime, one per title and kind, preferring one linked to AniList or MyAnimeList. */
    private suspend fun subjects(): List<Subject> {
        val manga = getLibraryManga.await().map { it.manga }
        val tracks = trackRepository.getTracks().groupBy { it.mangaId }
        val aniList = trackerManager.aniList.id
        val mal = trackerManager.myAnimeList.id
        val mangaSubjects = manga.map { entry ->
            val linked = tracks[entry.id].orEmpty()
            Subject(
                title = entry.title,
                kind = TitleKind.MANGA,
                aniListId = linked.firstOrNull { it.trackerId == aniList && it.remoteId > 0 }?.remoteId,
                malId = linked.firstOrNull { it.trackerId == mal && it.remoteId > 0 }?.remoteId,
            )
        }

        val anime = mediaRepository.getFavorites().filter { it.kind == MediaKind.ANIME }
        val ids = anime.map { it.id }
        val mediaTracks = mediaTrackRepository.getByMediaIds(ids)
        val externalIds = mediaRepository.getExternalIdsByMediaIds(ids)
        val animeSubjects = anime.map { entry ->
            val linked = mediaTracks[entry.id].orEmpty()
            val external = externalIds[entry.id].orEmpty()
            fun id(trackerId: Long, provider: String) =
                linked.firstOrNull { it.trackerId == trackerId && it.remoteId > 0 }?.remoteId
                    ?: external.firstOrNull { it.provider == provider }?.externalId?.toLongOrNull()
            Subject(
                title = entry.title,
                kind = TitleKind.ANIME,
                aniListId = id(AnimeTrackers.ANILIST, "anilist"),
                malId = id(AnimeTrackers.MAL, "mal"),
            )
        }

        val byKey = LinkedHashMap<String, Subject>()
        (mangaSubjects + animeSubjects).filter { it.key.isNotEmpty() }.forEach { subject ->
            val id = "${subject.kind.value}|${subject.key}"
            val existing = byKey[id]
            if (existing == null || existing.wanted == WantedSource.Search) byKey[id] = subject
        }
        return byKey.values.toList()
    }

    companion object {
        private const val MAX_PER_PASS = 500
        private const val LIBRARY_SETTLE_MS = 5_000L
    }
}

/** Anime have English titles; TV, movies and anything else keep theirs. */
val Media.titleKind: TitleKind? get() = mediaTitleKind(kind.value)

/** [titleKind] for a stored `media.kind` value. */
fun mediaTitleKind(kind: Long): TitleKind? = if (kind == MediaKind.ANIME.value) TitleKind.ANIME else null

/** The title to show for a series of [kind], following the "English titles" switch. */
@Composable
fun displayTitle(title: String, kind: TitleKind?): String {
    if (kind == null) return title
    val state by rememberTitleAliasState()
    return state.display(title, kind)
}

/** An AniList card's title: its own [english] one while the switch is on, else [title]. */
@Composable
fun aniListTitle(title: String, english: String?): String {
    val state by rememberTitleAliasState()
    return if (state.englishOn) TitleAliasRules.cleaned(english) ?: title else title
}

@Composable
fun rememberTitleAliasState() = LocalContext.current.let { context ->
    remember(context) { context.appGraph.titleAliases.state }
}.collectAsState()
