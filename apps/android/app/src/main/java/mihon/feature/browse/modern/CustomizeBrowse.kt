package mihon.feature.browse.modern

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import mihon.app.di.appGraph
import mihon.feature.media.discover.CatalogMatcher
import mihon.feature.media.discover.DiscoverViewModel
import mihon.feature.media.discover.ui.rowTitles
import mihon.feature.media.stremio.TvDiscoverRows
import mihon.feature.media.stremio.ui.TvDiscoverViewModel
import mihon.feature.media.stremio.ui.tvRowTitles
import mihon.feature.media.stremio.ui.typeLabel
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.MediaModes
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.DragHandle
import mihon.icons.materialsymbols.rounded.Keep
import mihon.icons.materialsymbols.roundedfilled.ViewCompact
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.GroupedSeparator
import tachiyomi.presentation.core.theme.card
import tachiyomi.presentation.core.theme.groupedRow
import tachiyomi.presentation.core.util.collectAsState
import java.time.LocalDate
import mihon.icons.materialsymbols.roundedfilled.Keep as KeepFilled

/** What Customize lists for a mode: its sections in order, which are on, and the sources it can pin. */
@Immutable
data class CustomizeModel(
    /** Sections in the user's order, as Customize lists them (manga leaves out source shelves that are off). */
    val sections: List<String> = emptyList(),
    val shown: Set<String> = emptySet(),
    val titles: Map<String, String> = emptyMap(),
    /** Manga: every source, with its shelf on or off. Media: the sources or add-ons Modern can pin. */
    val sources: List<SourceTileItem> = emptyList(),
)

/** Customize Browse as a sheet over Browse. */
@Composable
fun CustomizeBrowseSheet(mode: MediaMode, onDismissRequest: () -> Unit) {
    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.padding(top = 12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    stringResource(MR.strings.browse_customize),
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.browse_done)) }
            }
            CustomizeBrowseContent(mode, Modifier.heightIn(max = 640.dp))
        }
    }
}

/** Settings › Browse › Customize Browse, with a mode segment while media is on. */
class CustomizeBrowseScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val media = LocalContext.current.appGraph.mediaPreferences
        val enabled by media.enabled.collectAsState()
        val hidden by media.hiddenModes.collectAsState()
        val modes = if (enabled) MediaModes.visible(hidden) else listOf(MediaMode.MANGA)
        var mode by rememberSaveable { mutableStateOf(MediaMode.MANGA) }
        Scaffold(
            topBar = { scrollBehavior ->
                AppBar(
                    title = stringResource(MR.strings.browse_customize),
                    navigateUp = navigator::pop,
                    scrollBehavior = scrollBehavior,
                    bottomContent = if (modes.size > 1) {
                        {
                            SegmentedPicker(
                                options = modes.map { modeTitle(it) },
                                selectedIndex = modes.indexOf(mode).coerceAtLeast(0),
                                onSelect = { mode = modes[it] },
                                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 8.dp),
                            )
                        }
                    } else {
                        null
                    },
                )
            },
        ) { padding ->
            CustomizeBrowseContent(
                mode = mode,
                modifier = Modifier.fillMaxSize(),
                contentPadding = padding,
            )
        }
    }
}

@Composable
private fun modeTitle(mode: MediaMode) = stringResource(
    when (mode) {
        MediaMode.MANGA -> MR.strings.media_mode_manga
        MediaMode.ANIME -> MR.strings.media_mode_anime
        MediaMode.MOVIES_TV -> MR.strings.media_mode_movies_tv
    },
)

@Composable
fun CustomizeBrowseContent(
    mode: MediaMode,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
) {
    val preferences = LocalContext.current.appGraph.browseStylePreferences
    val style by remember { preferences.styleChanges() }.collectAsStateWithLifecycle(preferences.style())
    val layout by remember(mode) {
        preferences.layoutChanges(mode)
    }.collectAsStateWithLifecycle(preferences.layout(mode))
    val model = when (mode) {
        MediaMode.MANGA -> mangaCustomizeModel()
        MediaMode.ANIME -> animeCustomizeModel(layout)
        MediaMode.MOVIES_TV -> tvCustomizeModel(layout)
    }
    val mangaViewModel = if (mode == MediaMode.MANGA) metroViewModel<ModernMangaViewModel>() else null
    val accent = browseAccent(mode)
    val modern = style == BrowseStyle.MODERN
    var confirmingReset by remember { mutableStateOf(false) }

    val rows = remember(mode) { model.sections.toMutableStateList() }
    val listState = rememberLazyListState()
    val reorderable = rememberReorderableLazyListState(listState) { from, to ->
        val fromIndex = rows.indexOf(from.key as? String)
        val toIndex = rows.indexOf(to.key as? String)
        if (fromIndex < 0 || toIndex < 0) return@rememberReorderableLazyListState
        rows.add(toIndex, rows.removeAt(fromIndex))
        val order = rows.toList()
        preferences.update(mode) { it.copy(order = order) }
    }
    LaunchedEffect(model.sections) {
        if (!reorderable.isAnyItemDragging && rows.toList() != model.sections) {
            rows.clear()
            rows.addAll(model.sections)
        }
    }

    LazyColumn(
        state = listState,
        modifier = modifier,
        contentPadding = PaddingValues(
            top = contentPadding.calculateTopPadding() + 8.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
        ),
    ) {
        item(key = "style") {
            Column {
                GroupedSection {
                    Row(
                        Modifier.padding(12.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        BrowseStyle.entries.forEach { option ->
                            StyleThumbnail(
                                style = option,
                                selected = style == option,
                                accent = accent,
                                modifier = Modifier.weight(1f),
                                onClick = { preferences.setStyle(option) },
                            )
                        }
                    }
                }
                GroupedSectionFooter(styleSummary(style))
            }
        }
        item(key = "look") {
            Column(Modifier.disabled(!modern)) {
                GroupedSectionHeader(stringResource(MR.strings.browse_look))
                GroupedSection {
                    Text(
                        stringResource(MR.strings.browse_cards),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(start = 16.dp, top = 12.dp),
                    )
                    Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        BrowseCardStyle.entries.forEach { card ->
                            CardThumbnail(
                                card = card,
                                selected = layout.cardStyle == card,
                                accent = accent,
                                modifier = Modifier.weight(1f),
                                onClick = { preferences.update(mode) { it.copy(cardStyle = card) } },
                            )
                        }
                    }
                    GroupedSeparator()
                    Text(
                        stringResource(MR.strings.browse_cover_size),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(start = 16.dp, top = 12.dp),
                    )
                    SegmentedPicker(
                        options = BrowseCoverSize.entries.map { sizeTitle(it) },
                        selectedIndex = layout.coverSize.ordinal,
                        onSelect = { index ->
                            preferences.update(mode) { it.copy(coverSize = BrowseCoverSize.entries[index]) }
                        },
                        modifier = Modifier.padding(12.dp),
                    )
                    GroupedSeparator()
                    SwitchLine(
                        title = stringResource(MR.strings.browse_featured_carousel),
                        icon = MaterialSymbols.RoundedFilled.ViewCompact,
                        accent = accent,
                        checked = layout.hero,
                        onChange = { on -> preferences.update(mode) { it.copy(hero = on) } },
                    )
                }
                GroupedSectionFooter(stringResource(MR.strings.browse_featured_footer))
                GroupedSectionHeader(stringResource(MR.strings.browse_sections))
            }
        }
        items(rows, key = { it }) { id ->
            val index = rows.indexOf(id)
            ReorderableItem(reorderable, id) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .disabled(!modern)
                        .fillMaxWidth()
                        .groupedRow(index, rows.size)
                        .heightIn(min = 52.dp)
                        .padding(start = 4.dp, end = 16.dp),
                ) {
                    Icon(
                        MaterialSymbols.Rounded.DragHandle,
                        contentDescription = stringResource(MR.strings.discover_reorder),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.draggableHandle().padding(12.dp),
                    )
                    Text(
                        model.titles[id] ?: id,
                        style = MaterialTheme.typography.bodyLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    IosSwitch(
                        checked = id in model.shown,
                        onCheckedChange = { on ->
                            preferences.update(mode) {
                                it.copy(
                                    visibility =
                                    it.visibility + (id to on),
                                )
                            }
                        },
                    )
                }
            }
        }
        item(key = "sections-footer") {
            GroupedSectionFooter(
                stringResource(
                    if (modern) MR.strings.browse_sections_footer else MR.strings.browse_customize_traditional_footer,
                ),
            )
        }
        if (model.sources.isNotEmpty()) {
            item(key = "sources") {
                Column(Modifier.disabled(!modern)) {
                    GroupedSectionHeader(
                        stringResource(
                            when (mode) {
                                MediaMode.MANGA -> MR.strings.browse_source_shelves
                                MediaMode.ANIME -> MR.strings.browse_pinned_sources
                                MediaMode.MOVIES_TV -> MR.strings.browse_pinned_addons
                            },
                        ),
                    )
                    GroupedSection {
                        model.sources.forEachIndexed { index, source ->
                            if (index > 0) GroupedSeparator()
                            SourceLine(
                                source = source,
                                accent = accent,
                                shelfOn = if (mode == MediaMode.MANGA) source.shelf else null,
                                onPin = {
                                    if (mode == MediaMode.MANGA) {
                                        mangaViewModel?.togglePin(source.id.toLong())
                                    } else {
                                        preferences.update(mode) {
                                            it.copy(pinned = BrowseLayoutLogic.togglePin(source.id, it.pinned))
                                        }
                                    }
                                },
                                onShelf = {
                                    val id = BrowseSection.sourceShelf(source.id.toLong())
                                    preferences.update(mode) {
                                        it.copy(
                                            visibility =
                                            it.visibility + (id to !source.shelf),
                                        )
                                    }
                                },
                            )
                        }
                    }
                    if (mode ==
                        MediaMode.MANGA
                    ) {
                        GroupedSectionFooter(stringResource(MR.strings.browse_source_shelves_footer))
                    }
                }
            }
        }
        item(key = "reset") {
            Box(Modifier.fillMaxWidth().padding(top = 20.dp), contentAlignment = Alignment.Center) {
                TextButton(onClick = { confirmingReset = true }) {
                    Text(stringResource(MR.strings.browse_reset), color = MaterialTheme.colorScheme.error)
                }
            }
        }
    }

    if (confirmingReset) {
        AlertDialog(
            onDismissRequest = { confirmingReset = false },
            title = { Text(stringResource(MR.strings.browse_reset)) },
            text = { Text(stringResource(MR.strings.browse_reset_confirm)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        preferences.reset(mode)
                        confirmingReset = false
                    },
                ) { Text(stringResource(MR.strings.action_reset), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { confirmingReset = false }) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}

/** The two style thumbnails, for Settings › Browse. */
@Composable
fun BrowseStylePicker(modifier: Modifier = Modifier) {
    val preferences = LocalContext.current.appGraph.browseStylePreferences
    val style by remember { preferences.styleChanges() }.collectAsStateWithLifecycle(preferences.style())
    Column(modifier) {
        Row(
            Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            BrowseStyle.entries.forEach { option ->
                StyleThumbnail(
                    style = option,
                    selected = style == option,
                    accent = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.weight(1f),
                    onClick = { preferences.setStyle(option) },
                )
            }
        }
        Text(
            styleSummary(style),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
        )
    }
}

/** Greys a part out and swallows its touches (Customize while Traditional is picked). */
private fun Modifier.disabled(disabled: Boolean): Modifier = if (!disabled) {
    this
} else {
    this
        .alpha(0.4f)
        .pointerInput(Unit) {
            awaitPointerEventScope {
                while (true) awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() }
            }
        }
}

@Composable
private fun sizeTitle(size: BrowseCoverSize) = stringResource(
    when (size) {
        BrowseCoverSize.COMPACT -> MR.strings.browse_size_compact
        BrowseCoverSize.REGULAR -> MR.strings.browse_size_regular
        BrowseCoverSize.LARGE -> MR.strings.browse_size_large
    },
)

@Composable
private fun cardTitle(card: BrowseCardStyle) = stringResource(
    when (card) {
        BrowseCardStyle.COVER -> MR.strings.browse_card_cover
        BrowseCardStyle.COVER_TITLE -> MR.strings.browse_card_cover_title
        BrowseCardStyle.WIDE -> MR.strings.browse_card_wide
    },
)

@Composable
private fun SwitchLine(title: String, icon: ImageVector, accent: Color, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(role = Role.Switch) { onChange(!checked) }
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = accent, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(14.dp))
        Text(title, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        IosSwitch(checked = checked, onCheckedChange = null)
    }
}

/** A source with its pin and, for manga, its Shelf / Add capsule. [shelfOn] is null for media. */
@Composable
private fun SourceLine(
    source: SourceTileItem,
    accent: Color,
    shelfOn: Boolean?,
    onPin: () -> Unit,
    onShelf: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .padding(start = 16.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                source.name,
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            source.lang?.takeIf { it.isNotBlank() }?.let {
                Text(
                    languageName(it),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        if (shelfOn != null) {
            Text(
                stringResource(if (shelfOn) MR.strings.browse_shelf_on else MR.strings.browse_shelf_add),
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                color = if (shelfOn) Color.White else accent,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (shelfOn) accent else accent.copy(alpha = 0.14f))
                    .clickable(role = Role.Switch, onClick = onShelf)
                    .padding(horizontal = 14.dp, vertical = 6.dp),
            )
        }
        val pinLabel = stringResource(if (source.pinned) MR.strings.action_unpin else MR.strings.action_pin)
        IconButton(onClick = onPin, modifier = Modifier.semantics { contentDescription = pinLabel }) {
            Icon(
                if (source.pinned) MaterialSymbols.RoundedFilled.KeepFilled else MaterialSymbols.Rounded.Keep,
                contentDescription = null,
                tint = if (source.pinned) accent else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** Traditional (a list) or Modern (a carousel over covers), drawn as small pictures. */
@Composable
private fun StyleThumbnail(
    style: BrowseStyle,
    selected: Boolean,
    accent: Color,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    val fill = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.14f)
    Column(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .clickable(role = Role.RadioButton, onClick = onClick)
            .semantics { this.selected = selected },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .aspectRatio(1.5f)
                .clip(RoundedCornerShape(14.dp))
                .background(MaterialTheme.colorScheme.background)
                .border(
                    BorderStroke(if (selected) 2.dp else 1.dp, if (selected) accent else fill),
                    RoundedCornerShape(14.dp),
                )
                .padding(10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (style == BrowseStyle.TRADITIONAL) {
                repeat(4) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(12.dp).clip(RoundedCornerShape(3.dp)).background(accent.copy(alpha = 0.6f)))
                        Spacer(Modifier.width(6.dp))
                        Box(Modifier.weight(1f).height(5.dp).clip(CircleShape).background(fill))
                        Spacer(Modifier.width(10.dp))
                        Box(Modifier.width(14.dp).height(5.dp).clip(CircleShape).background(accent.copy(alpha = 0.4f)))
                    }
                }
            } else {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .clip(RoundedCornerShape(6.dp))
                        .background(Brush.horizontalGradient(listOf(accent, accent.copy(alpha = 0.45f)))),
                )
                Box(Modifier.fillMaxWidth(0.4f).height(5.dp).clip(CircleShape).background(fill))
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    repeat(4) {
                        Box(
                            Modifier
                                .weight(1f)
                                .height(18.dp)
                                .clip(RoundedCornerShape(3.dp))
                                .background(if (it == 0) accent.copy(alpha = 0.6f) else fill),
                        )
                    }
                }
            }
        }
        Text(
            styleTitle(style),
            style = MaterialTheme.typography.titleSmall,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
            color = if (selected) accent else MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(top = 6.dp, bottom = 2.dp),
        )
    }
}

@Composable
private fun CardThumbnail(
    card: BrowseCardStyle,
    selected: Boolean,
    accent: Color,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    val fill = MaterialTheme.colorScheme.onSurface.copy(alpha = if (selected) 0.35f else 0.22f)
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .clickable(role = Role.RadioButton, onClick = onClick)
            .semantics { this.selected = selected },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .height(72.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(if (selected) accent.copy(alpha = 0.14f) else MaterialTheme.colorScheme.card)
                .border(
                    BorderStroke(if (selected) 2.dp else 0.dp, if (selected) accent else Color.Transparent),
                    RoundedCornerShape(12.dp),
                ),
            contentAlignment = Alignment.Center,
        ) {
            when (card) {
                BrowseCardStyle.WIDE -> Box(
                    Modifier.width(54.dp).height(32.dp).clip(RoundedCornerShape(4.dp)).background(fill),
                ) {
                    Box(
                        Modifier
                            .align(Alignment.BottomStart)
                            .padding(5.dp)
                            .width(24.dp)
                            .height(3.dp)
                            .clip(CircleShape)
                            .background(Color.White),
                    )
                }
                else -> Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    repeat(2) {
                        Column {
                            Box(
                                Modifier.width(20.dp).height(
                                    if (card ==
                                        BrowseCardStyle.COVER
                                    ) {
                                        34.dp
                                    } else {
                                        26.dp
                                    },
                                ).clip(RoundedCornerShape(3.dp)).background(fill),
                            )
                            if (card == BrowseCardStyle.COVER_TITLE) {
                                Spacer(Modifier.height(3.dp))
                                Box(Modifier.width(18.dp).height(3.dp).clip(CircleShape).background(fill))
                                Spacer(Modifier.height(2.dp))
                                Box(Modifier.width(12.dp).height(3.dp).clip(CircleShape).background(fill))
                            }
                        }
                    }
                }
            }
        }
        Text(
            cardTitle(card),
            style = MaterialTheme.typography.labelMedium,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
            color = if (selected) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(top = 6.dp),
        )
    }
}

/** Manga: fixed sections plus the shelves that are on; every source under Source shelves. */
@Composable
private fun mangaCustomizeModel(): CustomizeModel {
    val viewModel = metroViewModel<ModernMangaViewModel>()
    val page by viewModel.page.collectAsStateWithLifecycle()
    val fixed = mapOf(
        BrowseSection.CONTINUE to stringResource(MR.strings.library_section_continue),
        BrowseSection.PINNED_SOURCES to stringResource(MR.strings.browse_pinned_sources),
        BrowseSection.ALL_SOURCES to stringResource(MR.strings.browse_all_sources),
    )
    return remember(page, fixed) {
        CustomizeModel(
            sections = page.available.filter { BrowseSection.sourceIdOf(it) == null || it in page.shown },
            shown = page.shown,
            titles = fixed + page.sources.map { (id, source) -> BrowseSection.sourceShelf(id) to source.visualName },
            sources = page.grid.map { it.copy(shelf = BrowseSection.sourceShelf(it.id.toLong()) in page.shown) },
        )
    }
}

@Composable
private fun animeCustomizeModel(layout: BrowseLayout): CustomizeModel {
    val manager = LocalContext.current.appGraph.mediaSourceManager
    LaunchedEffect(manager) { manager.start() }
    val installed by manager.installed.collectAsStateWithLifecycle()
    val sources = CatalogMatcher.animeOnly(installed.orEmpty().values)
    val titles = rowTitles(DiscoverViewModel.State(sourceNames = sources.associate { it.id to it.entry.name })) + mapOf(
        BrowseSection.SCHEDULE to stringResource(MR.strings.schedule_title),
        BrowseSection.PINNED_SOURCES to stringResource(MR.strings.browse_your_sources),
        BrowseSection.ALL_SOURCES to stringResource(MR.strings.browse_all_sources),
    )
    val available = animeAvailable(sources.map { it.id })
    val ordered = BrowseLayoutLogic.ordered(layout.order, available, BrowseSection.defaultOrder(MediaMode.ANIME))
    return CustomizeModel(
        sections = ordered,
        shown = ordered.filter { BrowseLayoutLogic.isVisible(it, layout) { true } }.toSet(),
        titles = titles,
        sources = sources.map {
            SourceTileItem(it.id.toString(), it.entry.name, it.entry.lang, pinned = it.id.toString() in layout.pinned)
        },
    )
}

@Composable
private fun tvCustomizeModel(layout: BrowseLayout): CustomizeModel {
    val manager = LocalContext.current.appGraph.stremioAddonManager
    LaunchedEffect(manager) { manager.start() }
    val addons by manager.addons.collectAsStateWithLifecycle()
    val rows = remember(addons) { TvDiscoverRows.catalogRows(addons.orEmpty(), LocalDate.now().year) }
    val titles = tvRowTitles(TvDiscoverViewModel.State(catalogRows = rows)) +
        rows.filter { it.fixed == null }.associate { row ->
            row.id to listOf(row.catalog.name, typeLabel(row.catalog.type), row.addon.name).joinToString(" · ")
        } + mapOf(
            BrowseSection.PINNED_SOURCES to stringResource(MR.strings.browse_your_addons),
            BrowseSection.ALL_SOURCES to stringResource(MR.strings.browse_all_addons),
        )
    val ordered = BrowseLayoutLogic.ordered(
        layout.order,
        tvAvailable(rows),
        BrowseSection.defaultOrder(MediaMode.MOVIES_TV),
    )
    return CustomizeModel(
        sections = ordered,
        shown = ordered.filter { BrowseLayoutLogic.isVisible(it, layout) { true } }.toSet(),
        titles = titles,
        sources = tvAddons(addons, layout.pinned).map {
            SourceTileItem(it.key, it.name, null, pinned = it.key in layout.pinned)
        },
    )
}
