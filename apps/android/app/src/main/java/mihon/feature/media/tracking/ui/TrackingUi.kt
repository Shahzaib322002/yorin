package mihon.feature.media.tracking.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.presentation.track.TrackChapterSelector
import eu.kanade.presentation.track.TrackScoreSelector
import eu.kanade.presentation.track.TrackStatusSelector
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.tracking.SyncState
import mihon.feature.media.tracking.TrackBadge
import mihon.feature.media.tracking.TrackRow
import mihon.feature.media.tracking.TrackingTexts
import mihon.feature.media.tracking.TvEpisodeCode
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.MoreVert
import shiori.domain.media.model.MediaKind
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.card
import tachiyomi.presentation.core.theme.readableAccent
import java.text.DateFormat
import java.util.Date

private val FailedRed = Color(0xFFFF3B30)

/** A status colour per list status, for chips and poster dots. */
fun statusColor(status: AnimeStatus?): Color = when (status) {
    AnimeStatus.WATCHING, null -> Color(0xFF34C759)
    AnimeStatus.REWATCHING -> Color(0xFF30B0C7)
    AnimeStatus.COMPLETED -> Color(0xFF0A84FF)
    AnimeStatus.ON_HOLD -> Color(0xFFFF9F0A)
    AnimeStatus.DROPPED -> Color(0xFF8E8E93)
    AnimeStatus.PLAN_TO_WATCH -> Color(0xFFAF52DE)
}

/** The poster's status dot with the tracker initial, and a red ring when the last sync failed. */
@Composable
fun BoxScope.TrackBadgeDot(badge: TrackBadge?) {
    if (badge == null || !badge.visible) return
    if (badge.failed) {
        Box(
            Modifier
                .matchParentSize()
                .border(2.dp, FailedRed, RoundedCornerShape(8.dp)),
        )
    }
    Row(
        modifier = Modifier
            .align(Alignment.BottomStart)
            .padding(5.dp)
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.6f))
            .padding(horizontal = 5.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(7.dp)
                .clip(CircleShape)
                .background(if (badge.failed) FailedRed else statusColor(badge.status)),
        )
        Spacer(Modifier.width(3.dp))
        Text(badge.initial, color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Bold)
    }
}

private fun formatScore(score: Double): String =
    if (score % 1.0 == 0.0) score.toInt().toString() else "%.1f".format(score)

private val Statuses = listOf(
    AnimeStatus.WATCHING,
    AnimeStatus.PLAN_TO_WATCH,
    AnimeStatus.COMPLETED,
    AnimeStatus.REWATCHING,
    AnimeStatus.ON_HOLD,
    AnimeStatus.DROPPED,
)

/** A tracker for this kind of entry: linked ([row]) or logged in and ready to add. */
class TrackerSlot(val trackerId: Long, val name: String, val row: TrackRow?)

/**
 * The tracking sheet, as the manga one: one block per tracker of the entry's kind. A linked tracker shows its logo,
 * the entry's title (tap to pick another entry), a menu (open in browser, remove) and Status · Progress · Score
 * cells that open pickers; one that isn't linked shows "Add tracking". With no tracker logged in it says where to
 * log in.
 */
@Composable
fun TrackingSheet(
    slots: List<TrackerSlot>,
    trackerNames: List<String>,
    onStatus: (TrackRow, AnimeStatus) -> Unit,
    onProgress: (TrackRow, Int) -> Unit,
    onScore: (Int?) -> Unit,
    onRetry: (TrackRow) -> Unit,
    onLogIn: () -> Unit,
    onOpen: (TrackRow) -> Unit,
    onRemove: (TrackRow, Boolean) -> Unit,
    onAdd: (Long) -> Unit,
    onDismissRequest: () -> Unit,
) {
    var removing by remember { mutableStateOf<TrackRow?>(null) }
    var picking by remember { mutableStateOf<Pair<TrackRow, TrackPicker>?>(null) }
    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            modifier = Modifier
                .animateContentSize()
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(16.dp)
                .windowInsetsPadding(WindowInsets.navigationBars),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            if (slots.isEmpty()) {
                Text(
                    stringResource(MR.strings.media_track_log_in_hint, trackerNames.joinToString(" / ")),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                TextButton(onClick = onLogIn) {
                    Text(
                        stringResource(MR.strings.media_track_log_in),
                        color = MaterialTheme.colorScheme.readableAccent(),
                    )
                }
            }
            slots.forEach { slot ->
                val row = slot.row
                if (row == null) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TrackerLogo(slot.trackerId, slot.name)
                        TextButton(onClick = {
                            onAdd(slot.trackerId)
                        }, modifier = Modifier.padding(start = 16.dp).weight(1f)) {
                            Text(
                                stringResource(MR.strings.add_tracking),
                                color = MaterialTheme.colorScheme.readableAccent(),
                            )
                        }
                    }
                } else {
                    TrackerBlock(
                        slot = slot,
                        row = row,
                        onPick = { picking = row to it },
                        onSearch = { onAdd(slot.trackerId) },
                        onOpen = { onOpen(row) },
                        onRemove = { removing = row },
                        onRetry = { onRetry(row) },
                        onLogIn = onLogIn,
                        onToggleWatched = { onProgress(row, if (row.track.lastEpisodeSeen >= 1) 0 else 1) },
                    )
                }
            }
        }
    }
    picking?.let { (row, picker) ->
        val close = { picking = null }
        when (picker) {
            TrackPicker.STATUS -> {
                var selection by remember { mutableLongStateOf(row.track.status) }
                TrackStatusSelector(
                    selection = selection,
                    onSelectionChange = { selection = it },
                    selections = Statuses.associate { it.value to TrackingTexts.status(it) },
                    onConfirm = {
                        AnimeStatus.from(selection)?.let { onStatus(row, it) }
                        close()
                    },
                    onDismissRequest = close,
                )
            }
            TrackPicker.PROGRESS -> if (row.kind == MediaKind.ANIME || row.kind == MediaKind.OTHER) {
                val total = row.track.totalEpisodes.toInt()
                var selection by remember { mutableIntStateOf(row.track.lastEpisodeSeen.toInt()) }
                TrackChapterSelector(
                    selection = selection,
                    onSelectionChange = { selection = it },
                    range = 0..(if (total > 0) total else maxOf(selection + 100, 100)),
                    title = stringResource(MR.strings.media_track_progress),
                    onConfirm = {
                        onProgress(row, selection)
                        close()
                    },
                    onDismissRequest = close,
                )
            } else {
                AlertDialog(
                    onDismissRequest = close,
                    title = { Text(stringResource(MR.strings.media_track_progress)) },
                    text = { ProgressRow(row) { onProgress(row, it) } },
                    confirmButton = { TextButton(onClick = close) { Text(stringResource(MR.strings.action_ok)) } },
                )
            }
            TrackPicker.SCORE -> {
                val options = listOf("-") + (1..10).map { it.toString() }
                var selection by remember {
                    mutableStateOf(row.track.score.takeIf { it > 0 }?.toInt()?.toString() ?: "-")
                }
                TrackScoreSelector(
                    selection = selection,
                    onSelectionChange = { selection = it },
                    selections = options,
                    onConfirm = {
                        onScore(selection.toIntOrNull())
                        close()
                    },
                    onDismissRequest = close,
                )
            }
        }
    }
    removing?.let { row ->
        var alsoRemote by remember { mutableStateOf(false) }
        val name = row.api?.name ?: AnimeTrackers.initial(row.track.trackerId)
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(MR.strings.media_track_remove)) },
            text = {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.clickable { alsoRemote = !alsoRemote },
                ) {
                    Checkbox(checked = alsoRemote, onCheckedChange = { alsoRemote = it })
                    Text(stringResource(MR.strings.media_track_remove_remote, name))
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onRemove(row, alsoRemote)
                        removing = null
                    },
                ) { Text(stringResource(MR.strings.media_track_remove)) }
            },
            dismissButton = {
                TextButton(onClick = { removing = null }) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}

private enum class TrackPicker { STATUS, PROGRESS, SCORE }

@Composable
private fun TrackerBlock(
    slot: TrackerSlot,
    row: TrackRow,
    onPick: (TrackPicker) -> Unit,
    onSearch: () -> Unit,
    onOpen: () -> Unit,
    onRemove: () -> Unit,
    onRetry: () -> Unit,
    onLogIn: () -> Unit,
    onToggleWatched: () -> Unit,
) {
    val track = row.track
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            TrackerLogo(slot.trackerId, slot.name, onClick = onOpen)
            Box(
                modifier = Modifier
                    .height(48.dp)
                    .weight(1f)
                    .clickable(onClick = onSearch)
                    .padding(start = 16.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                Text(
                    text = track.title,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.titleMedium,
                )
            }
            VerticalDivider()
            TrackerMenu(onOpen = onOpen, onRemove = onRemove)
        }
        Row(
            modifier = Modifier
                .padding(top = 12.dp)
                .clip(MaterialTheme.shapes.medium)
                .background(MaterialTheme.colorScheme.surfaceContainerHighest)
                .padding(8.dp)
                .height(IntrinsicSize.Min),
        ) {
            DetailCell(stringResource(TrackingTexts.status(row.status)), Modifier.weight(1f)) {
                onPick(TrackPicker.STATUS)
            }
            VerticalDivider()
            val progress = when (row.kind) {
                MediaKind.MOVIE -> stringResource(
                    if (track.lastEpisodeSeen >= 1) MR.strings.tv_track_watched else MR.strings.tv_track_not_watched,
                )
                MediaKind.TV -> TvEpisodeCode.label(track.lastEpisodeSeen.toInt()) ?: "0"
                else -> track.lastEpisodeSeen.toInt().toString() +
                    (track.totalEpisodes.takeIf { it > 0 }?.let { " / $it" } ?: "")
            }
            DetailCell(progress, Modifier.weight(1f)) {
                if (row.kind == MediaKind.MOVIE) onToggleWatched() else onPick(TrackPicker.PROGRESS)
            }
            VerticalDivider()
            DetailCell(
                text = track.score.takeIf { it > 0 }?.let { "★ " + formatScore(it) },
                placeholder = stringResource(MR.strings.score),
                modifier = Modifier.weight(1f),
            ) { onPick(TrackPicker.SCORE) }
        }
        if (row.meta.state == SyncState.FAILED) {
            TextButton(onClick = if (row.meta.authError) onLogIn else onRetry) {
                Text(
                    stringResource(
                        if (row.meta.authError) MR.strings.media_track_log_in else MR.strings.media_track_retry,
                    ),
                    color = FailedRed,
                )
            }
        }
    }
}

@Composable
private fun DetailCell(text: String?, modifier: Modifier = Modifier, placeholder: String = "", onClick: () -> Unit) {
    Box(
        modifier = modifier
            .clickable(onClick = onClick)
            .fillMaxHeight()
            .padding(12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = text ?: placeholder,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (text == null) 0.5f else 1f),
        )
    }
}

@Composable
private fun TrackerMenu(onOpen: () -> Unit, onRemove: () -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box(modifier = Modifier.wrapContentSize(Alignment.TopStart)) {
        IconButton(onClick = { expanded = true }) {
            Icon(MaterialSymbols.Rounded.MoreVert, contentDescription = stringResource(MR.strings.label_more))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(MR.strings.action_open_in_browser)) },
                onClick = {
                    expanded = false
                    onOpen()
                },
            )
            DropdownMenuItem(
                text = { Text(stringResource(MR.strings.action_remove)) },
                onClick = {
                    expanded = false
                    onRemove()
                },
            )
        }
    }
}

/** The manga tracker's logo for AniList / MAL / Kitsu (same ids, same logins); a brand tile for Trakt and Simkl. */
@Composable
private fun TrackerLogo(trackerId: Long, name: String, onClick: (() -> Unit)? = null) {
    val context = LocalContext.current
    val logo = remember(trackerId) { context.appGraph.trackerManager.get(trackerId)?.getLogo() }
    val modifier = Modifier
        .size(48.dp)
        .clip(MaterialTheme.shapes.medium)
        .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
    if (logo != null) {
        Image(painterResource(logo), contentDescription = name, modifier = modifier)
    } else {
        Box(
            modifier.background(if (trackerId == AnimeTrackers.TRAKT) TraktRed else SimklDark),
            contentAlignment = Alignment.Center,
        ) {
            Text(AnimeTrackers.initial(trackerId), color = Color.White, fontWeight = FontWeight.Bold)
        }
    }
}

private val TraktRed = Color(0xFFED1C24)
private val SimklDark = Color(0xFF1C1C1E)

/** The episode stepper: "Episode 5 of 28", "S1E5" (steps within the season) or a movie's Watched / Not watched. */
@Composable
private fun ProgressRow(row: TrackRow, onProgress: (Int) -> Unit) {
    val episode = row.track.lastEpisodeSeen.toInt()
    val total = row.track.totalEpisodes.toInt()
    val text = when (row.kind) {
        MediaKind.MOVIE -> stringResource(
            if (episode >= 1) MR.strings.tv_track_watched else MR.strings.tv_track_not_watched,
        )
        MediaKind.TV -> TvEpisodeCode.label(episode) ?: stringResource(MR.strings.media_track_episode_n, 0)
        else -> if (total > 0) {
            stringResource(MR.strings.media_track_episode_of, episode, total)
        } else {
            stringResource(MR.strings.media_track_episode_n, episode)
        }
    }
    val (minus, plus) = when (row.kind) {
        MediaKind.MOVIE -> (if (episode >= 1) 0 else null) to (if (episode < 1) 1 else null)
        MediaKind.TV -> {
            val season = TvEpisodeCode.season(episode).coerceAtLeast(1)
            val number = TvEpisodeCode.episode(episode)
            val down = if (number > 1) {
                TvEpisodeCode.encode(season, number - 1)
            } else if (episode > 0) {
                0
            } else {
                null
            }
            val up = if (total == 0 || episode < total) TvEpisodeCode.encode(season, number + 1) else null
            down to up
        }
        else -> (if (episode > 0) episode - 1 else null) to (if (total == 0 || episode < total) episode + 1 else null)
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
    ) {
        Text(text = text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        StepButton("−", enabled = minus != null) { minus?.let(onProgress) }
        Spacer(Modifier.width(8.dp))
        StepButton("+", enabled = plus != null) { plus?.let(onProgress) }
    }
}

@Composable
private fun StepButton(text: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(34.dp)
            .clip(CircleShape)
            .background(colors.surfaceContainerHighest)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick),
    ) {
        Text(
            text,
            style = MaterialTheme.typography.titleMedium,
            color = if (enabled) colors.onSurface else colors.outline,
        )
    }
}

private fun date(millis: Long): String = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(millis))

/** Picks the tracker entry by hand when the source gave no MAL / AniList id. */
@Composable
fun TrackSearchDialog(
    trackerName: String,
    initialQuery: String,
    search: suspend (String) -> List<AnimeSearchResult>,
    onPick: (AnimeSearchResult) -> Unit,
    onDismissRequest: () -> Unit,
) {
    var query by remember { mutableStateOf(initialQuery) }
    var results by remember { mutableStateOf<List<AnimeSearchResult>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(query) {
        if (query.isBlank()) return@LaunchedEffect
        delay(350)
        results = null
        error = null
        results = try {
            search(query)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message
            emptyList()
        }
    }
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(stringResource(MR.strings.media_track_search_title, trackerName)) },
        text = {
            Column {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.size(8.dp))
                val list = results
                when {
                    list == null -> Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) {
                        CircularProgressIndicator(Modifier.size(24.dp))
                    }
                    list.isEmpty() -> Text(
                        error ?: stringResource(MR.strings.media_track_no_results),
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.padding(vertical = 16.dp),
                    )
                    else -> LazyColumn(Modifier.heightIn(max = 380.dp)) {
                        items(list, key = { it.remoteId }) { result ->
                            SearchRow(result) { onPick(result) }
                        }
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
        },
    )
}

@Composable
private fun SearchRow(result: AnimeSearchResult, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(vertical = 6.dp),
    ) {
        AsyncImage(
            model = result.cover,
            contentDescription = null,
            modifier = Modifier.size(width = 40.dp, height = 56.dp).clip(RoundedCornerShape(4.dp)),
        )
        Column(Modifier.padding(start = 10.dp).weight(1f)) {
            Text(
                result.title,
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            val meta = listOfNotNull(
                result.year?.toString(),
                result.format?.replace('_', ' '),
                result.totalEpisodes.takeIf { it > 0 }?.let { "$it ep" },
            ).joinToString(" · ")
            if (meta.isNotEmpty()) {
                Text(
                    meta,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** "Track on AniList?" before the first play of an entry nothing tracks yet. */
@Composable
fun TrackPromptDialog(trackerNames: List<String>, onTrack: () -> Unit, onNotNow: () -> Unit) {
    AlertDialog(
        onDismissRequest = onNotNow,
        title = { Text(stringResource(MR.strings.media_track_prompt_title, trackerNames.joinToString(", "))) },
        text = { Text(stringResource(MR.strings.media_track_prompt_message)) },
        confirmButton = {
            TextButton(onClick = onTrack) { Text(stringResource(MR.strings.media_track_prompt_confirm)) }
        },
        dismissButton = { TextButton(onClick = onNotNow) { Text(stringResource(MR.strings.media_track_not_now)) } },
    )
}
