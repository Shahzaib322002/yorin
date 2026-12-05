package mihon.feature.tv

import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Border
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
import coil3.compose.SubcomposeAsyncImage
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.seasons.AnimeSeason
import mihon.feature.media.seasons.AnimeSeasonRowModel
import mihon.feature.media.switcher.WatchChoice
import mihon.feature.media.ui.detail.EpisodeRow
import mihon.feature.media.ui.detail.MediaDetailViewModel
import mihon.feature.media.ui.detail.SeasonCard
import mihon.feature.media.ui.detail.SeasonCards
import mihon.feature.media.ui.detail.seasonLabel
import mihon.feature.media.ui.library.episodeLabel
import mihon.feature.media.ui.library.formatNumber
import mihon.feature.media.ui.library.remainingText
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.automirroredroundedfilled.ViewList
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.Movie
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.roundedfilled.CheckCircle
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import mihon.icons.materialsymbols.roundedfilled.ViewModule
import shiori.domain.media.model.MediaKind
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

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
    /** "Not right? Choose another" for the title's automatic AniList match. */
    val onChooseAnother: () -> Unit = {},
    /** "Move to Anime", for a library title saved as TV or a movie that is anime. */
    val onMoveToAnime: () -> Unit = {},
    /** Opens the YouTube trailer with this id. */
    val onTrailer: (String) -> Unit = {},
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
        val logo = info?.cinemeta?.logo
        val trailer = (state.trailer ?: info?.tmdb?.trailerYoutube).takeIf { state.kind != MediaKind.ANIME }
        val cast = info?.tmdb?.cast.orEmpty().map { TvCastMember(it.name, it.character, it.profile) }
            .ifEmpty { anilist?.characters.orEmpty().map { TvCastMember(it.person.name, it.role, it.person.image) } }
            .ifEmpty { info?.cinemeta?.cast.orEmpty().map { TvCastMember(it, null, null) } }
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
                    TvTitleMark(title, logo)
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
                        if (state.matchNote != null) {
                            TvButton(
                                label = stringResource(MR.strings.media_match_choose_another),
                                icon = null,
                                onClick = actions.onChooseAnother,
                            )
                        }
                    }
                    TvButton(
                        label = stringResource(MR.strings.tvui_where_to_watch),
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
                    if (state.offersMoveToAnime) {
                        TvButton(
                            label = stringResource(MR.strings.media_move_to_anime),
                            icon = null,
                            onClick = actions.onMoveToAnime,
                        )
                    }
                    TvButton(
                        label = stringResource(
                            if (state.tracks.isEmpty()) MR.strings.media_track_add else MR.strings.media_track_tracking,
                        ),
                        icon = MaterialSymbols.Rounded.Sync,
                        onClick = actions.onTrack,
                    )
                    if (trailer != null) {
                        TvButton(
                            label = stringResource(MR.strings.media_trailer),
                            icon = MaterialSymbols.Rounded.Movie,
                            onClick = { actions.onTrailer(trailer) },
                        )
                    }
                }
                if (seasonRow != null) {
                    SeasonChips(
                        labels = (seasonRow.list.seasons + seasonRow.list.extras).map { it to it.label },
                        selected = { it.id == seasonRow.current },
                        onSelect = actions.onAnimeSeason,
                    )
                } else if (!state.movieLayout && state.seasons.size > 1) {
                    TvSeasonRow(
                        cards = SeasonCards.cards(state.episodes, info?.tmdb?.seasonPosters.orEmpty(), cover),
                        selected = state.shownSeason,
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
                if (cast.isNotEmpty()) TvCastRow(cast)
            }
        }
    }
}

private class TvCastMember(val name: String, val role: String?, val image: String?)

/**
 * The title as its logo (the transparent wordmark Stremio shows), else as large text; the text also stands in
 * while the logo loads and when it fails.
 */
@Composable
private fun TvTitleMark(title: String, logo: String?) {
    val text: @Composable () -> Unit = {
        Text(
            title,
            style = MaterialTheme.typography.displaySmall,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
    if (logo == null) return text()
    SubcomposeAsyncImage(
        model = logo,
        contentDescription = title,
        contentScale = ContentScale.Fit,
        alignment = Alignment.CenterStart,
        loading = { text() },
        error = { text() },
        modifier = Modifier.widthIn(max = 460.dp).heightIn(max = 130.dp),
    )
}

/** Cast photos with name and role; focusable so the remote can scroll down to them. */
@Composable
private fun TvCastRow(cast: List<TvCastMember>) {
    Text(
        stringResource(MR.strings.media_tab_cast),
        style = MaterialTheme.typography.titleMedium,
        modifier = Modifier.padding(start = TvDimens.SafeHorizontal, top = 24.dp),
    )
    LazyRow(
        modifier = Modifier.focusRestorer(),
        contentPadding = PaddingValues(horizontal = TvDimens.SafeHorizontal, vertical = 20.dp),
        horizontalArrangement = Arrangement.spacedBy(TvDimens.CardGap),
    ) {
        items(cast.take(20)) { member ->
            val interaction = remember { MutableInteractionSource() }
            val focused by interaction.collectIsFocusedAsState()
            val colors = MaterialTheme.colorScheme
            Column(Modifier.width(CastWidth), horizontalAlignment = Alignment.CenterHorizontally) {
                Card(
                    onClick = {},
                    interactionSource = interaction,
                    modifier = Modifier.size(CastWidth),
                    shape = CardDefaults.shape(CircleShape),
                    colors = CardDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceVariant),
                    scale = CardDefaults.scale(focusedScale = 1.1f),
                    border = CardDefaults.border(
                        focusedBorder = Border(BorderStroke(3.dp, colors.onSurface), shape = CircleShape),
                    ),
                    glow = tvFocusGlow(MaterialTheme.colorScheme.primary),
                ) {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        if (member.image != null) {
                            AsyncImage(
                                model = member.image,
                                contentDescription = null,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Text(
                                member.name.split(' ').mapNotNull { it.firstOrNull()?.uppercase() }.take(2)
                                    .joinToString(""),
                                style = MaterialTheme.typography.titleLarge,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
                Text(
                    member.name,
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (focused) colors.onSurface else colors.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 12.dp),
                )
                member.role?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.75f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

private val CastWidth = 110.dp

/**
 * A show's seasons as poster cards (the open one outlined in the accent, the focused one lifted) or as chips; the
 * last item switches between them, the same app-wide choice as the phone's.
 */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun TvSeasonRow(cards: List<SeasonCard>, selected: Double?, onSelect: (Double) -> Unit) {
    val preference = LocalContext.current.appGraph.mediaPreferences.seasonCards
    val asCards by preference.collectAsState()
    val toggle: @Composable () -> Unit = {
        FilterChip(
            selected = false,
            onClick = { preference.set(!asCards) },
            leadingIcon = {
                Icon(
                    if (asCards) {
                        MaterialSymbols.AutoMirroredRoundedFilled.ViewList
                    } else {
                        MaterialSymbols.RoundedFilled.ViewModule
                    },
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
            },
            colors = FilterChipDefaults.colors(
                focusedContainerColor = MaterialTheme.colorScheme.onSurface,
                focusedContentColor = MaterialTheme.colorScheme.inverseOnSurface,
            ),
        ) {
            Text(
                stringResource(if (asCards) MR.strings.media_seasons_as_tabs else MR.strings.media_seasons_as_cards),
                style = MaterialTheme.typography.labelLarge,
            )
        }
    }
    if (!asCards) {
        SeasonChips(
            labels = cards.map { it.season to seasonLabel(it.season) },
            selected = { it == selected },
            onSelect = onSelect,
            trailing = toggle,
        )
        return
    }
    val listState = rememberLazyListState()
    LaunchedEffect(Unit) {
        val index = cards.indexOfFirst { it.season == selected }
        if (index > 0) listState.scrollToItem(index - 1)
    }
    LazyRow(
        state = listState,
        modifier = Modifier.padding(top = 22.dp).focusRestorer(),
        contentPadding = PaddingValues(horizontal = TvDimens.SafeHorizontal, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(TvDimens.CardGap),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items(cards, key = { it.season }) { card ->
            TvSeasonCard(card, card.season == selected) { onSelect(card.season) }
        }
        item(key = "toggle") { toggle() }
    }
}

@Composable
private fun TvSeasonCard(card: SeasonCard, selected: Boolean, onClick: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(10.dp)
    Column(Modifier.width(SeasonCardWidth)) {
        Card(
            onClick = onClick,
            interactionSource = interaction,
            modifier = Modifier.fillMaxWidth().aspectRatio(2f / 3f),
            shape = CardDefaults.shape(shape),
            colors = CardDefaults.colors(containerColor = colors.surfaceVariant),
            scale = CardDefaults.scale(focusedScale = 1.08f),
            border = CardDefaults.border(
                border = if (selected) Border(BorderStroke(3.dp, colors.primary), shape = shape) else Border.None,
                focusedBorder = Border(BorderStroke(3.dp, colors.onSurface), shape = shape),
            ),
            glow = tvFocusGlow(colors.primary),
        ) {
            AsyncImage(
                model = card.poster,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Text(
            seasonLabel(card.season),
            style = MaterialTheme.typography.titleSmall,
            color = when {
                focused -> colors.onSurface
                selected -> colors.primary
                else -> colors.onSurfaceVariant
            },
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 12.dp),
        )
        Text(
            pluralStringResource(MR.plurals.media_episode_count, card.episodes, card.episodes),
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
            maxLines = 1,
        )
    }
}

private val SeasonCardWidth = 120.dp

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun <T> SeasonChips(
    labels: List<Pair<T, String>>,
    selected: (T) -> Boolean,
    onSelect: (T) -> Unit,
    trailing: (@Composable () -> Unit)? = null,
) {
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
        if (trailing != null) item(key = "trailing") { trailing() }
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
