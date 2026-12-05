package mihon.feature.media.ui.detail

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.DropdownMenu
import kotlinx.coroutines.launch
import mihon.feature.media.download.DownloadAction
import mihon.feature.media.download.MediaDownloadItem
import mihon.feature.media.download.ui.DownloadButton
import mihon.feature.media.ui.MediaStill
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.media.ui.library.remainingText
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.DoneAll
import mihon.icons.materialsymbols.rounded.RemoveDone
import mihon.icons.materialsymbols.rounded.SelectAll
import mihon.icons.materialsymbols.rounded.Tune
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import mihon.icons.materialsymbols.roundedfilled.Star
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.roundToInt

/**
 * An episode: still (dimmed with a check once watched, progress along its foot), number and title, then a quiet line
 * of filler tag, length or time left, air date and rating, and the download button on the side. Swiping it sideways
 * toggles watched; a long press offers the rest.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun EpisodeRowItem(
    row: EpisodeRow,
    fallbackStill: String?,
    onClick: () -> Unit,
    onPicker: () -> Unit,
    onWatched: (Boolean) -> Unit,
    onPrevious: () -> Unit,
    onDownload: () -> Unit,
    download: MediaDownloadItem?,
    onDownloadAction: (DownloadAction) -> Unit,
    showAirDate: Boolean,
    showRating: Boolean,
    onChooseDownload: (() -> Unit)? = null,
    /** Whether the row is selected while the list is selecting, else null. */
    selected: Boolean? = null,
    /** "Select" in the long-press menu: starts selecting with this episode. */
    onSelect: (() -> Unit)? = null,
    onToggleSelected: () -> Unit = {},
) {
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val threshold = with(LocalDensity.current) { 96.dp.toPx() }
    val offset = remember { Animatable(0f) }
    var menu by remember { mutableStateOf(false) }
    val label = episodeLabel(row.season, row.number)
    val markLabel = stringResource(if (row.seen) MR.strings.media_mark_unwatched else MR.strings.media_mark_watched)
    val previousLabel = stringResource(MR.strings.media_mark_previous_watched)
    val description = listOfNotNull(
        label,
        row.title,
        stringResource(MR.strings.media_watched).takeIf { row.seen },
        stringResource(MR.strings.media_filler).takeIf { row.filler },
    ).joinToString(", ")

    Box {
        Box(
            Modifier
                .matchParentSize()
                .background(if (row.seen) IosColors.Gray else IosColors.Green),
            contentAlignment = Alignment.CenterStart,
        ) {
            Icon(
                if (row.seen) MaterialSymbols.Rounded.RemoveDone else MaterialSymbols.Rounded.Check,
                null,
                tint = Color.White,
                modifier = Modifier.padding(start = 24.dp).alpha((offset.value / threshold).coerceIn(0f, 1f)),
            )
        }
        Row(
            modifier = Modifier
                .offset { IntOffset(offset.value.roundToInt(), 0) }
                .background(MaterialTheme.colorScheme.background)
                .pointerInput(row.seen, selected != null) {
                    if (selected != null) return@pointerInput
                    detectHorizontalDragGestures(
                        onDragEnd = {
                            scope.launch {
                                if (offset.value >= threshold) {
                                    haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                                    onWatched(!row.seen)
                                }
                                offset.animateTo(0f)
                            }
                        },
                        onDragCancel = { scope.launch { offset.animateTo(0f) } },
                    ) { _, drag ->
                        scope.launch { offset.snapTo((offset.value + drag).coerceIn(0f, threshold * 1.4f)) }
                    }
                }
                .combinedClickable(
                    onClick = if (selected != null) onToggleSelected else onClick,
                    onLongClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        if (selected != null) onToggleSelected() else menu = true
                    },
                )
                .semantics {
                    contentDescription = description
                    customActions = listOf(
                        CustomAccessibilityAction(markLabel) {
                            onWatched(!row.seen)
                            true
                        },
                        CustomAccessibilityAction(previousLabel) {
                            onPrevious()
                            true
                        },
                    )
                }
                .padding(start = 20.dp, end = 10.dp, top = 9.dp, bottom = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (selected != null) SelectionMark(selected, Modifier.padding(end = 12.dp).size(24.dp))
            Box(Modifier.width(128.dp)) {
                MediaStill(
                    url = row.still ?: fallbackStill,
                    progress = row.progress,
                    modifier = Modifier.alpha(if (row.seen) 0.5f else 1f),
                    corner = 8.dp,
                )
                if (row.seen) {
                    Icon(
                        MaterialSymbols.RoundedFilled.CheckCircle,
                        null,
                        tint = Color.White,
                        modifier = Modifier.align(Alignment.Center).size(26.dp),
                    )
                }
            }
            Column(Modifier.padding(start = 14.dp).weight(1f)) {
                Text(
                    text = listOfNotNull(label, row.title).joinToString(" · "),
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    color = MaterialTheme.colorScheme.run { if (row.seen) onSurfaceVariant else onSurface },
                )
                val meta = episodeMeta(row, showAirDate)
                val rating = row.rating?.takeIf { showRating }
                if (meta.isNotEmpty() || row.filler || rating != null) {
                    Row(
                        modifier = Modifier.padding(top = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (row.filler) {
                            Text(
                                text = stringResource(MR.strings.media_filler),
                                style = MaterialTheme.typography.labelSmall,
                                color = IosColors.Orange,
                                modifier = Modifier
                                    .padding(end = 6.dp)
                                    .clip(CircleShape)
                                    .background(IosColors.Orange.copy(alpha = 0.14f))
                                    .padding(horizontal = 6.dp, vertical = 1.dp),
                            )
                        }
                        if (rating != null) EpisodeRating(rating, Modifier.padding(end = 8.dp))
                        Text(
                            meta,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            DownloadButton(
                download,
                onDownload,
                onDownloadAction,
                Modifier.padding(start = 4.dp),
                onChooseSource = onChooseDownload,
            )
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (onSelect != null) {
                    DropdownMenuItem(
                        text = { Text(stringResource(MR.strings.media_select)) },
                        leadingIcon = { Icon(MaterialSymbols.Rounded.SelectAll, null) },
                        onClick = {
                            menu = false
                            onSelect()
                        },
                    )
                }
                DropdownMenuItem(
                    text = { Text(markLabel) },
                    leadingIcon = {
                        Icon(if (row.seen) MaterialSymbols.Rounded.RemoveDone else MaterialSymbols.Rounded.Check, null)
                    },
                    onClick = {
                        menu = false
                        onWatched(!row.seen)
                    },
                )
                DropdownMenuItem(
                    text = { Text(previousLabel) },
                    leadingIcon = { Icon(MaterialSymbols.Rounded.DoneAll, null) },
                    onClick = {
                        menu = false
                        onPrevious()
                    },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(MR.strings.media_choose_source)) },
                    leadingIcon = { Icon(MaterialSymbols.Rounded.Tune, null) },
                    onClick = {
                        menu = false
                        onPicker()
                    },
                )
            }
        }
    }
}

/** The episode's score: a yellow star and one decimal, only when a source knows it. */
@Composable
private fun EpisodeRating(rating: Double, modifier: Modifier = Modifier) {
    val label = formatRating(rating)
    Row(
        modifier = modifier.semantics(mergeDescendants = true) { contentDescription = "\u2605 $label" },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(MaterialSymbols.RoundedFilled.Star, null, tint = IosColors.Yellow, modifier = Modifier.size(13.dp))
        Spacer(Modifier.width(3.dp))
        Text(label, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
    }
}

/** "24 min · 6 Oct 2023": time left while started, else the length; the air date when switched on. */
@Composable
private fun episodeMeta(row: EpisodeRow, showAirDate: Boolean): String {
    val time = remainingText(row.positionMs, row.durationMs)?.takeIf { !row.seen }
        ?.let { stringResource(MR.strings.media_time_left, it) }
        ?: row.durationMs.takeIf {
            it > 0
        }?.let { stringResource(MR.strings.media_minutes, (it / 60_000).toInt().coerceAtLeast(1)) }
    val date = row.airDateMs?.takeIf { showAirDate }?.let { airDate(it) }
    return listOfNotNull(time, date).joinToString(" · ")
}

fun airDate(epochMs: Long): String = Instant.ofEpochMilli(epochMs).atZone(ZoneId.systemDefault()).toLocalDate()
    .format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
