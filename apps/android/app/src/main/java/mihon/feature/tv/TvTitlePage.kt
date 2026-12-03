package mihon.feature.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.FilterChip
import androidx.tv.material3.FilterChipDefaults
import androidx.tv.material3.Glow
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.launch
import mihon.feature.media.seasons.AnimeSeason
import mihon.feature.media.seasons.AnimeSeasonRowModel
import mihon.feature.media.switcher.WatchChoice
import mihon.feature.media.ui.detail.EpisodeRow
import mihon.feature.media.ui.detail.MediaDetailViewModel
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.media.ui.library.formatNumber
import mihon.feature.media.ui.library.remainingText
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import shiori.domain.media.model.MediaKind
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** What the TV title page's buttons and rows do; the show page's own handlers. */
class TvTitleActions(
    val onPlay: (EpisodeRow?) -> Unit,
    val onSources: (EpisodeRow) -> Unit,
    val onToggleFavorite: () -> Unit,
    val onTrack: () -> Unit,
    val onDub: (Boolean) -> Unit,
    val onSourceSeason: (Double) -> Unit,
    val onAnimeSeason: (AnimeSeason) -> Unit,
    val onWatchFrom: (WatchChoice) -> Unit,
)

/**
 * The title page on TV: a full-bleed backdrop behind the title, facts and description, a big Play (focused first),
 * Sources, Library and Track, then the seasons and a row of episode stills. Movies have no episode row.
 */
@Composable
fun TvTitlePage(
    state: MediaDetailViewModel.State,
    fallbackTitle: String?,
    fallbackCover: String?,
    seasonRow: AnimeSeasonRowModel?,
    actions: TvTitleActions,
    /** The source being switched to, while "Watching from" moves the title. */
    switching: String? = null,
) {
    TvTheme {
        val detail = state.detail
        val info = state.info
        val anilist = info?.anilist
        val title = detail?.item?.title?.ifBlank { null } ?: state.media?.title ?: fallbackTitle.orEmpty()
        val cover = detail?.item?.cover ?: state.media?.thumbnailUrl ?: fallbackCover
        val backdrop = info?.cinemeta?.background ?: anilist?.banner ?: state.media?.backgroundUrl
        val description = (detail?.description?.ifBlank { null } ?: anilist?.description ?: state.media?.description)
            ?.let(::plainText)
        val genres = anilist?.genres.orEmpty().ifEmpty { info?.cinemeta?.genres.orEmpty() }
            .ifEmpty { detail?.genres.orEmpty().ifEmpty { detail?.item?.genres.orEmpty() } }
        val year = detail?.item?.year ?: anilist?.seasonYear ?: info?.cinemeta?.releaseInfo?.take(4)?.toIntOrNull()
        val seasonHeader = state.currentAnilistId?.takeIf { state.showsSeasonRow }
            ?.let { id -> state.franchise?.headerText(id) }
        val rating = info?.rating?.let { (value, source) ->
            "${stringResource(MR.strings.tvui_rating, "%.1f".format(value))} $source"
        }
        val facts = listOfNotNull(
            year?.toString(),
            seasonHeader,
            info?.tmdb?.certification,
            info?.cinemeta?.runtime.takeIf { state.movieLayout },
            rating,
        ).joinToString("  ·  ")
        val resume = state.resume?.let { state.displayed(it) }
        val episodes = if (state.movieLayout) emptyList() else state.decorated()
        val backdropItem = remember(backdrop, cover) { TvItem("backdrop", title, cover, backdrop, onClick = {}) }

        val playFocus = remember { FocusRequester() }
        val libraryFocus = remember { FocusRequester() }
        val scroll = rememberScrollState()
        val scope = rememberCoroutineScope()
        // The page starts on Play, or on Library while there is nothing to play yet (a disabled button can't take
        // focus, which left the remote with nothing focused); Play takes over once it can, unless the user moved.
        var moved by remember { mutableStateOf(false) }
        LaunchedEffect(detail != null || state.media != null, resume != null) {
            if (moved) return@LaunchedEffect
            withFrameNanos {}
            runCatching { (if (resume != null) playFocus else libraryFocus).requestFocus() }
            scroll.scrollTo(0)
        }

        var choosingSource by remember { mutableStateOf(false) }
        if (choosingSource) {
            TvChoicePanel(
                title = stringResource(MR.strings.tvui_watch_from),
                choices = state.watchChoices.map { it.key to it.name },
                current = state.watchFrom,
                onDismissRequest = { choosingSource = false },
                onPick = { key ->
                    choosingSource = false
                    state.watchChoices.firstOrNull { it.key == key }
                        ?.takeIf { it.key != state.watchFrom }
                        ?.let(actions.onWatchFrom)
                },
            )
        }
        Box(
            Modifier
                .fillMaxSize()
                .background(TvBackground)
                .onPreviewKeyEvent {
                    if (it.type == KeyEventType.KeyDown) moved = true
                    false
                }
                .tvKeepFocus(playFocus, libraryFocus),
        ) {
            TvBackdrop(backdropItem)
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(scroll)
                    .padding(top = TvDimens.SafeVertical + 24.dp, bottom = TvDimens.SafeVertical),
            ) {
                Column(Modifier.padding(start = TvDimens.SafeHorizontal).widthIn(max = 600.dp)) {
                    Text(
                        title,
                        style = MaterialTheme.typography.displaySmall,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (facts.isNotEmpty()) {
                        Text(
                            facts,
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(top = 8.dp),
                        )
                    }
                    if (genres.isNotEmpty()) {
                        Text(
                            genres.take(4).joinToString("  ·  "),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                    }
                    description?.let {
                        Text(
                            it,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.85f),
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(top = 14.dp),
                        )
                    }
                }
                FlowRow(
                    modifier = Modifier
                        .padding(start = TvDimens.SafeHorizontal, top = 24.dp, end = TvDimens.SafeHorizontal)
                        // Back on the buttons, the whole header shows again, title included.
                        .onFocusChanged { if (it.hasFocus) scope.launch { scroll.animateScrollTo(0) } },
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    val playLabel = when {
                        state.movieLayout && state.started -> stringResource(MR.strings.tvui_resume)
                        state.movieLayout || resume == null -> stringResource(MR.strings.media_play)
                        state.started -> stringResource(
                            MR.strings.media_resume,
                            episodeLabel(resume.season, resume.number),
                        )
                        else -> stringResource(
                            MR.strings.media_play_episode,
                            episodeLabel(resume.season, resume.number),
                        )
                    }
                    TvButton(
                        label = playLabel,
                        icon = MaterialSymbols.RoundedFilled.PlayArrow,
                        onClick = { actions.onPlay(resume) },
                        onLongClick = resume?.let { { actions.onSources(it) } },
                        enabled = resume != null,
                        accent = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.focusRequester(playFocus),
                    )
                    if (state.kind == MediaKind.ANIME && state.watchChoices.isNotEmpty()) {
                        val from = state.watchChoices.firstOrNull { it.key == state.watchFrom }?.name
                            ?: stringResource(MR.strings.media_watch_all_sources)
                        TvButton(
                            label = switching?.let { stringResource(MR.strings.media_watch_switching, it) }
                                ?: stringResource(MR.strings.media_watching_from, from),
                            icon = null,
                            trailingIcon = MaterialSymbols.Rounded.KeyboardArrowDown,
                            onClick = { if (switching == null) choosingSource = true },
                        )
                    }
                    TvButton(
                        label = stringResource(MR.strings.label_sources),
                        icon = MaterialSymbols.Rounded.Hub,
                        onClick = { resume?.let(actions.onSources) },
                        enabled = resume != null,
                    )
                    if (state.showsSubDub) {
                        val dub = state.category == "dub"
                        TvButton(
                            label = stringResource(if (dub) MR.strings.media_dub else MR.strings.media_sub),
                            icon = null,
                            onClick = { actions.onDub(!dub) },
                        )
                    }
                    TvButton(
                        label = stringResource(
                            if (state.favorite) MR.strings.in_library else MR.strings.add_to_library,
                        ),
                        icon = if (state.favorite) MaterialSymbols.Rounded.Check else MaterialSymbols.Rounded.Add,
                        onClick = actions.onToggleFavorite,
                        modifier = Modifier.focusRequester(libraryFocus),
                    )
                    TvButton(
                        label = stringResource(
                            if (state.tracks.isEmpty()) MR.strings.media_track_add else MR.strings.media_track_tracking,
                        ),
                        icon = MaterialSymbols.Rounded.Sync,
                        onClick = actions.onTrack,
                    )
                }
                if (seasonRow != null) {
                    SeasonChips(
                        labels = (seasonRow.list.seasons + seasonRow.list.extras).map { it to it.label },
                        selected = { it.id == seasonRow.current },
                        onSelect = actions.onAnimeSeason,
                    )
                } else if (!state.movieLayout && state.seasons.size > 1) {
                    SeasonChips(
                        labels = state.seasons.map { it to stringResource(MR.strings.media_season, formatNumber(it)) },
                        selected = { it == state.shownSeason },
                        onSelect = actions.onSourceSeason,
                    )
                }
                if (episodes.isNotEmpty()) {
                    Text(
                        stringResource(MR.strings.tvui_episodes),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(start = TvDimens.SafeHorizontal, top = 24.dp),
                    )
                    val listState = rememberLazyListState()
                    LaunchedEffect(state.shownSeason) {
                        val index = episodes.indexOfFirst { it.url == resume?.url }
                        if (index > 0) listState.scrollToItem(index)
                    }
                    LazyRow(
                        state = listState,
                        modifier = Modifier.focusRestorer(),
                        contentPadding = PaddingValues(
                            start = TvDimens.SafeHorizontal,
                            end = TvDimens.SafeHorizontal,
                            top = 20.dp,
                            bottom = 24.dp,
                        ),
                        horizontalArrangement = Arrangement.spacedBy(TvDimens.CardGap),
                    ) {
                        items(episodes, key = { it.url }) { row ->
                            EpisodeCard(
                                row = row,
                                fallback = backdrop ?: cover,
                                onClick = { actions.onPlay(row) },
                                onLongClick = { actions.onSources(row) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun <T> SeasonChips(labels: List<Pair<T, String>>, selected: (T) -> Boolean, onSelect: (T) -> Unit) {
    LazyRow(
        modifier = Modifier.padding(top = 22.dp).focusRestorer(),
        contentPadding = PaddingValues(horizontal = TvDimens.SafeHorizontal, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        items(labels) { (value, label) ->
            val isSelected = selected(value)
            FilterChip(
                selected = isSelected,
                onClick = { onSelect(value) },
                colors = FilterChipDefaults.colors(
                    selectedContainerColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.35f),
                    selectedContentColor = MaterialTheme.colorScheme.onSurface,
                    focusedSelectedContainerColor = MaterialTheme.colorScheme.onSurface,
                    focusedSelectedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
                ),
            ) {
                Text(label, style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}

@Composable
private fun EpisodeCard(row: EpisodeRow, fallback: String?, onClick: () -> Unit, onLongClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    Column(Modifier.width(TvDimens.EpisodeWidth)) {
        Card(
            onClick = onClick,
            onLongClick = onLongClick,
            interactionSource = interaction,
            modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f),
            shape = CardDefaults.shape(RoundedCornerShape(10.dp)),
            colors = CardDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceVariant),
            scale = CardDefaults.scale(focusedScale = 1.1f),
            border = tvFocusBorder(),
            glow = tvFocusGlow(MaterialTheme.colorScheme.primary),
        ) {
            Box(Modifier.fillMaxSize()) {
                AsyncImage(
                    model = row.still ?: fallback,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize().alpha(if (row.seen) 0.55f else 1f),
                )
                Text(
                    text = "E${formatNumber(row.number)}",
                    style = MaterialTheme.typography.labelLarge,
                    color = Color.White,
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(8.dp)
                        .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                )
                if (row.seen) {
                    Icon(
                        MaterialSymbols.RoundedFilled.CheckCircle,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(8.dp)
                            .size(24.dp)
                            .background(Color.Black.copy(alpha = 0.5f), CircleShape),
                    )
                }
                if (row.progress > 0f) TvProgressBar(row.progress)
            }
        }
        Text(
            text = row.title?.ifBlank { null } ?: "Episode ${formatNumber(row.number)}",
            style = MaterialTheme.typography.bodyMedium,
            color = if (focused) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 14.dp),
        )
        val sub = listOfNotNull(
            remainingText(row.positionMs, row.durationMs) ?: row.durationMs.takeIf {
                it > 0
            }?.let { "${it / 60_000}m" },
            row.rating?.let { stringResource(MR.strings.tvui_rating, "%.1f".format(it)) },
        ).joinToString("  ·  ")
        if (sub.isNotEmpty()) {
            Text(
                sub,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
        }
        Spacer(Modifier.height(4.dp))
    }
}
