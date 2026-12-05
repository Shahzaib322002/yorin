package eu.kanade.presentation.library.components

import android.content.res.Configuration
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalLayoutDirection
import eu.kanade.core.preference.PreferenceMutableState
import eu.kanade.tachiyomi.ui.library.LibraryItem
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import mihon.feature.library.CategoryLayout
import mihon.feature.library.CategoryPaging
import tachiyomi.domain.category.model.Category
import tachiyomi.domain.library.model.LibraryDisplayMode
import tachiyomi.domain.library.model.LibraryManga
import tachiyomi.presentation.core.components.material.PullRefresh
import kotlin.time.Duration.Companion.seconds

@Composable
fun LibraryContent(
    categories: List<Category>,
    searchQuery: String?,
    selection: Set<Long>,
    contentPadding: PaddingValues,
    currentPage: Int,
    hasActiveFilters: Boolean,
    showPageTabs: Boolean,
    layout: CategoryLayout,
    collapsedSections: Set<Long>,
    onToggleSection: (Category) -> Unit,
    onClickSort: () -> Unit,
    onChangeCurrentPage: (Int) -> Unit,
    onClickManga: (Long) -> Unit,
    onContinueReadingClicked: ((LibraryManga) -> Unit)?,
    onToggleSelection: (Category, LibraryManga) -> Unit,
    onToggleRangeSelection: (Category, LibraryManga) -> Unit,
    onRefresh: suspend () -> Boolean,
    onGlobalSearchClicked: () -> Unit,
    getItemCountForCategory: (Category) -> Int?,
    getDisplayMode: (Int) -> PreferenceMutableState<LibraryDisplayMode>,
    getColumnsForOrientation: (Boolean) -> PreferenceMutableState<Int>,
    getItemsForCategory: (Category) -> List<LibraryItem>,
    /** Scrolls away above the tabs or category title, or as the first row of the sections. */
    header: (@Composable () -> Unit)? = null,
) {
    Column(
        modifier = Modifier.padding(
            top = contentPadding.calculateTopPadding(),
            start = contentPadding.calculateStartPadding(LocalLayoutDirection.current),
            end = contentPadding.calculateEndPadding(LocalLayoutDirection.current),
        ),
    ) {
        val pagerState = rememberPagerState(currentPage) { categories.size }

        val scope = rememberCoroutineScope()
        var isRefreshing by remember(pagerState.currentPage) { mutableStateOf(false) }

        LaunchedEffect(categories) {
            if (categories.isNotEmpty() && categories.size <= pagerState.currentPage) {
                pagerState.scrollToPage(CategoryPaging.clamp(pagerState.currentPage, categories.size))
            }
        }

        val onClickItem: (Category, LibraryManga) -> Unit = { category, manga ->
            if (selection.isNotEmpty()) {
                onToggleSelection(category, manga)
            } else {
                onClickManga(manga.manga.id)
            }
        }
        val bottomPadding = PaddingValues(bottom = contentPadding.calculateBottomPadding())

        PullRefresh(
            refreshing = isRefreshing,
            enabled = selection.isEmpty(),
            onRefresh = {
                scope.launch {
                    if (!onRefresh()) return@launch
                    // Fake refresh status but hide it after a second as it's a long running task
                    isRefreshing = true
                    delay(1.seconds)
                    isRefreshing = false
                }
            },
        ) {
            if (layout == CategoryLayout.Sections) {
                val displayMode by getDisplayMode(0)
                val isLandscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
                val columns by remember(isLandscape) { getColumnsForOrientation(isLandscape) }
                LibrarySectionsLayout(
                    categories = categories,
                    contentPadding = bottomPadding,
                    displayMode = displayMode,
                    columns = columns,
                    selection = selection,
                    searchQuery = searchQuery,
                    collapsed = collapsedSections,
                    onToggleSection = onToggleSection,
                    onGlobalSearchClicked = onGlobalSearchClicked,
                    getItemsForCategory = getItemsForCategory,
                    onClickManga = onClickItem,
                    onLongClickManga = onToggleRangeSelection,
                    onClickContinueReading = onContinueReadingClicked,
                    header = header,
                )
                return@PullRefresh
            }
            val showTabs = showPageTabs &&
                categories.isNotEmpty() &&
                (categories.size > 1 || !categories.first().isSystemCategory)
            val pinned: (@Composable () -> Unit)? = when {
                categories.isEmpty() -> null
                layout == CategoryLayout.TitleOnly -> {
                    {
                        val category = categories[CategoryPaging.clamp(pagerState.currentPage, categories.size)]
                        LibraryTitleHeader(
                            category = category,
                            count = getItemsForCategory(category).size,
                            onClickSort = onClickSort,
                        )
                    }
                }
                showTabs -> {
                    {
                        LibraryTabs(
                            categories = categories,
                            pagerState = pagerState,
                            getItemCountForCategory = getItemCountForCategory,
                            onTabItemClick = {
                                scope.launch {
                                    pagerState.animateScrollToPage(it)
                                }
                            },
                        )
                    }
                }
                else -> null
            }
            CollapsingHeader(header = header, pinned = pinned) {
                LibraryPager(
                    state = pagerState,
                    contentPadding = bottomPadding,
                    hasActiveFilters = hasActiveFilters,
                    selection = selection,
                    searchQuery = searchQuery,
                    onGlobalSearchClicked = onGlobalSearchClicked,
                    getCategoryForPage = { page -> categories[page] },
                    getDisplayMode = getDisplayMode,
                    getColumnsForOrientation = getColumnsForOrientation,
                    getItemsForCategory = getItemsForCategory,
                    onClickManga = onClickItem,
                    onLongClickManga = onToggleRangeSelection,
                    onClickContinueReading = onContinueReadingClicked,
                )
            }
        }

        LaunchedEffect(pagerState.currentPage) {
            onChangeCurrentPage(pagerState.currentPage)
        }
    }
}
