package eu.kanade.presentation.category

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.category.components.CategoryFloatingActionButton
import eu.kanade.presentation.category.components.CategoryListItem
import eu.kanade.presentation.category.components.SmartCategoryListItem
import eu.kanade.presentation.components.AppBar
import eu.kanade.tachiyomi.ui.category.CategoryScreenState
import mihon.feature.library.SmartCategory
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import tachiyomi.domain.category.model.Category
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.GroupedSeparator
import tachiyomi.presentation.core.theme.groupedRow

/** What the manga library's categories screen does with smart categories; media categories have none. */
@Immutable
class SmartCategoryActions(
    val onAdd: () -> Unit,
    val onEdit: (SmartCategory) -> Unit,
    val onToggleShown: (SmartCategory, Boolean) -> Unit,
    /** A stored category's ID, Default's being 0, and whether it shows in the library. */
    val onToggleCategoryShown: (Long, Boolean) -> Unit,
    val onMove: (from: Int, to: Int) -> Unit,
    val onToggleHideCoveredDefault: (Boolean) -> Unit,
)

@Composable
fun CategoryScreen(
    state: CategoryScreenState.Success,
    onClickCreate: () -> Unit,
    onClickRename: (Category) -> Unit,
    onClickDelete: (Category) -> Unit,
    onChangeOrder: (Category, Int) -> Unit,
    navigateUp: () -> Unit,
    smartActions: SmartCategoryActions? = null,
) {
    val lazyListState = rememberLazyListState()
    Scaffold(
        topBar = { scrollBehavior ->
            AppBar(
                title = stringResource(MR.strings.action_edit_categories),
                navigateUp = navigateUp,
                scrollBehavior = scrollBehavior,
            )
        },
        floatingActionButton = {
            CategoryFloatingActionButton(
                lazyListState = lazyListState,
                onCreate = onClickCreate,
            )
        },
    ) { paddingValues ->
        if (state.isEmpty && state.smart == null) {
            EmptyScreen(
                stringRes = MR.strings.information_empty_category,
                modifier = Modifier.padding(paddingValues),
            )
            return@Scaffold
        }

        CategoryContent(
            state = state,
            lazyListState = lazyListState,
            paddingValues = paddingValues,
            onClickRename = onClickRename,
            onClickDelete = onClickDelete,
            onChangeOrder = onChangeOrder,
            smartActions = smartActions,
        )
    }
}

@Composable
private fun CategoryContent(
    state: CategoryScreenState.Success,
    lazyListState: LazyListState,
    paddingValues: PaddingValues,
    onClickRename: (Category) -> Unit,
    onClickDelete: (Category) -> Unit,
    onChangeOrder: (Category, Int) -> Unit,
    smartActions: SmartCategoryActions?,
) {
    val categories = state.categories
    val smart = state.smart?.takeIf { smartActions != null }
    val categoriesState = remember { categories.toMutableStateList() }
    val smartState = remember { smart?.categories.orEmpty().toMutableStateList() }
    // Rows move by key within their own list; headers and other rows in between don't shift their positions
    val reorderableState = rememberReorderableLazyListState(lazyListState, paddingValues) { from, to ->
        val fromKey = from.key as? String ?: return@rememberReorderableLazyListState
        val toKey = to.key as? String ?: return@rememberReorderableLazyListState
        val fromCategory = categoriesState.indexOfFirst { it.key == fromKey }
        val toCategory = categoriesState.indexOfFirst { it.key == toKey }
        if (fromCategory >= 0 && toCategory >= 0) {
            val item = categoriesState.removeAt(fromCategory)
            categoriesState.add(toCategory, item)
            onChangeOrder(item, toCategory)
            return@rememberReorderableLazyListState
        }
        val fromSmart = smartState.indexOfFirst { it.key == fromKey }
        val toSmart = smartState.indexOfFirst { it.key == toKey }
        if (fromSmart >= 0 && toSmart >= 0) {
            smartState.add(toSmart, smartState.removeAt(fromSmart))
            smartActions?.onMove(fromSmart, toSmart)
        }
    }

    LaunchedEffect(categories) {
        if (!reorderableState.isAnyItemDragging) {
            categoriesState.clear()
            categoriesState.addAll(categories)
        }
    }
    LaunchedEffect(smart?.categories) {
        if (!reorderableState.isAnyItemDragging) {
            smartState.clear()
            smartState.addAll(smart?.categories.orEmpty())
        }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(top = paddingValues.calculateTopPadding()),
        state = lazyListState,
        // Room for the add button
        contentPadding = PaddingValues(bottom = paddingValues.calculateBottomPadding() + 88.dp),
    ) {
        if (smart != null) {
            item(key = "header-categories") { GroupedSectionHeader(stringResource(MR.strings.categories_yours)) }
        } else {
            item(key = "top") { Spacer(Modifier.height(8.dp)) }
        }
        itemsIndexed(items = categoriesState, key = { _, category -> category.key }) { index, category ->
            ReorderableItem(reorderableState, category.key) {
                Column(Modifier.animateItem()) {
                    if (index > 0) GroupedSeparator()
                    CategoryListItem(
                        category = category,
                        onRename = { onClickRename(category) },
                        onDelete = { onClickDelete(category) },
                        shown = smart?.let { category.id !in it.hiddenCategoryIds },
                        onToggleShown = { smartActions?.onToggleCategoryShown(category.id, it) },
                        modifier = Modifier.groupedRow(index, categoriesState.size),
                    )
                }
            }
        }
        if (smart == null || smartActions == null) return@LazyColumn

        item(key = "footer-categories") {
            val footer = if (categoriesState.isEmpty()) {
                MR.strings.information_empty_category
            } else {
                MR.strings.categories_yours_footer
            }
            GroupedSectionFooter(stringResource(footer))
            Spacer(Modifier.height(8.dp))
            GroupedSectionHeader(stringResource(MR.strings.smart_categories))
        }
        itemsIndexed(items = smartState, key = { _, category -> category.key }) { index, category ->
            ReorderableItem(reorderableState, category.key) {
                Column(Modifier.animateItem()) {
                    if (index > 0) GroupedSeparator()
                    SmartCategoryListItem(
                        category = category,
                        sourceNames = smart.sourceNames,
                        onEdit = { smartActions.onEdit(category) },
                        onToggleShown = { smartActions.onToggleShown(category, it) },
                        modifier = Modifier.groupedRow(index, smartState.size + 1),
                    )
                }
            }
        }
        item(key = "smart-add") {
            if (smartState.isNotEmpty()) GroupedSeparator()
            Box(Modifier.groupedRow(smartState.size, smartState.size + 1)) {
                GroupedRow(
                    title = stringResource(MR.strings.smart_category_add),
                    titleColor = MaterialTheme.colorScheme.primary,
                    chevron = false,
                    trailing = { Icon(MaterialSymbols.Rounded.Add, null, tint = MaterialTheme.colorScheme.primary) },
                    onClick = smartActions.onAdd,
                )
            }
            GroupedSectionFooter(stringResource(MR.strings.smart_categories_footer))
            Spacer(Modifier.height(8.dp))
            GroupedSection(footer = stringResource(MR.strings.hide_covered_default_info)) {
                GroupedSwitchRow(
                    title = stringResource(MR.strings.show_default_category),
                    checked = Category.UNCATEGORIZED_ID !in smart.hiddenCategoryIds,
                    onCheckedChange = { smartActions.onToggleCategoryShown(Category.UNCATEGORIZED_ID, it) },
                )
                GroupedSeparator()
                GroupedSwitchRow(
                    title = stringResource(MR.strings.hide_covered_default),
                    checked = smart.hideCoveredDefault,
                    onCheckedChange = smartActions.onToggleHideCoveredDefault,
                )
            }
        }
    }
}

private val Category.key inline get() = "category-$id"

private val SmartCategory.key inline get() = "smart-$id"
