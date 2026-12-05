package eu.kanade.presentation.category.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import mihon.feature.library.SmartCategory
import mihon.feature.library.SmartCategoryRowContent
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Delete
import mihon.icons.materialsymbols.rounded.DragHandle
import mihon.icons.materialsymbols.rounded.Edit
import sh.calvin.reorderable.ReorderableCollectionItemScope
import tachiyomi.domain.category.model.Category
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.i18n.stringResource

@Composable
fun ReorderableCollectionItemScope.CategoryListItem(
    category: Category,
    onRename: () -> Unit,
    onDelete: () -> Unit,
    modifier: Modifier = Modifier,
    /** Whether it shows in the library; null where that can't be chosen (media categories). */
    shown: Boolean? = null,
    onToggleShown: (Boolean) -> Unit = {},
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onRename)
            .padding(start = 4.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DragHandle()
        Text(
            text = category.name,
            style = MaterialTheme.typography.bodyLarge,
            modifier = Modifier.weight(1f),
        )
        IconButton(onClick = onRename) {
            Icon(
                imageVector = MaterialSymbols.Rounded.Edit,
                contentDescription = stringResource(MR.strings.action_rename_category),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        IconButton(onClick = onDelete) {
            Icon(
                imageVector = MaterialSymbols.Rounded.Delete,
                contentDescription = stringResource(MR.strings.action_delete),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (shown != null) {
            val showLabel = stringResource(MR.strings.smart_category_show)
            IosSwitch(
                checked = shown,
                onCheckedChange = onToggleShown,
                modifier = Modifier
                    .padding(start = 4.dp, end = 12.dp)
                    .semantics { contentDescription = showLabel },
            )
        }
    }
}

@Composable
fun ReorderableCollectionItemScope.SmartCategoryListItem(
    category: SmartCategory,
    sourceNames: Map<Long, String>,
    onEdit: () -> Unit,
    onToggleShown: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onEdit)
            .padding(start = 4.dp, end = 16.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DragHandle()
        SmartCategoryRowContent(category, sourceNames, modifier = Modifier.weight(1f))
        val showLabel = stringResource(MR.strings.smart_category_show)
        IosSwitch(
            checked = !category.hidden,
            onCheckedChange = onToggleShown,
            modifier = Modifier
                .padding(start = 8.dp)
                .semantics { contentDescription = showLabel },
        )
    }
}

@Composable
private fun ReorderableCollectionItemScope.DragHandle() {
    Icon(
        imageVector = MaterialSymbols.Rounded.DragHandle,
        contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier
            .draggableHandle()
            .padding(12.dp),
    )
}
