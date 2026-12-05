package mihon.feature.browse.modern

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import dev.zacsweers.metrox.viewmodel.metroViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.discover.AiringEntry
import mihon.feature.media.discover.AniListCatalogClient
import mihon.feature.media.discover.AniListQueries
import mihon.feature.media.discover.CatalogMatcher
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.DiscoverPreferences
import mihon.feature.media.discover.DiscoverRow
import mihon.feature.media.discover.DiscoverViewModel
import mihon.feature.media.discover.LibraryLinks
import mihon.feature.media.discover.Loadable
import mihon.feature.media.discover.schedule.ScheduleScreen
import mihon.feature.media.discover.ui.CatalogActions
import mihon.feature.media.discover.ui.CatalogInfoScreen
import mihon.feature.media.discover.ui.DiscoverGridScreen
import mihon.feature.media.discover.ui.catalogSubtitle
import mihon.feature.media.discover.ui.rememberCatalogActions
import mihon.feature.media.discover.ui.rowTitles
import mihon.feature.media.discover.ui.seasonLabel
import mihon.feature.media.runtime.InstalledMediaSource
import mihon.feature.media.servers.ConnectedServersSection
import mihon.feature.media.servers.ServerScope
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.browse.MediaRowScreen
import mihon.feature.media.ui.browse.MediaSourceScreen
import mihon.feature.media.ui.browse.itemSubtitle
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import mihon.feature.media.ui.library.ContinueWatchingRow
import mihon.feature.media.ui.library.MediaLibraryEntry
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import java.time.LocalDate
import java.time.ZoneId
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.time.Duration.Companion.minutes

/**
 * The week's airing schedule for the Schedule shelf, from the AniList client (its own cache and rate limit
 * underneath), kept 30 minutes for the app's lifetime.
 */
@Inject
@SingleIn(AppScope::class)
class ModernScheduleStore(
    @AppCoroutineScope private val scope: CoroutineScope,
    private val client: AniListCatalogClient,
    private val preferences: DiscoverPreferences,
) {
    private val mutableState = MutableStateFlow<Loadable<List<AiringEntry>>>(Loadable.Loading)
    val state: StateFlow<Loadable<List<AiringEntry>>> = mutableState.asStateFlow()
    private var loadedAt = 0L
    private val running = AtomicBoolean(false)

    fun load(force: Boolean = false) {
        val fresh = mutableState.value is Loadable.Ready &&
            System.currentTimeMillis() - loadedAt < FRESH_FOR.inWholeMilliseconds
        if (fresh && !force) return
        if (!running.compareAndSet(false, true)) return
        scope.launch {
            try {
                val zone = ZoneId.systemDefault()
                val (from, to) = BrowseScheduleLogic.window(LocalDate.now(zone), zone)
                val adult = preferences.adult.get()
                val entries = client.schedule(from, to).filter { adult || !it.media.isAdult }
                mutableState.value = Loadable.Ready(entries)
                loadedAt = System.currentTimeMillis()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (mutableState.value !is Loadable.Ready) mutableState.value = Loadable.Failed(e)
            } finally {
                running.set(false)
            }
        }
    }

    private companion object {
        val FRESH_FOR = 30.minutes
    }
}

/** The anime page's structure; each row collects its own contents. */
@Immutable
private data class AnimePage(
    val sections: List<String>,
    val sources: List<InstalledMediaSource>,
    val sourceNames: Map<Long, String>,
)

/** The anime sources of the Modern page, pinned ones (Modern's own pins) first. */
private fun animeSources(installed: Map<Long, InstalledMediaSource>?, pinned: List<String>) =
    CatalogMatcher.animeOnly(installed.orEmpty().values)
        .sortedBy { source -> pinned.indexOf(source.id.toString()).let { if (it < 0) Int.MAX_VALUE else it } }

fun animeAvailable(sourceIds: Collection<Long>): List<String> =
    BrowseSection.fixed(MediaMode.ANIME) + sourceIds.map(BrowseSection::sourceShelf)

/** Modern Browse for anime: the Discover rows as shelves, the Schedule shelf and the sources as a strip and grid. */
@Composable
fun ModernAnimeContent(padding: PaddingValues, onCustomize: () -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val graph = context.appGraph
    val viewModel = metroViewModel<DiscoverViewModel>()
    val layout by remember { graph.browseStylePreferences.layoutChanges(MediaMode.ANIME) }
        .collectAsStateWithLifecycle(graph.browseStylePreferences.layout(MediaMode.ANIME))
    val installed by graph.mediaSourceManager.installed.collectAsStateWithLifecycle()
    val sourceNames by remember(viewModel) { viewModel.state.map { it.sourceNames }.distinctUntilChanged() }
        .collectAsStateWithLifecycle(emptyMap())
    val page = remember(layout, installed, sourceNames) {
        val available = animeAvailable(sourceNames.keys)
        AnimePage(
            sections = BrowseLayoutLogic.visible(layout, available, BrowseSection.defaultOrder(MediaMode.ANIME)) {
                true
            },
            sources = animeSources(installed, layout.pinned),
            sourceNames = sourceNames,
        )
    }
    val accent = browseAccent(MediaMode.ANIME)
    val look =
        remember(layout.cardStyle, layout.coverSize, accent) { ShelfLook(layout.cardStyle, layout.coverSize, accent) }
    val actions = rememberCatalogActions()
    val listState = rememberLazyListState()
    val backdrop = remember { HeroBackdropState() }
    var language by rememberSaveable { mutableStateOf<String?>(null) }
    var menuFor by remember { mutableStateOf<CatalogMedia?>(null) }
    val search = rememberMediaSearch(MediaMode.ANIME)
    val columns = sourceGridColumns()
    val schedule = graph.modernScheduleStore
    LaunchedEffect(Unit) { schedule.load() }

    val tiles = page.sources.map { source ->
        SourceTileItem(
            id = source.id.toString(),
            name = source.entry.name,
            lang = source.entry.lang,
            caption = listOfNotNull(
                source.entry.lang.uppercase().ifBlank {
                    null
                },
                source.entry.version,
            ).joinToString(" · "),
            pinned = source.id.toString() in layout.pinned,
        )
    }
    val icon: SourceIconSlot = { tile, modifier ->
        val source = installed?.get(tile.id.toLong())
        LetterIcon(tile.name, source?.icon ?: source?.entry?.iconUrl, accent, modifier)
    }

    Box(Modifier.fillMaxSize()) {
        if (layout.hero) ModernBackdrop(backdrop, listState)
        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(
                top = padding.calculateTopPadding(),
                bottom = padding.calculateBottomPadding() + 32.dp,
            ),
            modifier = Modifier.fillMaxSize(),
        ) {
            item(key = "search", contentType = "search") {
                ModernSearchField(
                    mode = MediaMode.ANIME,
                    placeholder = stringResource(MR.strings.media_search_anime),
                    accent = accent,
                    onSearch = search,
                )
            }
            if (layout.hero) {
                item(key = "hero", contentType = "hero") {
                    AnimeHero(viewModel, actions, accent, backdrop)
                }
            }
            page.sections.forEach { id ->
                animeSection(
                    id = id,
                    page = page,
                    viewModel = viewModel,
                    look = look,
                    actions = actions,
                    tiles = tiles,
                    language = language,
                    columns = columns,
                    icon = icon,
                    onLanguage = { language = it },
                    onMenu = { menuFor = it },
                    onMore = { navigator.push(MediaExtensionsScreen()) },
                    onOpenSource = { navigator.push(MediaSourceScreen(it)) },
                )
            }
            item(key = "servers", contentType = "servers") {
                ConnectedServersSection(ServerScope.VIDEO, Modifier.padding(top = ModernMetrics.SectionSpacing))
            }
            item(key = "customize", contentType = "customize") {
                Box(Modifier.padding(top = ModernMetrics.SectionSpacing)) { CustomizeBrowseButton(accent, onCustomize) }
            }
        }
    }
    menuFor?.let { media ->
        ItemActionsDialog(
            title = media.title,
            actions = listOf(
                stringResource(MR.strings.discover_watch) to { actions.open(media) },
                stringResource(MR.strings.discover_info) to { navigator.push(CatalogInfoScreen(media)) },
                stringResource(MR.strings.discover_plan_to_watch) to { actions.addToPlan(media) },
            ),
            onDismissRequest = { menuFor = null },
        )
    }
}

private fun LazyListScope.animeSection(
    id: String,
    page: AnimePage,
    viewModel: DiscoverViewModel,
    look: ShelfLook,
    actions: CatalogActions,
    tiles: List<SourceTileItem>,
    language: String?,
    columns: Int,
    icon: SourceIconSlot,
    onLanguage: (String?) -> Unit,
    onMenu: (CatalogMedia) -> Unit,
    onMore: () -> Unit,
    onOpenSource: (Long) -> Unit,
) {
    val row = DiscoverRow.of(id)
    val sourceId = BrowseSection.sourceIdOf(id)
    when {
        id == BrowseSection.CONTINUE -> item(key = id, contentType = "continue") {
            val entries by remember(viewModel) { viewModel.state.map { it.continueWatching }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(emptyList())
            MediaContinue(entries, look)
        }
        id == BrowseSection.PINNED_SOURCES -> if (tiles.isNotEmpty()) {
            item(key = id, contentType = "strip") {
                Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                    ModernSectionHeader(stringResource(MR.strings.browse_your_sources), look.accent)
                    PinnedStrip(tiles, look.accent, icon, { onOpenSource(it.id.toLong()) }, onMore)
                }
            }
        }
        id == BrowseSection.SCHEDULE -> item(key = id, contentType = "shelf") { ScheduleShelf(look, actions, onMenu) }
        id == BrowseSection.ALL_SOURCES -> if (tiles.isNotEmpty()) {
            item(key = "$id:space") { Box(Modifier.padding(top = ModernMetrics.SectionSpacing)) }
            sourcesGrid(
                key = id,
                title = MR.strings.browse_all_sources,
                tiles = tiles.sortedBy { it.name.lowercase() },
                languages = tiles.mapNotNull { it.lang?.ifBlank { null } }.distinct().sorted(),
                selectedLanguage = language,
                columns = columns,
                accent = look.accent,
                icon = icon,
                onLanguage = onLanguage,
                onOpen = { onOpenSource(it.id.toLong()) },
            )
        }
        row == DiscoverRow.BECAUSE -> item(key = id, contentType = "because") {
            val because by remember(viewModel) { viewModel.state.map { it.because }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(emptyList())
            val links by remember(viewModel) { viewModel.state.map { it.links }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(LibraryLinks())
            Column {
                because.forEach { (seed, loadable) ->
                    CatalogShelf(
                        title = stringResource(MR.strings.discover_because_you_watched, seed.title),
                        caption = null,
                        state = loadable,
                        links = links,
                        look = look,
                        actions = actions,
                        onMenu = onMenu,
                        onRetry = { viewModel.loadBecause(seed) },
                    )
                }
            }
        }
        row == DiscoverRow.GENRES -> item(key = id, contentType = "genres") {
            val navigator = LocalNavigator.currentOrThrow
            Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                ModernSectionHeader(stringResource(MR.strings.discover_row_genres), look.accent)
                GenreCapsules(AniListQueries.GENRES) { genre ->
                    navigator.push(
                        DiscoverGridScreen(genre, viewModel.queryFor(DiscoverRow.POPULAR).copy(genre = genre)),
                    )
                }
            }
        }
        row != null -> item(key = id, contentType = "shelf") {
            val navigator = LocalNavigator.currentOrThrow
            val state by remember(viewModel, row) {
                viewModel.state.map { it.rows[row] ?: Loadable.Loading }.distinctUntilChanged()
            }.collectAsStateWithLifecycle(Loadable.Loading)
            val links by remember(viewModel) { viewModel.state.map { it.links }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(LibraryLinks())
            val title = rowTitle(row)
            val season by remember(viewModel) { viewModel.state.map { it.season }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(viewModel.state.value.season)
            CatalogShelf(
                title = title,
                caption = if (row == DiscoverRow.SEASON) seasonLabel(season.first, season.second) else null,
                state = state,
                links = links,
                look = look,
                actions = actions,
                onMenu = onMenu,
                onRetry = { viewModel.loadRow(row) },
                onSeeAll = { navigator.push(DiscoverGridScreen(title, viewModel.queryFor(row))) },
            )
        }
        sourceId != null -> item(key = id, contentType = "shelf") {
            AnimeSourceShelf(sourceId, page.sourceNames[sourceId].orEmpty(), viewModel, look)
        }
    }
}

@Composable
private fun rowTitle(row: DiscoverRow): String {
    // rowTitles needs a state only for source rows; fixed titles come from an empty one.
    val titles = rowTitles(DiscoverViewModel.State())
    return titles[row.id].orEmpty()
}

@Composable
private fun CatalogShelf(
    title: String,
    caption: String?,
    state: Loadable<List<CatalogMedia>>,
    links: LibraryLinks,
    look: ShelfLook,
    actions: CatalogActions,
    onMenu: (CatalogMedia) -> Unit,
    onRetry: () -> Unit,
    onSeeAll: (() -> Unit)? = null,
) {
    if (state is Loadable.Ready && state.value.isEmpty()) return
    val items = remember(state, links) {
        when (state) {
            is Loadable.Ready -> Loadable.Ready(state.value.map { it.toShelfItem(links) })
            is Loadable.Failed -> state
            Loadable.Loading -> Loadable.Loading
        }
    }
    val byId = remember(state) { (state as? Loadable.Ready)?.value.orEmpty().associateBy { it.id.toString() } }
    Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
        ModernSectionHeader(
            title,
            look.accent,
            caption = caption,
            onSeeAll = onSeeAll.takeIf {
                state is Loadable.Ready
            },
        )
        ShelfRow(
            state = items,
            look = look,
            title = title,
            onRetry = onRetry,
            onOpen = { item -> byId[item.id]?.let(actions.open) },
            onLongClick = { item -> byId[item.id]?.let(onMenu) },
        )
    }
}

private fun CatalogMedia.toShelfItem(links: LibraryLinks) = ShelfItem(
    id = id.toString(),
    title = title,
    subtitle = catalogSubtitle(this),
    cover = cover,
    art = banner,
    inLibrary = id in links.inLibrary,
)

@Composable
private fun AnimeSourceShelf(sourceId: Long, name: String, viewModel: DiscoverViewModel, look: ShelfLook) {
    val navigator = LocalNavigator.currentOrThrow
    val state by remember(viewModel, sourceId) {
        viewModel.state.map { it.sources[sourceId] }.distinctUntilChanged()
    }.collectAsStateWithLifecycle(null)
    val loadable = state ?: return
    val latest = (loadable as? Loadable.Ready)?.value
    if (latest != null && latest.home.items.isEmpty()) return
    val items = remember(loadable) {
        when (loadable) {
            is Loadable.Ready -> Loadable.Ready(
                loadable.value.home.items.map { ShelfItem(it.url, it.title, itemSubtitle(it), it.cover) },
            )
            is Loadable.Failed -> loadable
            Loadable.Loading -> Loadable.Loading
        }
    }
    Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
        ModernSectionHeader(
            title = name,
            accent = look.accent,
            caption = latest?.home?.title,
            onSeeAll = latest?.rowId?.let { rowId ->
                { navigator.push(MediaRowScreen(sourceId, rowId, latest.home.title)) }
            },
        )
        ShelfRow(
            state = items,
            look = look,
            title = name,
            onRetry = { viewModel.loadSource(sourceId) },
            onOpen = { navigator.push(MediaDetailScreen(sourceId, it.id, it.title, it.cover as? String)) },
        )
    }
}

/** Anime's Schedule: what airs today, then the rest of the week, with a time badge on each cover. */
@Composable
private fun ScheduleShelf(look: ShelfLook, actions: CatalogActions, onMenu: (CatalogMedia) -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val store = LocalContext.current.appGraph.modernScheduleStore
    val state by store.state.collectAsStateWithLifecycle()
    val locale = LocalConfiguration.current.locales[0]
    val slots = remember(state, locale) {
        (state as? Loadable.Ready)?.value?.let {
            BrowseScheduleLogic.slots(it, System.currentTimeMillis(), ZoneId.systemDefault(), locale)
        }
    }
    val context = LocalContext.current
    val items = remember(state, slots) {
        when (val current = state) {
            is Loadable.Ready -> Loadable.Ready(
                slots.orEmpty().map { slot ->
                    ShelfItem(
                        id = slot.entry.id.toString(),
                        title = slot.entry.media.title,
                        subtitle = context.stringResource(MR.strings.browse_episode, slot.entry.episode),
                        cover = slot.entry.media.cover,
                        art = slot.entry.media.banner,
                        badge = slot.badge,
                    )
                },
            )
            is Loadable.Failed -> current
            Loadable.Loading -> Loadable.Loading
        }
    }
    val title = stringResource(MR.strings.schedule_title)
    val media = { item: ShelfItem -> slots?.firstOrNull { it.entry.id.toString() == item.id }?.entry?.media }
    Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
        ModernSectionHeader(
            title = title,
            accent = look.accent,
            caption = stringResource(MR.strings.browse_schedule_caption),
            onSeeAll = { navigator.push(ScheduleScreen()) },
        )
        ShelfRow(
            state = items,
            look = look,
            title = title,
            onRetry = { store.load(force = true) },
            onOpen = { item -> media(item)?.let(actions.open) },
            onLongClick = { item -> media(item)?.let(onMenu) },
            emptyText = stringResource(MR.strings.browse_schedule_empty),
        )
    }
}

/** Continue watching on a media page: the library's resume cards. */
@Composable
fun MediaContinue(entries: List<MediaLibraryEntry>, look: ShelfLook) {
    if (entries.isEmpty()) return
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    ContinueWatchingRow(
        entries = entries,
        onPlay = { entry ->
            scope.launch {
                runCatching { context.appGraph.mediaPlaybackLauncher.pressPlay(context, entry.media, entry.resume?.id) }
                    .onFailure { navigator.push(MediaDetailScreen(entry.media.sourceId, entry.media.url)) }
            }
        },
        onOpen = { navigator.push(MediaDetailScreen(it.media.sourceId, it.media.url, it.media.title)) },
        header = {
            Box(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                ModernSectionHeader(stringResource(MR.strings.media_continue_watching), look.accent)
            }
        },
        horizontalPadding = ModernMetrics.Gutter,
    )
}

/** AniList trending with a banner: Watch (through the matcher) and Plan to watch. */
@Composable
private fun AnimeHero(
    viewModel: DiscoverViewModel,
    actions: CatalogActions,
    accent: Color,
    backdrop: HeroBackdropState,
) {
    val navigator = LocalNavigator.currentOrThrow
    val featured by remember(viewModel) { viewModel.state.map { it.featured }.distinctUntilChanged() }
        .collectAsStateWithLifecycle(Loadable.Loading)
    val eyebrow = stringResource(MR.strings.discover_row_trending)
    val watch = HeroAction(stringResource(MR.strings.discover_watch), MaterialSymbols.RoundedFilled.PlayArrow)
    val plan = HeroAction(stringResource(MR.strings.discover_plan_to_watch), MaterialSymbols.Rounded.Add)
    when (val current = featured) {
        Loadable.Loading -> Box(Modifier.padding(top = 16.dp)) { ModernHeroSkeleton() }
        is Loadable.Failed -> Unit
        is Loadable.Ready -> {
            val byId = remember(current) { current.value.associateBy { it.id.toString() } }
            val entries = remember(current, eyebrow) {
                current.value.map { media ->
                    HeroEntry(
                        id = media.id.toString(),
                        eyebrow = eyebrow,
                        title = media.title,
                        subtitle = listOfNotNull(
                            media.genres.take(2).joinToString(" · ").ifBlank { null },
                            media.startYear?.toString(),
                        ).joinToString(" · ").ifBlank { null },
                        art = media.banner ?: media.cover,
                        primary = watch,
                        secondary = plan,
                    )
                }
            }
            Box(Modifier.padding(top = 16.dp)) {
                ModernHero(
                    entries = entries,
                    accent = accent,
                    backdrop = backdrop,
                    onOpen = { entry -> byId[entry.id]?.let { navigator.push(CatalogInfoScreen(it)) } },
                    onPrimary = { entry -> byId[entry.id]?.let(actions.open) },
                    onSecondary = { entry -> byId[entry.id]?.let(actions.addToPlan) },
                )
            }
        }
    }
}
