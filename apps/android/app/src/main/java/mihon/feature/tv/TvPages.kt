package mihon.feature.tv

import android.content.Context
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.text.HtmlCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.Navigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.tachiyomi.ui.manga.MangaScreen
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.account.rememberTvFriendsRow
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.DiscoverRow
import mihon.feature.media.discover.DiscoverViewModel
import mihon.feature.media.discover.Loadable
import mihon.feature.media.discover.ui.CatalogActions
import mihon.feature.media.discover.ui.rememberCatalogActions
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.TvRow
import mihon.feature.media.stremio.ui.TvDiscoverViewModel
import mihon.feature.media.stremio.ui.tvRowTitles
import mihon.feature.media.tracking.tv.TvRec
import mihon.feature.media.ui.MediaLibrarySort
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.library.ContinueWatchingHides
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.feature.media.ui.library.MediaLibraryGrouping
import mihon.feature.media.ui.library.MediaLibraryViewModel
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.media.ui.library.remainingText
import mihon.feature.media.ui.library.rememberContinueHidden
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Explore
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.domain.manga.model.Manga
import tachiyomi.domain.manga.model.asMangaCover
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/** Turns the app's titles into [TvItem]s whose actions open or play them. */
class TvItems(
    private val context: Context,
    private val navigator: Navigator,
    private val scope: CoroutineScope,
    private val catalog: CatalogActions,
) {
    private fun details(media: Media) =
        navigator.push(MediaDetailScreen(media.sourceId, media.url, media.title, media.thumbnailUrl))

    /** Plays where the user left off; the page instead when that fails (source gone, nothing stored yet). */
    fun resume(entry: MediaLibraryEntry) {
        scope.launch {
            runCatching { context.appGraph.mediaPlaybackLauncher.pressPlay(context, entry.media, entry.resume?.id) }
                .onFailure { details(entry.media) }
        }
    }

    /** A library title: opens its page; the hero also offers Play. */
    fun library(entry: MediaLibraryEntry, eyebrow: String? = null) = TvItem(
        key = "media:${entry.media.id}",
        title = entry.media.title,
        image = entry.media.thumbnailUrl,
        backdrop = entry.media.backgroundUrl,
        meta = meta(entry.media.year?.toString(), entry.media.genre.take(3).joinToString(", ")),
        description = entry.media.description?.let(::plainText),
        progress = entry.progress.takeIf { entry.started && it < 1f },
        accent = accent(entry.media.kind),
        eyebrow = eyebrow,
        onPlay = { resume(entry) }.takeIf { entry.total > 0 },
        onClick = { details(entry.media) },
    )

    /** The Continue watching card whose menu (Open page, Remove) is open. */
    var menuFor by mutableStateOf<MediaLibraryEntry?>(null)

    /** A Continue watching card: plays right away; a long press offers its page and removing it from the row. */
    fun continuing(entry: MediaLibraryEntry): TvItem {
        val episode = entry.resume
        return TvItem(
            key = "continue:${entry.media.id}",
            title = entry.media.title,
            image = episode?.previewUrl ?: entry.media.backgroundUrl ?: entry.media.thumbnailUrl,
            backdrop = entry.media.backgroundUrl,
            meta = episode?.let {
                meta(
                    episodeLabel(it.seasonNumber, it.episodeNumber).takeIf { _ -> entry.total > 1 },
                    remainingText(it.positionMs, it.durationMs),
                )
            },
            progress = episode?.takeIf { it.durationMs > 0 }?.let { it.positionMs.toFloat() / it.durationMs },
            accent = accent(entry.media.kind),
            onLongClick = { menuFor = entry },
            onClick = { resume(entry) },
        )
    }

    fun catalog(media: CatalogMedia, eyebrow: String? = null) = TvItem(
        key = "anilist:${media.id}",
        title = media.title,
        image = media.cover,
        backdrop = media.banner,
        meta = meta(
            media.startYear?.toString(),
            media.format?.replace('_', ' '),
            media.averageScore?.let { context.stringResource(MR.strings.tvui_rating, "%.1f".format(it / 10.0)) },
            media.genres.take(2).joinToString(", "),
        ),
        description = media.description?.let(::plainText),
        accent = TvAccents.Anime,
        eyebrow = eyebrow,
        onClick = { catalog.open(media) },
    )

    fun stremio(item: StremioMetaPreview, eyebrow: String? = null): TvItem {
        val anime = context.appGraph.animeDetector.knownAnime(item.id.substringBefore(':'))
        return stremioItem(item, eyebrow, anime)
    }

    private fun stremioItem(item: StremioMetaPreview, eyebrow: String?, anime: Boolean) = TvItem(
        key = "stremio:${item.type}:${item.id}",
        title = item.name,
        image = item.poster,
        backdrop = item.background,
        meta = meta(
            context.stringResource(MR.strings.media_kind_anime).takeIf { anime },
            item.releaseInfo,
            item.imdbRating?.let { context.stringResource(MR.strings.tvui_rating, it.toString()) },
            item.genres.take(2).joinToString(", "),
        ),
        description = item.description,
        accent = when {
            anime -> TvAccents.Anime
            item.type == "movie" -> TvAccents.Movies
            else -> TvAccents.Shows
        },
        eyebrow = eyebrow,
        onClick = { navigator.push(MediaDetailScreen(MediaSources.STREMIO_ID, item.ref.url, item.name, item.poster)) },
    )

    fun recommendation(rec: TvRec) = TvItem(
        key = "rec:${rec.imdbId ?: rec.tmdbId ?: rec.traktId ?: rec.title}",
        title = rec.title,
        image = rec.poster,
        meta = rec.year?.toString(),
        accent = accent(rec.kind),
        onClick = {
            scope.launch {
                val url = context.appGraph.tvRecommendations.withImdb(rec).stremioUrl ?: return@launch
                navigator.push(MediaDetailScreen(MediaSources.STREMIO_ID, url, rec.title, rec.poster))
            }
        },
    )

    fun source(sourceId: Long, item: MediaItem) = TvItem(
        key = "source:$sourceId:${item.url}",
        title = item.title,
        image = item.cover,
        meta = meta(item.year?.toString(), item.type),
        accent = TvAccents.Anime,
        onClick = { navigator.push(MediaDetailScreen(sourceId, item.url, item.title, item.cover)) },
    )

    fun manga(manga: Manga) = TvItem(
        key = "manga:${manga.id}",
        title = manga.title,
        image = manga.asMangaCover(),
        onClick = { navigator.push(MangaScreen(manga.id)) },
    )

    private fun accent(kind: MediaKind) = when (kind) {
        MediaKind.ANIME -> TvAccents.Anime
        MediaKind.TV -> TvAccents.Shows
        MediaKind.MOVIE -> TvAccents.Movies
        else -> null
    }

    private fun meta(vararg parts: String?) = parts.filterNot {
        it.isNullOrBlank()
    }.joinToString("  ·  ").ifBlank { null }
}

@Composable
fun rememberTvItems(): TvItems {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    val scope = rememberCoroutineScope()
    val catalog = rememberCatalogActions()
    val items = remember(navigator, catalog) { TvItems(context, navigator, scope, catalog) }
    items.menuFor?.let { entry ->
        TvChoicePanel(
            title = entry.media.title,
            choices = listOf(
                "open" to stringResource(MR.strings.media_continue_open_page),
                "remove" to stringResource(MR.strings.media_continue_remove),
            ),
            current = null,
            onDismissRequest = { items.menuFor = null },
        ) { choice ->
            items.menuFor = null
            if (choice == "open") {
                navigator.push(MediaDetailScreen(entry.media.sourceId, entry.media.url, entry.media.title))
            } else {
                val hidden = context.appGraph.mediaPreferences.continueHidden
                hidden.set(ContinueWatchingHides.hide(hidden.get(), entry.media.id, System.currentTimeMillis()))
            }
        }
    }
    return items
}

/** AniList descriptions come with HTML. */
fun plainText(html: String): String =
    HtmlCompat.fromHtml(html, HtmlCompat.FROM_HTML_MODE_LEGACY).toString().replace(Regex("\\s+"), " ").trim()

private fun <T> Loadable<List<T>>?.row(key: String, title: String, map: (T) -> TvItem): TvRowData? = when (this) {
    null, Loadable.Loading -> TvRowData(key, title, emptyList(), loading = true)
    is Loadable.Ready -> TvRowData(key, title, value.map(map))
    is Loadable.Failed -> null
}

private fun <T> interleave(a: List<T>, b: List<T>): List<T> = buildList {
    for (i in 0 until maxOf(a.size, b.size)) {
        a.getOrNull(i)?.let(::add)
        b.getOrNull(i)?.let(::add)
    }
}

private fun <T> Loadable<List<T>>.readyOrEmpty(): List<T> = (this as? Loadable.Ready)?.value.orEmpty()

/** The library, re-read when the page comes back from the player. */
@Composable
internal fun libraryState(): MediaLibraryViewModel.State {
    val library = metroViewModel<MediaLibraryViewModel>()
    LifecycleResumeEffect(library) {
        library.refresh()
        onPauseOrDispose {}
    }
    return library.state.collectAsStateWithLifecycle().value
}

internal fun MediaLibraryViewModel.State.ofMode(mode: MediaMode) =
    entries.filter { MediaLibraryGrouping.matches(it.media, mode) }

internal fun MediaLibraryViewModel.State.continuing(mode: MediaMode?, hidden: Map<Long, Long>) =
    MediaLibraryGrouping.continueWatching(
        ungrouped.filter {
            mode == null ||
                MediaLibraryGrouping.matches(it.media, mode)
        },
        hidden = hidden,
    )

private fun recent(entries: List<MediaLibraryEntry>) =
    entries.sortedByDescending { maxOf(it.lastWatched, it.media.dateAdded) }.take(30)

@Composable
private fun anilistTitles() = mapOf(
    DiscoverRow.TRENDING to stringResource(MR.strings.discover_row_trending),
    DiscoverRow.SEASON to stringResource(MR.strings.discover_row_season),
    DiscoverRow.POPULAR to stringResource(MR.strings.discover_row_popular),
    DiscoverRow.TOP_RATED to stringResource(MR.strings.discover_row_top_rated),
)

@Composable
private fun recommendations(): List<TvRec> {
    val context = LocalContext.current
    return produceState(emptyList<TvRec>()) { value = context.appGraph.tvRecommendations.recommendedForYou() }.value
}

@Composable
fun TvHomePage() {
    val context = LocalContext.current
    val items = rememberTvItems()
    val library = libraryState()
    val hidden by context.appGraph.mediaPreferences.hiddenModes.collectAsState()
    val animeOn = MediaMode.ANIME.name !in hidden
    val moviesOn = MediaMode.MOVIES_TV.name !in hidden
    val movies = if (moviesOn) metroViewModel<TvDiscoverViewModel>().state.collectAsStateWithLifecycle().value else null
    val anime = if (animeOn) metroViewModel<DiscoverViewModel>().state.collectAsStateWithLifecycle().value else null
    val recs = if (moviesOn) recommendations() else emptyList()
    val anilist = anilistTitles()
    val fromFriends = rememberTvFriendsRow()
    val continueLabel = stringResource(MR.strings.media_continue_watching)
    val featuredLabel = stringResource(MR.strings.discover_row_featured)
    val trendingLabel = stringResource(MR.strings.discover_row_trending)
    val continuing = library.continuing(null, rememberContinueHidden()).filter {
        (animeOn || it.media.kind !in MediaMode.ANIME.kinds) &&
            (moviesOn || it.media.kind !in MediaMode.MOVIES_TV.kinds)
    }

    val hero = continuing.filter { it.media.backgroundUrl != null }.take(2).map { items.library(it, continueLabel) } +
        interleave(
            movies?.featured?.readyOrEmpty().orEmpty().take(3).map { items.stremio(it, featuredLabel) },
            anime?.featured?.readyOrEmpty().orEmpty().take(3).map { items.catalog(it, trendingLabel) },
        )
    val rows = listOfNotNull(
        TvRowData("continue", continueLabel, continuing.map(items::continuing), wide = true),
        fromFriends,
        if (animeOn) {
            TvRowData(
                "anime",
                stringResource(MR.strings.tvui_your_anime),
                recent(library.ofMode(MediaMode.ANIME)).map {
                    items.library(it)
                },
            )
        } else {
            null
        },
        if (moviesOn) {
            TvRowData(
                "shows",
                stringResource(MR.strings.tvui_your_shows),
                recent(library.ofMode(MediaMode.MOVIES_TV)).map {
                    items.library(it)
                },
            )
        } else {
            null
        },
        anime?.rows?.get(DiscoverRow.TRENDING).takeIf { animeOn }
            ?.row("trending", anilist.getValue(DiscoverRow.TRENDING)) { items.catalog(it) },
        movies?.items?.get(TvRow.POPULAR_MOVIES.id)
            ?.row(TvRow.POPULAR_MOVIES.id, stringResource(MR.strings.tv_row_popular_movies)) { items.stremio(it) },
        movies?.items?.get(TvRow.POPULAR_SERIES.id)
            ?.row(TvRow.POPULAR_SERIES.id, stringResource(MR.strings.tv_row_popular_series)) { items.stremio(it) },
        TvRowData("recommended", stringResource(MR.strings.tv_recommended_for_you), recs.map(items::recommendation)),
        anime?.rows?.get(DiscoverRow.SEASON)?.row("season", anilist.getValue(DiscoverRow.SEASON)) { items.catalog(it) },
        movies?.items?.get(TvRow.TOP_MOVIES.id)
            ?.row(TvRow.TOP_MOVIES.id, stringResource(MR.strings.tv_row_top_movies)) { items.stremio(it) },
    )
    TvBrowse(hero = hero, rows = rows)
}

/** One row per library category (Watching, Plan to watch, …), most recently watched first. */
@Composable
private fun libraryRows(library: MediaLibraryViewModel.State, mode: MediaMode, items: TvItems): List<TvRowData> {
    val allLabel = stringResource(MR.strings.label_library)
    return MediaLibraryGrouping.tabs(
        entries = library.ofMode(mode),
        categories = library.categories,
        statusCategories = library.statusCategories,
        allLabel = allLabel,
        sort = MediaLibrarySort.LAST_WATCHED,
    ).map { tab -> TvRowData("category:${tab.category.id}", tab.category.name, tab.entries.map { items.library(it) }) }
}

@Composable
fun TvAnimePage() {
    val items = rememberTvItems()
    val library = libraryState()
    val anime by metroViewModel<DiscoverViewModel>().state.collectAsStateWithLifecycle()
    val titles = anilistTitles()
    val trending = stringResource(MR.strings.discover_row_trending)
    val rows = listOf(
        TvRowData(
            "continue",
            stringResource(MR.strings.media_continue_watching),
            library.continuing(MediaMode.ANIME, rememberContinueHidden()).map(items::continuing),
            wide = true,
        ),
    ) + libraryRows(library, MediaMode.ANIME, items) +
        listOf(DiscoverRow.TRENDING, DiscoverRow.SEASON, DiscoverRow.POPULAR, DiscoverRow.TOP_RATED).mapNotNull { row ->
            anime.rows[row].row(row.id, titles.getValue(row)) { items.catalog(it) }
        }
    TvBrowse(
        hero = anime.featured.readyOrEmpty().take(6).map { items.catalog(it, trending) },
        rows = rows,
    )
}

@Composable
fun TvMoviesPage() {
    val items = rememberTvItems()
    val library = libraryState()
    val viewModel = metroViewModel<TvDiscoverViewModel>()
    val movies by viewModel.state.collectAsStateWithLifecycle()
    LifecycleResumeEffect(viewModel) {
        viewModel.loadContinueWatching()
        onPauseOrDispose {}
    }
    val titles = tvRowTitles(movies)
    val featured = stringResource(MR.strings.discover_row_featured)
    val fixed =
        setOf(TvDiscoverRows.FEATURED, TvDiscoverRows.CONTINUE, TvDiscoverRows.GENRES, TvDiscoverRows.RECOMMENDED)
    val rows = listOf(
        TvRowData(
            "continue",
            stringResource(MR.strings.media_continue_watching),
            library.continuing(MediaMode.MOVIES_TV, rememberContinueHidden()).map(items::continuing),
            wide = true,
        ),
    ) + libraryRows(library, MediaMode.MOVIES_TV, items) +
        TvRowData(
            "recommended",
            stringResource(MR.strings.tv_recommended_for_you),
            recommendations().map(items::recommendation),
        ) +
        movies.order.filter { it !in fixed }.mapNotNull { id ->
            movies.items[id]?.row(id, titles[id].orEmpty()) { items.stremio(it) }
        }
    TvBrowse(
        hero = movies.featured.readyOrEmpty().map { items.stremio(it, featured) },
        rows = rows,
    )
}

/** The manga library as a poster grid; titles open the phone manga page and reader. */
@Composable
fun TvMangaPage() {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    val browse: @Composable (Modifier) -> Unit = { modifier ->
        TvButton(
            stringResource(MR.strings.tvui_browse_sources),
            MaterialSymbols.Rounded.Explore,
            onClick = { navigator.push(TvMangaBrowseScreen()) },
            modifier = modifier,
        )
    }
    val items = rememberTvItems()
    var manga by remember { mutableStateOf<List<Manga>?>(null) }
    LaunchedEffect(Unit) {
        manga = context.appGraph.getFavorites.await().sortedBy { it.title.lowercase() }
    }
    val list = manga
    val requester = remember { FocusRequester() }
    LaunchedEffect(list?.isNotEmpty()) {
        if (list == null) return@LaunchedEffect
        withFrameNanos {}
        runCatching { requester.requestFocus() }
    }
    Box(Modifier.fillMaxSize()) {
        when {
            list == null -> Unit
            list.isEmpty() -> Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
                TvEmpty(stringResource(MR.strings.tvui_nothing_yet))
                browse(Modifier.padding(top = 24.dp).focusRequester(requester))
            }
            else -> LazyVerticalGrid(
                columns = GridCells.FixedSize(TvDimens.PosterWidth),
                modifier = Modifier.fillMaxSize().focusRequester(requester).focusGroup(),
                contentPadding = PaddingValues(
                    start = LocalTvContentStart.current,
                    end = TvDimens.SafeHorizontal,
                    top = TvDimens.SafeVertical,
                    bottom = TvDimens.SafeVertical,
                ),
                horizontalArrangement = Arrangement.spacedBy(TvDimens.CardGap),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                item(key = "title", span = { GridItemSpan(maxLineSpan) }) {
                    Row(
                        Modifier.padding(bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(24.dp),
                    ) {
                        Text(
                            stringResource(MR.strings.tvui_your_manga),
                            style = MaterialTheme.typography.headlineSmall,
                        )
                        browse(Modifier)
                    }
                }
                items(list, key = { it.id }) { item ->
                    TvCard(items.manga(item), width = TvDimens.PosterWidth, wide = false, onFocus = {})
                }
            }
        }
    }
}
