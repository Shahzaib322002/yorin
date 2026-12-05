package mihon.feature.media.ui.library

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.ui.MediaStill
import mihon.feature.titles.displayTitle
import mihon.feature.titles.titleKind
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Close
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.util.collectAsState

/**
 * The Continue watching cards. Each has an X (and a long-press menu) that removes it from the row only; an Undo bar
 * stands in for a few seconds. Nothing shows, [header] included, once every card is removed.
 */
@Composable
internal fun ContinueWatchingRow(
    entries: List<MediaLibraryEntry>,
    onPlay: (MediaLibraryEntry) -> Unit,
    onOpen: (MediaLibraryEntry) -> Unit,
    header: @Composable () -> Unit = { GroupedSectionHeader(stringResource(MR.strings.media_continue_watching)) },
    horizontalPadding: Dp = 4.dp,
) {
    val preference = LocalContext.current.appGraph.mediaPreferences.continueHidden
    val stored by preference.collectAsState()
    val visible = remember(entries, stored) {
        ContinueWatchingHides.visible(entries, ContinueWatchingHides.decode(stored))
    }
    var removed by remember { mutableStateOf<MediaLibraryEntry?>(null) }
    LaunchedEffect(removed) {
        if (removed == null) return@LaunchedEffect
        delay(UNDO_MS)
        removed = null
    }
    if (visible.isEmpty() && removed == null) return
    val remove: (MediaLibraryEntry) -> Unit = { entry ->
        preference.set(ContinueWatchingHides.hide(preference.get(), entry.media.id, System.currentTimeMillis()))
        removed = entry
    }
    Column(Modifier.padding(bottom = 8.dp)) {
        header()
        LazyRow(
            contentPadding = PaddingValues(horizontal = horizontalPadding),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(visible, key = { it.media.id }) { entry ->
                ContinueCard(
                    entry,
                    onPlay = { onPlay(entry) },
                    onOpen = { onOpen(entry) },
                    onRemove = { remove(entry) },
                    modifier = Modifier.animateItem(),
                )
            }
        }
        AnimatedVisibility(removed != null) {
            val entry = removed ?: return@AnimatedVisibility
            UndoBar(
                text = stringResource(
                    MR.strings.media_continue_removed,
                    displayTitle(entry.media.title, entry.media.titleKind),
                ),
                onUndo = {
                    preference.set(ContinueWatchingHides.unhide(preference.get(), entry.media.id))
                    removed = null
                },
                modifier = Modifier.padding(horizontal = horizontalPadding.coerceAtLeast(12.dp), vertical = 6.dp),
            )
        }
    }
}

@Composable
internal fun UndoBar(text: String, onUndo: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .background(MaterialTheme.colorScheme.inverseSurface)
            .padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.inverseOnSurface,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            stringResource(MR.strings.media_track_undo),
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.inversePrimary,
            modifier = Modifier
                .clip(CircleShape)
                .clickable(role = Role.Button, onClick = onUndo)
                .padding(horizontal = 12.dp, vertical = 10.dp),
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ContinueCard(
    entry: MediaLibraryEntry,
    onPlay: () -> Unit,
    onOpen: () -> Unit,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val episode = entry.resume ?: return
    val haptic = LocalHapticFeedback.current
    var menu by remember { mutableStateOf(false) }
    val label = episodeLabel(episode.seasonNumber, episode.episodeNumber)
    val left = remainingText(episode.positionMs, episode.durationMs)
    val line = listOfNotNull(label, left?.let { stringResource(MR.strings.media_time_left, it) }).joinToString(" · ")
    val description = stringResource(MR.strings.media_resume_description, entry.media.title, line)
    val removeLabel = stringResource(MR.strings.media_continue_remove)
    Column(
        modifier = modifier
            .width(232.dp)
            .clip(MaterialTheme.shapes.medium)
            .combinedClickable(
                role = Role.Button,
                onLongClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    menu = true
                },
            ) {
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                onPlay()
            }
            .semantics(mergeDescendants = true) {
                contentDescription = description
                customActions = listOf(
                    CustomAccessibilityAction(removeLabel) {
                        onRemove()
                        true
                    },
                )
            },
    ) {
        val progress = if (episode.durationMs > 0) episode.positionMs.toFloat() / episode.durationMs else 0f
        Box {
            MediaStill(
                url = episode.previewUrl ?: entry.media.backgroundUrl ?: entry.media.thumbnailUrl,
                progress = progress,
                showPlay = true,
            )
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(6.dp)
                    .size(28.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.55f))
                    .clickable(role = Role.Button, onClickLabel = removeLabel, onClick = onRemove),
                contentAlignment = Alignment.Center,
            ) {
                Icon(MaterialSymbols.Rounded.Close, removeLabel, tint = Color.White, modifier = Modifier.size(16.dp))
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(
                    text = { Text(removeLabel) },
                    leadingIcon = { Icon(MaterialSymbols.Rounded.Close, null) },
                    onClick = {
                        menu = false
                        onRemove()
                    },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(MR.strings.media_continue_open_page)) },
                    onClick = {
                        menu = false
                        onOpen()
                    },
                )
            }
        }
        Text(
            text = displayTitle(entry.media.title, entry.media.titleKind),
            style = MaterialTheme.typography.titleSmall,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .padding(top = 6.dp)
                .clickable(onClick = onOpen),
        )
        Text(
            text = line,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
        )
    }
}

/** The removed titles (`ContinueWatchingHides`), for rows that filter Continue watching themselves (TV). */
@Composable
internal fun rememberContinueHidden(): Map<Long, Long> {
    val stored by LocalContext.current.appGraph.mediaPreferences.continueHidden.collectAsState()
    return remember(stored) { ContinueWatchingHides.decode(stored) }
}

private const val UNDO_MS = 5_000L
