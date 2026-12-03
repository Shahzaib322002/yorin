package mihon.feature.media.discover.schedule

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metrox.viewmodel.metroViewModel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.manga.components.MangaCover
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.media.discover.AiringEntry
import mihon.feature.media.discover.Loadable
import mihon.feature.media.discover.ui.rememberCatalogActions
import mihon.feature.media.ui.mediaErrorMessage
import mihon.feature.titles.aniListTitle
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.CalendarMonth
import mihon.icons.materialsymbols.rounded.Notifications
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.SegmentedPicker
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.EmptyScreen
import tachiyomi.presentation.core.screens.EmptyScreenAction
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.groupedRow
import tachiyomi.presentation.core.util.collectAsState
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Locale
import mihon.icons.materialsymbols.roundedfilled.Notifications as NotificationsFilled

/** The airing schedule: a week strip over a timeline of the day's episodes, from AniList. */
class ScheduleScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val preferences = context.appGraph.discoverPreferences
        val viewModel = metroViewModel<ScheduleViewModel>()
        val state by viewModel.state.collectAsStateWithLifecycle()
        val libraryOnly by preferences.scheduleLibraryOnly.collectAsState()
        val reminders by preferences.reminders.collectAsState()
        val actions = rememberCatalogActions()
        var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
        LaunchedEffect(Unit) {
            while (true) {
                delay(TICK_MS)
                now = System.currentTimeMillis()
            }
        }

        Scaffold(
            topBar = {
                AppBar(
                    title = stringResource(MR.strings.schedule_title),
                    navigateUp = navigator::pop,
                    bottomContent = {
                        Column(Modifier.padding(bottom = 8.dp)) {
                            WeekStrip(state.days, state.selected, viewModel::select)
                            SegmentedPicker(
                                options = listOf(
                                    stringResource(MR.strings.all),
                                    stringResource(MR.strings.schedule_my_library),
                                ),
                                selectedIndex = if (libraryOnly) 1 else 0,
                                onSelect = { preferences.scheduleLibraryOnly.set(it == 1) },
                                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp),
                            )
                        }
                    },
                )
            },
        ) { padding ->
            val modifier = Modifier.padding(padding)
            when (val day = state.entries[state.selected] ?: Loadable.Loading) {
                Loadable.Loading -> LoadingScreen(modifier)
                is Loadable.Failed -> EmptyScreen(
                    message = mediaErrorMessage(context, day.error),
                    modifier = modifier,
                    actions = listOf(
                        EmptyScreenAction(MR.strings.action_retry, MaterialSymbols.Rounded.CalendarMonth) {
                            viewModel.load(state.selected)
                        },
                    ),
                )
                is Loadable.Ready -> {
                    val groups = ScheduleModel.group(
                        day.value,
                        ZoneId.systemDefault(),
                        libraryOnly,
                        state.links.inLibrary.keys,
                    )
                    if (groups.isEmpty()) {
                        EmptyScreen(
                            message = stringResource(
                                if (libraryOnly) MR.strings.schedule_empty_library else MR.strings.schedule_empty,
                            ),
                            icon = MaterialSymbols.Rounded.CalendarMonth,
                            modifier = modifier,
                        )
                        return@Scaffold
                    }
                    val listState = rememberLazyListState()
                    LaunchedEffect(state.selected, groups.size) {
                        // Today opens at what's live or next, not at midnight.
                        if (state.selected == LocalDate.now()) {
                            ScheduleModel.firstUpcomingIndex(groups, System.currentTimeMillis())
                                ?.let { listState.scrollToItem(it) }
                        }
                    }
                    LazyColumn(
                        state = listState,
                        contentPadding = PaddingValues(
                            top = padding.calculateTopPadding(),
                            bottom = padding.calculateBottomPadding() + 24.dp,
                        ),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        groups.forEach { (part, entries) ->
                            item(key = part.name) { GroupedSectionHeader(part.label()) }
                            itemsIndexed(entries, key = { _, it -> it.id }) { index, entry ->
                                ScheduleRow(
                                    entry = entry,
                                    now = now,
                                    index = index,
                                    count = entries.size,
                                    tracked = entry.media.id in state.links.tracked,
                                    inLibrary = entry.media.id in state.links.inLibrary,
                                    reminded = ScheduleModel.reminderKey(entry) in reminders,
                                    onOpen = { actions.open(entry.media) },
                                    onRemind = {
                                        val on = EpisodeReminder.toggle(context, entry)
                                        if (on && !NotificationManagerCompat.from(context).areNotificationsEnabled()) {
                                            context.toast(MR.strings.schedule_notifications_off)
                                        }
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    companion object {
        private const val TICK_MS = 30_000L
    }
}

@Composable
private fun WeekStrip(days: List<LocalDate>, selected: LocalDate, onSelect: (LocalDate) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val today = LocalDate.now()
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        days.forEach { day ->
            val isSelected = day == selected
            val weekday = day.dayOfWeek.getDisplayName(TextStyle.SHORT, Locale.getDefault())
            Column(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(role = Role.Tab) {
                        if (!isSelected) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        onSelect(day)
                    }
                    .padding(vertical = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = weekday.uppercase(),
                    style = MaterialTheme.typography.labelSmall,
                    color = if (day == today) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                )
                Spacer(Modifier.size(4.dp))
                Text(
                    text = day.dayOfMonth.toString(),
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    textAlign = TextAlign.Center,
                    color = if (isSelected) {
                        MaterialTheme.colorScheme.onPrimary
                    } else {
                        MaterialTheme.colorScheme.onSurface
                    },
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(if (isSelected) MaterialTheme.colorScheme.primary else Color.Transparent)
                        .padding(top = 5.dp),
                )
            }
        }
    }
}

@Composable
private fun ScheduleRow(
    entry: AiringEntry,
    now: Long,
    index: Int,
    count: Int,
    tracked: Boolean,
    inLibrary: Boolean,
    reminded: Boolean,
    onOpen: () -> Unit,
    onRemind: () -> Unit,
) {
    val time = remember(entry.airingAtMs) {
        Instant.ofEpochMilli(entry.airingAtMs).atZone(ZoneId.systemDefault()).toLocalTime()
            .format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
    }
    val status = ScheduleModel.status(entry.airingAtMs, now)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .groupedRow(index, count)
            .clickable(onClick = onOpen)
            .heightIn(min = 72.dp)
            .padding(start = 16.dp, end = 4.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = time,
            style = MaterialTheme.typography.labelMedium,
            maxLines = 1,
            color = if (status == AiringStatus.AIRED) {
                MaterialTheme.colorScheme.onSurfaceVariant
            } else {
                MaterialTheme.colorScheme.onSurface
            },
            modifier = Modifier.width(68.dp),
        )
        MangaCover.Book(data = entry.media.cover, modifier = Modifier.width(40.dp), contentDescription = "")
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                aniListTitle(entry.media.title, entry.media.english),
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    stringResource(MR.strings.media_track_episode_n, entry.episode),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                when (status) {
                    AiringStatus.LIVE -> Capsule(stringResource(MR.strings.schedule_live), IosColors.Red, filled = true)
                    AiringStatus.UPCOMING -> ScheduleModel.countdown(entry.airingAtMs, now)?.let {
                        Text(
                            stringResource(MR.strings.schedule_in, it),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                    AiringStatus.AIRED -> Unit
                }
                if (tracked) {
                    Capsule(stringResource(MR.strings.schedule_tracked), IosColors.Green, filled = false)
                } else if (inLibrary) {
                    Capsule(stringResource(MR.strings.schedule_in_library), MaterialTheme.colorScheme.primary, false)
                }
            }
        }
        if (status == AiringStatus.UPCOMING) {
            val description = stringResource(
                if (reminded) MR.strings.schedule_reminder_on else MR.strings.schedule_remind_me,
            )
            val bell = if (reminded) {
                MaterialSymbols.RoundedFilled.NotificationsFilled
            } else {
                MaterialSymbols.Rounded.Notifications
            }
            val tint = if (reminded) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
            IconButton(onClick = onRemind, modifier = Modifier.semantics { contentDescription = description }) {
                Icon(bell, contentDescription = null, tint = tint)
            }
        } else {
            Spacer(Modifier.width(12.dp))
        }
    }
}

@Composable
private fun Capsule(text: String, color: Color, filled: Boolean) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        color = if (filled) Color.White else color,
        maxLines = 1,
        modifier = Modifier
            .clip(CircleShape)
            .background(if (filled) color else color.copy(alpha = 0.14f))
            .padding(horizontal = 6.dp, vertical = 1.dp),
    )
}

@Composable
private fun DayPart.label(): String = stringResource(
    when (this) {
        DayPart.MORNING -> MR.strings.schedule_morning
        DayPart.AFTERNOON -> MR.strings.schedule_afternoon
        DayPart.EVENING -> MR.strings.schedule_evening
    },
)
