package mihon.feature.media.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.presentation.components.DropdownMenu
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flow
import mihon.app.di.appGraph
import mihon.feature.media.discover.onboarding.ModeChipCoachMark
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.CollectionsBookmark
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.Movie
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.rounded.Tune
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.iosGlassCapsule
import tachiyomi.presentation.core.util.collectAsState
import mihon.icons.materialsymbols.roundedfilled.CollectionsBookmark as CollectionsBookmarkFilled
import mihon.icons.materialsymbols.roundedfilled.Movie as MovieFilled
import mihon.icons.materialsymbols.roundedfilled.SmartDisplay as SmartDisplayFilled

val MediaMode.icon: ImageVector
    get() = when (this) {
        MediaMode.MANGA -> MaterialSymbols.Rounded.CollectionsBookmark
        MediaMode.ANIME -> MaterialSymbols.Rounded.SmartDisplay
        MediaMode.MOVIES_TV -> MaterialSymbols.Rounded.Movie
    }

/** The Library tab's icon in this mode. */
val MediaMode.libraryIcon: ImageVector
    get() = when (this) {
        MediaMode.MANGA -> MaterialSymbols.RoundedFilled.CollectionsBookmarkFilled
        MediaMode.ANIME -> MaterialSymbols.RoundedFilled.SmartDisplayFilled
        MediaMode.MOVIES_TV -> MaterialSymbols.RoundedFilled.MovieFilled
    }

val MediaMode.tint: Color
    get() = when (this) {
        MediaMode.MANGA -> IosColors.Blue
        MediaMode.ANIME -> IosColors.Pink
        MediaMode.MOVIES_TV -> IosColors.Purple
    }

@Composable
fun MediaMode.label(): String = stringResource(
    when (this) {
        MediaMode.MANGA -> MR.strings.media_mode_manga
        MediaMode.ANIME -> MR.strings.media_mode_anime
        MediaMode.MOVIES_TV -> MR.strings.media_mode_movies_tv
    },
)

/** The effective mode, recomposing on changes; Manga while the feature is off. */
@Composable
fun rememberMediaMode(): MediaMode {
    val prefs = LocalContext.current.appGraph.mediaPreferences
    val enabled by prefs.enabled.collectAsState()
    val mode by prefs.mode.collectAsState()
    val hidden by prefs.hiddenModes.collectAsState()
    return MediaModes.effective(enabled, mode, hidden)
}

/** Library counts per mode for the chip's menu. */
@Composable
private fun rememberModeCounts(): Map<MediaMode, Int> {
    val graph = LocalContext.current.appGraph
    val counts by produceState(emptyMap<MediaMode, Int>()) {
        val manga = flow { emit(graph.getFavorites.await().size) }
        combine(manga, graph.mediaRepository.getFavoritesAsFlow()) { mangaCount, media ->
            mapOf(
                MediaMode.MANGA to mangaCount,
                MediaMode.ANIME to media.count { it.kind in MediaMode.ANIME.kinds },
                MediaMode.MOVIES_TV to media.count { it.kind in MediaMode.MOVIES_TV.kinds },
            )
        }.collect { value = it }
    }
    return counts
}

/** Switches the mode with a tick; the screens crossfade on their own. */
fun MediaPreferences.switchTo(mode: MediaMode) {
    this.mode.set(mode)
}

/** The glass mode chip in the leading slot of Library, Recents, Browse and Search. */
@Composable
fun MediaModeChip() {
    val prefs = LocalContext.current.appGraph.mediaPreferences
    val discoverPreferences = LocalContext.current.appGraph.discoverPreferences
    val haptic = LocalHapticFeedback.current
    val mode = rememberMediaMode()
    val hidden by prefs.hiddenModes.collectAsState()
    var expanded by remember { mutableStateOf(false) }
    var manage by rememberSaveable { mutableStateOf(false) }
    val chipDescription = stringResource(MR.strings.media_mode_chip_description, mode.label())

    Box {
        Row(
            modifier = Modifier
                .padding(start = 8.dp)
                .iosGlassCapsule()
                .clip(CircleShape)
                .clickable(role = Role.Button) {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    discoverPreferences.chipCoachShown.set(true)
                    expanded = true
                }
                .heightIn(min = 40.dp)
                .padding(start = 10.dp, end = 8.dp)
                .semantics { contentDescription = chipDescription },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AnimatedContent(
                targetState = mode,
                transitionSpec = { fadeIn() togetherWith fadeOut() },
                label = "modeChip",
            ) { current ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(current.icon, null, tint = current.tint, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = current.label(),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 1,
                    )
                }
            }
            Icon(
                MaterialSymbols.Rounded.KeyboardArrowDown,
                null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        }
        ModeMenu(
            expanded = expanded,
            current = mode,
            visible = MediaModes.visible(hidden),
            onDismiss = { expanded = false },
            onPick = {
                expanded = false
                if (it != mode) {
                    haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                    prefs.switchTo(it)
                }
            },
            onManage = {
                expanded = false
                manage = true
            },
        )
        ModeChipCoachMark(mode)
    }
    if (manage) ManageModesSheet(onDismissRequest = { manage = false })
}

@Composable
private fun ModeMenu(
    expanded: Boolean,
    current: MediaMode,
    visible: List<MediaMode>,
    onDismiss: () -> Unit,
    onPick: (MediaMode) -> Unit,
    onManage: () -> Unit,
) {
    val counts = rememberModeCounts()
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        offset = androidx.compose.ui.unit.DpOffset(8.dp, 4.dp),
    ) {
        visible.forEach { item ->
            DropdownMenuItem(
                leadingIcon = { Icon(item.icon, null, tint = item.tint) },
                text = {
                    Column {
                        Text(item.label())
                        counts[item]?.let {
                            Text(
                                text = stringResource(MR.strings.media_mode_count, it),
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                },
                trailingIcon = if (item == current) {
                    { Icon(MaterialSymbols.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary) }
                } else {
                    null
                },
                onClick = { onPick(item) },
            )
        }
        HorizontalDivider()
        DropdownMenuItem(
            leadingIcon = { Icon(MaterialSymbols.Rounded.Tune, null) },
            text = { Text(stringResource(MR.strings.media_manage_modes)) },
            onClick = onManage,
        )
    }
}

/** Hide modes you don't use; the chip offers only the rest. */
@Composable
fun ManageModesSheet(onDismissRequest: () -> Unit) {
    val prefs = LocalContext.current.appGraph.mediaPreferences
    val hidden by prefs.hiddenModes.collectAsState()
    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.padding(vertical = 20.dp)) {
            Text(
                text = stringResource(MR.strings.media_manage_modes_title),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            )
            GroupedSection(footer = stringResource(MR.strings.media_manage_modes_footer)) {
                MediaMode.entries.forEachIndexed { index, item ->
                    if (index > 0) GroupedDivider()
                    GroupedSwitchRow(
                        title = item.label(),
                        checked = item.name !in hidden,
                        onCheckedChange = { prefs.hiddenModes.set(MediaModes.toggleHidden(hidden, item)) },
                        icon = item.icon,
                        iconColor = item.tint,
                    )
                }
            }
        }
    }
}

/** The tablet rail's mode segment: one round button per visible mode, above the tabs. */
@Composable
fun MediaModeRailSegment() {
    val prefs = LocalContext.current.appGraph.mediaPreferences
    val haptic = LocalHapticFeedback.current
    val mode = rememberMediaMode()
    val hidden by prefs.hiddenModes.collectAsState()
    Column(
        modifier = Modifier
            .padding(bottom = 16.dp)
            .clip(RoundedCornerShape(22.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .padding(4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        MediaModes.visible(hidden).forEach { item ->
            val selected = item == mode
            val label = item.label()
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(CircleShape)
                    .background(if (selected) MaterialTheme.colorScheme.surfaceContainerLow else Color.Transparent)
                    .clickable(role = Role.Tab) {
                        if (!selected) {
                            haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                            prefs.switchTo(item)
                        }
                    }
                    .semantics { contentDescription = label },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    item.icon,
                    null,
                    tint = if (selected) item.tint else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(22.dp),
                )
            }
        }
    }
}
