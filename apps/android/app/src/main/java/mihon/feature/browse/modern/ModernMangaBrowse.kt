package mihon.feature.browse.modern

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.browse.components.SourceIcon
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.AppBarActions
import eu.kanade.presentation.components.AppBarTitle
import eu.kanade.presentation.components.SearchToolbar
import eu.kanade.presentation.components.TabContent
import eu.kanade.presentation.components.tabRootScrollBehavior
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.ui.browse.extension.ExtensionsViewModel
import eu.kanade.tachiyomi.ui.browse.extension.extensionsTab
import eu.kanade.tachiyomi.ui.browse.migration.sources.migrateSourceTab
import eu.kanade.tachiyomi.ui.browse.source.browse.BrowseSourceScreen
import eu.kanade.tachiyomi.ui.browse.source.globalsearch.GlobalSearchScreen
import eu.kanade.tachiyomi.ui.manga.MangaScreen
import eu.kanade.tachiyomi.ui.reader.ReaderActivity
import kotlinx.coroutines.flow.MutableStateFlow
import mihon.feature.media.discover.Loadable
import mihon.feature.media.servers.ConnectedServersSection
import mihon.feature.media.servers.ServerScope
import mihon.feature.media.ui.MediaMode
import mihon.feature.sourcehealth.SourceHealthScreen
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.Info
import mihon.icons.materialsymbols.roundedfilled.Extension
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.domain.source.interactor.GetRemoteManga
import tachiyomi.domain.source.model.Source
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.PullRefresh
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource

/**
 * Modern Browse for manga: search, the featured carousel, then Continue reading, the pinned strip, a shelf per chosen
 * source and every source in a grid, in the user's order. Migration and Source health move to the "…" menu.
 */
@Composable
fun ModernMangaBrowse() {
    val navigator = LocalNavigator.currentOrThrow
    var picking by rememberSaveable { mutableStateOf(false) }
    var customizing by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        topBarScrollBehavior = tabRootScrollBehavior(),
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.browse),
                largeTitle = true,
                scrollBehavior = scrollBehavior,
                actions = {
                    AppBarActions(
                        listOf(
                            AppBar.Action(
                                title = stringResource(MR.strings.label_extensions),
                                icon = MaterialSymbols.RoundedFilled.Extension,
                                onClick = { navigator.push(ModernManageScreen(0)) },
                            ),
                        ) + browseOptions(onStyle = { picking = true }, onCustomize = { customizing = true }) + listOf(
                            AppBar.OverflowAction(
                                title = stringResource(MR.strings.label_migration),
                                onClick = { navigator.push(ModernManageScreen(1)) },
                            ),
                            AppBar.OverflowAction(
                                title = stringResource(MR.strings.source_health),
                                onClick = { navigator.push(SourceHealthScreen()) },
                            ),
                        ),
                    )
                },
            )
        },
    ) { padding ->
        ModernMangaContent(padding, onCustomize = { customizing = true })
    }
    if (picking) BrowseStyleDialog(onDismissRequest = { picking = false })
    if (customizing) CustomizeBrowseSheet(MediaMode.MANGA, onDismissRequest = { customizing = false })
}

@Composable
private fun ModernMangaContent(padding: PaddingValues, onCustomize: () -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val viewModel = metroViewModel<ModernMangaViewModel>()
    val page by viewModel.page.collectAsStateWithLifecycle()
    val language by viewModel.selectedLanguage.collectAsStateWithLifecycle()
    val accent = browseAccent(MediaMode.MANGA)
    val look = remember(page.layout.cardStyle, page.layout.coverSize, accent) {
        ShelfLook(page.layout.cardStyle, page.layout.coverSize, accent)
    }
    val listState = rememberLazyListState()
    val backdrop = remember { HeroBackdropState() }
    val columns = sourceGridColumns()
    val icon: SourceIconSlot = { tile, modifier ->
        page.sources[tile.id.toLong()]?.let { SourceIcon(it, modifier) }
    }
    val openSource: (Long, Boolean) -> Unit = { id, latest ->
        navigator.push(
            BrowseSourceScreen(id, if (latest) GetRemoteManga.QUERY_LATEST else GetRemoteManga.QUERY_POPULAR),
        )
    }
    var refreshing by remember { mutableStateOf(false) }
    LaunchedEffect(refreshing) {
        if (refreshing) {
            viewModel.refresh()
            refreshing = false
        }
    }

    Box(Modifier.fillMaxSize()) {
        if (page.layout.hero) ModernBackdrop(backdrop, listState)
        PullRefresh(
            refreshing = refreshing,
            enabled = true,
            onRefresh = { refreshing = true },
            indicatorPadding = PaddingValues(top = padding.calculateTopPadding()),
        ) {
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
                        mode = MediaMode.MANGA,
                        placeholder = stringResource(MR.strings.search_all_sources_hint),
                        accent = accent,
                        onSearch = { navigator.push(GlobalSearchScreen(it)) },
                    )
                }
                if (page.layout.hero) {
                    item(key = "hero", contentType = "hero") {
                        MangaHero(viewModel, page, accent, backdrop, Modifier.padding(top = 16.dp))
                    }
                }
                if (!page.loaded) return@LazyColumn
                page.sections.forEach { id ->
                    mangaSection(
                        id = id,
                        page = page,
                        viewModel = viewModel,
                        look = look,
                        language = language,
                        columns = columns,
                        icon = icon,
                        openSource = openSource,
                        onCustomize = onCustomize,
                    )
                }
                item(key = "servers", contentType = "servers") {
                    ConnectedServersSection(ServerScope.MANGA, Modifier.padding(top = ModernMetrics.SectionSpacing))
                }
                item(key = "customize", contentType = "customize") {
                    Box(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                        CustomizeBrowseButton(accent, onCustomize)
                    }
                }
            }
        }
    }
}

private fun LazyListScope.mangaSection(
    id: String,
    page: MangaPage,
    viewModel: ModernMangaViewModel,
    look: ShelfLook,
    language: String?,
    columns: Int,
    icon: SourceIconSlot,
    openSource: (Long, Boolean) -> Unit,
    onCustomize: () -> Unit,
) {
    val sourceId = BrowseSection.sourceIdOf(id)
    when {
        id == BrowseSection.CONTINUE -> item(key = id, contentType = "continue") {
            MangaContinue(viewModel, look)
        }
        id == BrowseSection.PINNED_SOURCES -> item(key = id, contentType = "strip") {
            val navigator = LocalNavigator.currentOrThrow
            Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                ModernSectionHeader(stringResource(MR.strings.browse_pinned_sources), look.accent)
                PinnedStrip(
                    tiles = page.strip,
                    accent = look.accent,
                    icon = icon,
                    onOpen = { openSource(it.id.toLong(), false) },
                    onMore = { navigator.push(ModernManageScreen(0)) },
                )
            }
        }
        id == BrowseSection.ALL_SOURCES -> {
            item(key = "$id:space") { Box(Modifier.padding(top = ModernMetrics.SectionSpacing)) }
            sourcesGrid(
                key = id,
                title = MR.strings.browse_all_sources,
                tiles = page.grid,
                languages = page.languages,
                selectedLanguage = language,
                columns = columns,
                accent = look.accent,
                icon = icon,
                onLanguage = viewModel::selectLanguage,
                onOpen = { openSource(it.id.toLong(), false) },
                onLongClick = { viewModel.togglePin(it.id.toLong()) },
            )
        }
        sourceId != null -> page.sources[sourceId]?.let { source ->
            item(key = id, contentType = "shelf") {
                MangaSourceShelf(source, page.latest(sourceId), viewModel, look, openSource, onCustomize)
            }
        }
    }
}

@Composable
private fun MangaContinue(viewModel: ModernMangaViewModel, look: ShelfLook) {
    val entries by viewModel.continueReading.collectAsStateWithLifecycle()
    if (entries.isEmpty()) return
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val smaller = remember(look) { look.copy(size = look.size.smaller()) }
    val items = remember(entries) { entries.map { it.item } }
    Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
        ModernSectionHeader(stringResource(MR.strings.library_section_continue), look.accent)
        ShelfItems(
            items = items,
            look = smaller,
            onOpen = { item ->
                entries.firstOrNull { it.item.id == item.id }?.let {
                    context.startActivity(ReaderActivity.newIntent(context, it.mangaId, it.chapterId))
                }
            },
            onLongClick = { navigator.push(MangaScreen(it.id.toLong())) },
        )
    }
}

@Composable
private fun MangaSourceShelf(
    source: Source,
    latest: Boolean,
    viewModel: ModernMangaViewModel,
    look: ShelfLook,
    openSource: (Long, Boolean) -> Unit,
    onCustomize: () -> Unit,
) {
    val navigator = LocalNavigator.currentOrThrow
    val store = viewModel.shelves
    val state by remember(source.id, latest) { store.shelf(source.id, latest) }.collectAsStateWithLifecycle()
    // Composed means scrolled into view: only then does the shelf load.
    LaunchedEffect(source.id, latest) { store.load(source.id, latest) }
    if (state is Loadable.Ready && (state as Loadable.Ready).value.isEmpty()) return
    val listing = stringResource(if (latest) MR.strings.latest else MR.strings.popular)
    val title = source.name
    Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
        ModernSectionHeader(
            title = title,
            accent = look.accent,
            caption = stringResource(MR.strings.browse_shelf_caption, listing, languageName(source.lang)),
            icon = { SourceIcon(source, Modifier.fillMaxSize()) },
            menu = { dismiss ->
                ShelfMenuItem(
                    stringResource(if (latest) MR.strings.browse_show_popular else MR.strings.browse_show_latest),
                ) {
                    dismiss()
                    viewModel.toggleLatest(source.id)
                }
                ShelfMenuItem(stringResource(MR.strings.browse_hide_shelf)) {
                    dismiss()
                    viewModel.setVisible(BrowseSection.sourceShelf(source.id), false)
                }
                ShelfMenuItem(stringResource(MR.strings.browse_customize_ellipsis)) {
                    dismiss()
                    onCustomize()
                }
            },
            onSeeAll = { openSource(source.id, latest) },
        )
        ShelfRow(
            state = state,
            look = look,
            title = title,
            onRetry = { store.load(source.id, latest, force = true) },
            onOpen = { navigator.push(MangaScreen(it.id.toLong(), fromSource = true)) },
            onLongClick = { viewModel.toggleLibrary(it.id.toLong()) },
        )
    }
}

/**
 * Jump back in (the title read last) when there is reading history, then the first visible shelf's first six
 * titles with covers. The shelf loads with the page.
 */
@Composable
private fun MangaHero(
    viewModel: ModernMangaViewModel,
    page: MangaPage,
    accent: Color,
    backdrop: HeroBackdropState,
    modifier: Modifier = Modifier,
) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val continueReading by viewModel.continueReading.collectAsStateWithLifecycle()
    val firstShelf = page.sections.firstNotNullOfOrNull(BrowseSection::sourceIdOf)?.let(page.sources::get)
    val latest = firstShelf?.let { page.latest(it.id) } ?: false
    val shelfState by remember(firstShelf?.id, latest) {
        firstShelf?.let { viewModel.shelves.shelf(it.id, latest) } ?: MutableStateFlow(Loadable.Ready(emptyList()))
    }.collectAsStateWithLifecycle()
    LaunchedEffect(firstShelf?.id, latest) { firstShelf?.let { viewModel.shelves.load(it.id, latest) } }

    val jump = continueReading.firstOrNull()
    val jumpText = stringResource(MR.strings.browse_jump_back_in)
    val continueText = stringResource(MR.strings.browse_continue)
    val infoText = stringResource(MR.strings.discover_info)
    val readText = stringResource(MR.strings.browse_read)
    val addText = stringResource(MR.strings.browse_add_to_library)
    val removeText = stringResource(MR.strings.browse_remove_from_library)
    val popularOn = firstShelf?.let { stringResource(MR.strings.browse_popular_on, it.name) }.orEmpty()
    val picks = (shelfState as? Loadable.Ready)?.value.orEmpty().filter { it.cover != null }.take(HERO_PICKS)
    val entries = remember(jump, picks, popularOn) {
        listOfNotNull(
            jump?.let {
                HeroEntry(
                    id = "jump:${it.mangaId}",
                    eyebrow = jumpText,
                    title = it.item.title,
                    subtitle = it.chapterName.ifBlank { null },
                    cover = it.item.cover,
                    progress = it.item.progress,
                    primary = HeroAction(continueText, MaterialSymbols.RoundedFilled.PlayArrow),
                    secondary = HeroAction(infoText, MaterialSymbols.Rounded.Info),
                )
            },
        ) + picks.map { item ->
            HeroEntry(
                id = item.id,
                eyebrow = popularOn,
                title = item.title,
                subtitle = item.subtitle,
                cover = item.cover,
                primary = HeroAction(readText, MaterialSymbols.RoundedFilled.PlayArrow),
                secondary = if (item.inLibrary) {
                    HeroAction(removeText, MaterialSymbols.Rounded.Check)
                } else {
                    HeroAction(addText, MaterialSymbols.Rounded.Add)
                },
            )
        }
    }
    if (entries.isEmpty()) {
        if (shelfState is Loadable.Loading && firstShelf != null) Box(modifier) { ModernHeroSkeleton() }
        return
    }
    val openDetails: (HeroEntry) -> Unit = { entry ->
        val mangaId = if (entry.id.startsWith("jump:")) entry.id.removePrefix("jump:") else entry.id
        navigator.push(MangaScreen(mangaId.toLong(), fromSource = !entry.id.startsWith("jump:")))
    }
    Box(modifier) {
        ModernHero(
            entries = entries,
            accent = accent,
            backdrop = backdrop,
            onOpen = openDetails,
            onPrimary = { entry ->
                if (entry.id.startsWith("jump:") && jump != null) {
                    context.startActivity(ReaderActivity.newIntent(context, jump.mangaId, jump.chapterId))
                } else {
                    openDetails(entry)
                }
            },
            onSecondary = { entry ->
                if (entry.id.startsWith("jump:")) openDetails(entry) else viewModel.toggleLibrary(entry.id.toLong())
            },
        )
    }
}

private const val HERO_PICKS = 6

/** Extensions and Migrate, which Modern takes off the Browse tab, on a page of their own. */
class ModernManageScreen(private val initialPage: Int) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val extensionsViewModel = metroViewModel<ExtensionsViewModel>()
        val query by extensionsViewModel.searchQuery.collectAsStateWithLifecycle()
        val tabs: List<TabContent> = listOf(extensionsTab(extensionsViewModel), migrateSourceTab())
        var page by rememberSaveable { mutableStateOf(initialPage.coerceIn(0, 1)) }
        val snackbar = remember { SnackbarHostState() }
        val tab = tabs[page]
        Scaffold(
            topBar = { scrollBehavior ->
                SearchToolbar(
                    titleContent = {
                        AppBarTitle(stringResource(tab.titleRes))
                    },
                    searchEnabled = tab.searchEnabled,
                    searchQuery = if (tab.searchEnabled) query else null,
                    onChangeSearchQuery = extensionsViewModel::search,
                    navigateUp = navigator::pop,
                    actions = { AppBarActions(tab.actions) },
                    scrollBehavior = scrollBehavior,
                    bottomContent = {
                        SegmentedPicker(
                            options = tabs.map { stringResource(it.titleRes) },
                            selectedIndex = page,
                            onSelect = { page = it },
                            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 8.dp),
                        )
                    },
                )
            },
            snackbarHost = { SnackbarHost(snackbar) },
        ) { padding ->
            Box(Modifier.padding(top = padding.calculateTopPadding())) {
                tab.content(PaddingValues(bottom = padding.calculateBottomPadding()), snackbar)
            }
        }
    }
}
