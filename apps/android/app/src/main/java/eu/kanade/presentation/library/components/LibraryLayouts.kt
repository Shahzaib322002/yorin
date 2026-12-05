package eu.kanade.presentation.library.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.category.visualName
import eu.kanade.tachiyomi.ui.library.LibraryItem
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredrounded.Sort
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import tachiyomi.domain.category.model.Category
import tachiyomi.domain.library.model.LibraryDisplayMode
import tachiyomi.domain.library.model.LibraryManga
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import kotlin.math.roundToInt

/** How far the header of [CollapsingHeader] has scrolled away: 0 shows all of it. */
@Stable
internal class CollapsingHeaderState {
    var offset by mutableFloatStateOf(0f)
        private set

    // Read only by the scroll callbacks, so it isn't snapshot state that would relayout on every write
    internal var headerHeight = 0

    /** Moves the header by [delta] (positive shows more) and returns the part used. */
    fun scrollBy(delta: Float): Float {
        val old = offset
        offset = (offset - delta).coerceIn(0f, headerHeight.toFloat())
        return old - offset
    }

    val connection = object : NestedScrollConnection {
        // The header goes away before the content scrolls, and comes back once the content is at its top
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset =
            if (available.y < 0) Offset(0f, scrollBy(available.y)) else Offset.Zero

        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
            if (available.y > 0) Offset(0f, scrollBy(available.y)) else Offset.Zero
    }
}

/**
 * [header] scrolls away above [pinned], which then stays at the top over [content]. Every vertical scroll inside
 * [content] (each pager page's own grid) moves the header first, so pages share one header.
 */
@Composable
internal fun CollapsingHeader(
    header: (@Composable () -> Unit)?,
    pinned: (@Composable () -> Unit)?,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val state = remember { CollapsingHeaderState() }
    Layout(
        contents = listOf(
            {
                if (header != null) {
                    Box(
                        Modifier.draggable(
                            orientation = Orientation.Vertical,
                            state = rememberDraggableState { state.scrollBy(it) },
                        ),
                    ) { header() }
                }
            },
            { if (pinned != null) pinned() },
            content,
        ),
        modifier = modifier
            .clipToBounds()
            .nestedScroll(state.connection),
    ) { (headerMeasurables, pinnedMeasurables, contentMeasurables), constraints ->
        val loose = constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity)
        val headerPlaceables = headerMeasurables.map { it.measure(loose) }
        val pinnedPlaceables = pinnedMeasurables.map { it.measure(loose) }
        val headerHeight = headerPlaceables.sumOf { it.height }
        val pinnedHeight = pinnedPlaceables.sumOf { it.height }
        state.headerHeight = headerHeight
        val offset = state.offset.roundToInt().coerceIn(0, headerHeight)
        val top = headerHeight - offset + pinnedHeight
        val contentHeight = (constraints.maxHeight - top).coerceAtLeast(0)
        val contentPlaceables = contentMeasurables.map {
            it.measure(constraints.copy(minHeight = contentHeight, maxHeight = contentHeight))
        }
        layout(constraints.maxWidth, constraints.maxHeight) {
            var y = -offset
            headerPlaceables.forEach {
                it.place(0, y)
                y += it.height
            }
            pinnedPlaceables.forEach {
                it.place(0, y)
                y += it.height
            }
            contentPlaceables.forEach { it.place(0, top) }
        }
    }
}

/** The Title only layout's pinned header: the category and its series count, and the sort button. */
@Composable
internal fun LibraryTitleHeader(
    category: Category,
    count: Int,
    onClickSort: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = category.visualName,
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        Text(
            text = count.toString(),
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Box(Modifier.weight(1f))
        IconButton(onClick = onClickSort) {
            Icon(MaterialSymbols.AutoMirroredRounded.Sort, contentDescription = stringResource(MR.strings.action_sort))
        }
    }
}

/** The Sections layout: every category one after another, each folding up from its header. */
@Composable
internal fun LibrarySectionsLayout(
    categories: List<Category>,
    contentPadding: PaddingValues,
    displayMode: LibraryDisplayMode,
    columns: Int,
    selection: Set<Long>,
    searchQuery: String?,
    collapsed: Set<Long>,
    onToggleSection: (Category) -> Unit,
    onGlobalSearchClicked: () -> Unit,
    getItemsForCategory: (Category) -> List<LibraryItem>,
    onClickManga: (Category, LibraryManga) -> Unit,
    onLongClickManga: (Category, LibraryManga) -> Unit,
    onClickContinueReading: ((LibraryManga) -> Unit)?,
    header: (@Composable () -> Unit)?,
) {
    val searching = !searchQuery.isNullOrEmpty()
    LazyLibraryGrid(
        modifier = Modifier.fillMaxSize(),
        columns = if (displayMode == LibraryDisplayMode.List) 1 else columns,
        contentPadding = contentPadding,
    ) {
        headerItem(header)
        globalSearchItem(searchQuery, onGlobalSearchClicked)
        categories.forEach { category ->
            val items = getItemsForCategory(category)
            if (searching && items.isEmpty()) return@forEach
            // A search shows every match, folded sections included
            val isCollapsed = !searching && category.id in collapsed
            item(
                key = "section-${category.id}",
                span = { GridItemSpan(maxLineSpan) },
                contentType = "library_section_header",
            ) {
                LibrarySectionHeader(
                    title = category.visualName,
                    count = items.size,
                    collapsed = isCollapsed,
                    onClick = { onToggleSection(category) },
                )
            }
            if (isCollapsed) return@forEach
            items(
                items = items,
                key = { "${category.id}-${it.id}" },
                contentType = { "library_section_item" },
            ) { libraryItem ->
                val onClick: (LibraryManga) -> Unit = { onClickManga(category, it) }
                val onLongClick: (LibraryManga) -> Unit = { onLongClickManga(category, it) }
                when (displayMode) {
                    LibraryDisplayMode.List ->
                        LibraryListItem(libraryItem, selection, onClick, onLongClick, onClickContinueReading)
                    LibraryDisplayMode.CompactGrid, LibraryDisplayMode.CoverOnlyGrid -> LibraryCompactItem(
                        libraryItem,
                        displayMode is LibraryDisplayMode.CompactGrid,
                        selection,
                        onClick,
                        onLongClick,
                        onClickContinueReading,
                    )
                    LibraryDisplayMode.ComfortableGrid ->
                        LibraryComfortableItem(libraryItem, selection, onClick, onLongClick, onClickContinueReading)
                }
            }
        }
    }
}

@Composable
private fun LibrarySectionHeader(
    title: String,
    count: Int,
    collapsed: Boolean,
    onClick: () -> Unit,
) {
    val rotation by animateFloatAsState(if (collapsed) -90f else 0f, label = "sectionChevron")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        Text(
            text = count.toString(),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Box(Modifier.weight(1f))
        Icon(
            imageVector = MaterialSymbols.Rounded.KeyboardArrowDown,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.rotate(rotation),
        )
    }
}
