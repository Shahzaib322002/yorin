package mihon.feature.browse.modern

import android.widget.Toast
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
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
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.discover.Loadable
import mihon.feature.media.servers.ConnectedServersSection
import mihon.feature.media.servers.ServerScope
import mihon.feature.media.stremio.InstalledAddon
import mihon.feature.media.stremio.StremioMetaPreview
import mihon.feature.media.stremio.TvCatalogRow
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.TvRow
import mihon.feature.media.stremio.ui.StremioAddonScreen
import mihon.feature.media.stremio.ui.StremioCatalogScreen
import mihon.feature.media.stremio.ui.TvDiscoverViewModel
import mihon.feature.media.stremio.ui.posterFacts
import mihon.feature.media.stremio.ui.tvRowTitles
import mihon.feature.media.stremio.ui.typeLabel
import mihon.feature.media.tracking.tv.ui.TvRecommendedForYou
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import mihon.feature.media.ui.extensions.SourcesSection
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import shiori.domain.media.model.MediaSources
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** The Movies & TV sections there are: the fixed ones plus every add-on catalog row at the shelves slot. */
fun tvAvailable(catalogRows: List<TvCatalogRow>): List<String> =
    BrowseSection.fixed(MediaMode.MOVIES_TV) + catalogRows.map { it.id }

/** The add-ons of the strip and grid: enabled ones, Modern's pins first. */
fun tvAddons(addons: List<InstalledAddon>?, pinned: List<String>): List<InstalledAddon> = addons.orEmpty()
    .filter { it.enabled }
    .sortedWith(compareBy({ pinned.indexOf(it.key).let { i -> if (i < 0) Int.MAX_VALUE else i } }, { it.position }))

/** Modern Browse for Movies & TV: Cinemeta's top rated as the hero, add-on catalogs as shelves, add-ons as sources. */
@Composable
fun ModernTvContent(padding: PaddingValues, onCustomize: () -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val graph = LocalContext.current.appGraph
    val viewModel = metroViewModel<TvDiscoverViewModel>()
    val preferences = graph.browseStylePreferences
    val layout by remember { preferences.layoutChanges(MediaMode.MOVIES_TV) }
        .collectAsStateWithLifecycle(preferences.layout(MediaMode.MOVIES_TV))
    val catalogRows by remember(viewModel) { viewModel.state.map { it.catalogRows }.distinctUntilChanged() }
        .collectAsStateWithLifecycle(emptyList())
    val addons by graph.stremioAddonManager.addons.collectAsStateWithLifecycle()
    val sections = remember(layout, catalogRows) {
        BrowseLayoutLogic.visible(
            layout,
            tvAvailable(catalogRows),
            BrowseSection.defaultOrder(MediaMode.MOVIES_TV),
        ) { true }
    }
    val accent = browseAccent(MediaMode.MOVIES_TV)
    val look =
        remember(layout.cardStyle, layout.coverSize, accent) { ShelfLook(layout.cardStyle, layout.coverSize, accent) }
    val listState = rememberLazyListState()
    val backdrop = remember { HeroBackdropState() }
    var language by rememberSaveable { mutableStateOf<String?>(null) }
    val columns = sourceGridColumns()
    val search = rememberMediaSearch(MediaMode.MOVIES_TV)
    val shown = tvAddons(addons, layout.pinned)
    val tiles = shown.map { addon ->
        SourceTileItem(
            id = addon.key,
            name = addon.name,
            lang = null,
            caption = addon.manifest.types.joinToString(" · ") { it.replaceFirstChar(Char::titlecase) },
            pinned = addon.key in layout.pinned,
        )
    }
    val logos = shown.associate { it.key to it.manifest.logo }
    val icon: SourceIconSlot = { tile, modifier ->
        LetterIcon(tile.name, logos[tile.id], accent, modifier)
    }
    val titles = tvRowTitles(TvDiscoverViewModel.State(catalogRows = catalogRows))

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
                    mode = MediaMode.MOVIES_TV,
                    placeholder = stringResource(MR.strings.stremio_search_placeholder),
                    accent = accent,
                    onSearch = search,
                )
            }
            if (layout.hero) item(key = "hero", contentType = "hero") { TvHero(viewModel, accent, backdrop) }
            sections.forEach { id ->
                tvSection(
                    id = id,
                    viewModel = viewModel,
                    catalogRows = catalogRows,
                    titles = titles,
                    look = look,
                    tiles = tiles,
                    language = language,
                    columns = columns,
                    icon = icon,
                    onLanguage = { language = it },
                    onOpenAddon = { navigator.push(StremioAddonScreen(it)) },
                    onMore = { navigator.push(MediaExtensionsScreen(SourcesSection.ADDONS)) },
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
}

private fun LazyListScope.tvSection(
    id: String,
    viewModel: TvDiscoverViewModel,
    catalogRows: List<TvCatalogRow>,
    titles: Map<String, String>,
    look: ShelfLook,
    tiles: List<SourceTileItem>,
    language: String?,
    columns: Int,
    icon: SourceIconSlot,
    onLanguage: (String?) -> Unit,
    onOpenAddon: (String) -> Unit,
    onMore: () -> Unit,
) {
    when (id) {
        BrowseSection.CONTINUE -> item(key = id, contentType = "continue") {
            val entries by remember(viewModel) { viewModel.state.map { it.continueWatching }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(emptyList())
            MediaContinue(entries, look)
        }
        BrowseSection.PINNED_SOURCES -> if (tiles.isNotEmpty()) {
            item(key = id, contentType = "strip") {
                Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                    ModernSectionHeader(stringResource(MR.strings.browse_your_addons), look.accent)
                    PinnedStrip(tiles, look.accent, icon, { onOpenAddon(it.id) }, onMore)
                }
            }
        }
        TvDiscoverRows.RECOMMENDED -> item(key = id, contentType = "recommended") {
            Box(Modifier.padding(top = 12.dp)) { TvRecommendedForYou() }
        }
        TvDiscoverRows.GENRES -> item(key = id, contentType = "genres") {
            val navigator = LocalNavigator.currentOrThrow
            val genres by remember(viewModel) { viewModel.state.map { it.genres }.distinctUntilChanged() }
                .collectAsStateWithLifecycle(emptyList())
            if (genres.isEmpty()) return@item
            Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
                ModernSectionHeader(stringResource(MR.strings.discover_row_genres), look.accent)
                GenreCapsules(genres) { genre ->
                    val row = catalogRows.firstOrNull { it.id == TvRow.POPULAR_MOVIES.id }
                        ?: catalogRows.firstOrNull { genre in it.catalog.genres }
                        ?: return@GenreCapsules
                    navigator.push(StremioCatalogScreen(row.addon.key, row.catalog.key, genre, genre))
                }
            }
        }
        BrowseSection.ALL_SOURCES -> if (tiles.isNotEmpty()) {
            item(key = "$id:space") { Box(Modifier.padding(top = ModernMetrics.SectionSpacing)) }
            sourcesGrid(
                key = id,
                title = MR.strings.browse_all_addons,
                tiles = tiles,
                languages = emptyList(),
                selectedLanguage = language,
                columns = columns,
                accent = look.accent,
                icon = icon,
                onLanguage = onLanguage,
                onOpen = { onOpenAddon(it.id) },
            )
        }
        else -> catalogRows.firstOrNull { it.id == id }?.let { row ->
            item(key = id, contentType = "shelf") {
                CatalogRowShelf(row, titles[id].orEmpty(), viewModel, look)
            }
        }
    }
}

@Composable
private fun CatalogRowShelf(row: TvCatalogRow, title: String, viewModel: TvDiscoverViewModel, look: ShelfLook) {
    val navigator = LocalNavigator.currentOrThrow
    val state by remember(viewModel, row.id) {
        viewModel.state.map { it.items[row.id] ?: Loadable.Loading }.distinctUntilChanged()
    }.collectAsStateWithLifecycle(Loadable.Loading)
    val year by remember(viewModel) { viewModel.state.map { it.year }.distinctUntilChanged() }
        .collectAsStateWithLifecycle(viewModel.state.value.year)
    if (state is Loadable.Ready && (state as Loadable.Ready).value.isEmpty()) return
    val items = remember(state) {
        when (val current = state) {
            is Loadable.Ready -> Loadable.Ready(current.value.map(::shelfItem))
            is Loadable.Failed -> current
            Loadable.Loading -> Loadable.Loading
        }
    }
    val byId = remember(state) { (state as? Loadable.Ready)?.value.orEmpty().associateBy { it.type + it.id } }
    val caption = when {
        row.fixed?.thisYear == true -> year.toString()
        row.fixed != null -> null
        else -> listOf(typeLabel(row.catalog.type), row.addon.name).joinToString(" · ")
    }
    Column(Modifier.padding(top = ModernMetrics.SectionSpacing)) {
        ModernSectionHeader(
            title = title,
            accent = look.accent,
            caption = caption,
            onSeeAll = {
                navigator.push(
                    StremioCatalogScreen(
                        addonKey = row.addon.key,
                        catalogKey = row.catalog.key,
                        title = title,
                        genre = row.extra.firstOrNull { it.first == "genre" }?.second,
                    ),
                )
            }.takeIf { state is Loadable.Ready },
        )
        ShelfRow(
            state = items,
            look = look,
            title = title,
            onRetry = { viewModel.retry(row.id) },
            onOpen = { item -> byId[item.id]?.let { navigator.push(openTitle(it)) } },
        )
    }
}

private fun shelfItem(item: StremioMetaPreview) = ShelfItem(
    id = item.type + item.id,
    title = item.name,
    subtitle = posterFacts(item),
    cover = item.poster,
    art = item.background,
)

private fun openTitle(item: StremioMetaPreview) =
    MediaDetailScreen(MediaSources.STREMIO_ID, item.ref.url, item.name, item.poster)

/** Cinemeta's top rated with a background: Watch opens the page, + adds it to the library. */
@Composable
private fun TvHero(viewModel: TvDiscoverViewModel, accent: Color, backdrop: HeroBackdropState) {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val featured by remember(viewModel) { viewModel.state.map { it.featured }.distinctUntilChanged() }
        .collectAsStateWithLifecycle(Loadable.Loading)
    val eyebrow = stringResource(MR.strings.tv_row_top_movies)
    val watch = HeroAction(stringResource(MR.strings.discover_watch), MaterialSymbols.RoundedFilled.PlayArrow)
    val add = HeroAction(stringResource(MR.strings.browse_add_to_library), MaterialSymbols.Rounded.Add)
    val addedText = stringResource(MR.strings.stremio_added_to_library)
    val failedText = stringResource(MR.strings.stremio_add_failed)
    when (val current = featured) {
        Loadable.Loading -> Box(Modifier.padding(top = 16.dp)) { ModernHeroSkeleton() }
        is Loadable.Failed -> Unit
        is Loadable.Ready -> {
            val byId = remember(current) { current.value.associateBy { it.type + it.id } }
            val entries = remember(current, eyebrow) {
                current.value.map { item ->
                    HeroEntry(
                        id = item.type + item.id,
                        eyebrow = eyebrow,
                        title = item.name,
                        subtitle = posterFacts(item, genres = true).ifBlank { null },
                        art = item.background,
                        primary = watch,
                        secondary = add,
                    )
                }
            }
            Box(Modifier.padding(top = 16.dp)) {
                ModernHero(
                    entries = entries,
                    accent = accent,
                    backdrop = backdrop,
                    onOpen = { entry -> byId[entry.id]?.let { navigator.push(openTitle(it)) } },
                    onPrimary = { entry -> byId[entry.id]?.let { navigator.push(openTitle(it)) } },
                    onSecondary = { entry ->
                        val item = byId[entry.id] ?: return@ModernHero
                        scope.launch {
                            val added = viewModel.addToLibrary(item)
                            Toast.makeText(context, if (added) addedText else failedText, Toast.LENGTH_SHORT).show()
                            if (added) viewModel.loadContinueWatching()
                        }
                    },
                )
            }
        }
    }
}
