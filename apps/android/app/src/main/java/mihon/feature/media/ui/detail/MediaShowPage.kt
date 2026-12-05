package mihon.feature.media.ui.detail

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.surfaceColorAtElevation
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableIntState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.components.AppBarActions
import eu.kanade.presentation.components.AppBarTitle
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive
import mihon.app.di.appGraph
import mihon.feature.media.core.AniListShowClient
import mihon.feature.media.core.ShowCharacter
import mihon.feature.media.core.ShowPerson
import mihon.feature.media.core.ShowRelation
import mihon.feature.media.download.MediaDownloadItem
import mihon.feature.media.download.ui.MovieDownloadButton
import mihon.feature.media.seasons.AnimeSeasonRowActions
import mihon.feature.media.seasons.AnimeSeasonRowModel
import mihon.feature.media.seasons.animeSeasonItems
import mihon.feature.media.tracking.tv.TvRec
import mihon.feature.media.ui.library.remainingText
import mihon.feature.titles.TitleKind
import mihon.feature.titles.rememberTitleAliasState
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.CalendarMonth
import mihon.icons.materialsymbols.rounded.Check
import mihon.icons.materialsymbols.rounded.DoneAll
import mihon.icons.materialsymbols.rounded.Favorite
import mihon.icons.materialsymbols.rounded.HourglassEmpty
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.NewReleases
import mihon.icons.materialsymbols.rounded.Person
import mihon.icons.materialsymbols.rounded.Public
import mihon.icons.materialsymbols.rounded.Schedule
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.rounded.VideoLibrary
import mihon.icons.materialsymbols.roundedfilled.Brush
import mihon.icons.materialsymbols.roundedfilled.Favorite
import shiori.domain.media.model.MediaKind
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource

/**
 * Where the list is, how tall the top bar is, whether the tab bar is pinned under it, and the tab bar's index in the
 * list (kept so a pinned bar can scroll back to it).
 */
class ShowScope(
    val listState: LazyListState,
    val barHeight: Dp,
    val tabsPinned: Boolean,
    val tabsIndex: MutableIntState,
)

/** The tab bar's tabs and selection, which the scaffold also draws pinned under the top bar. */
class ShowTabs(val tabs: List<ShowTab>, val selected: ShowTab, val onSelect: (ShowTab) -> Unit)

const val TABS_KEY = "tabs"

/**
 * The show page frame, as on the manga page: the theme background, a list that starts at the very top so the header
 * art runs behind the status bar, and a top bar (back, the title once scrolled, the overflow [menu]) that turns opaque
 * once the list moves. The tab bar scrolls with the list and pins under the top bar.
 */
@Composable
fun ShowScaffold(
    title: String,
    onBack: () -> Unit,
    menu: List<AppBar.AppBarAction>,
    tabs: ShowTabs?,
    content: LazyListScope.(ShowScope) -> Unit,
) {
    val listState = rememberLazyListState()
    val density = LocalDensity.current
    val coroutines = rememberCoroutineScope()
    var barHeightPx by remember { mutableIntStateOf(0) }
    val tabsIndex = remember { mutableIntStateOf(-1) }
    val barHeight = with(density) { barHeightPx.toDp() }.takeIf { barHeightPx > 0 }
        ?: (WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + 64.dp)
    // The title shows once the header's title has gone under the bar, not only once the whole header has.
    val headerGone by remember(barHeightPx) {
        derivedStateOf {
            listState.firstVisibleItemIndex > 0 ||
                listState.layoutInfo.visibleItemsInfo.firstOrNull()
                    ?.let { listState.firstVisibleItemScrollOffset > it.size - barHeightPx * 2 } == true
        }
    }
    val scrolled by remember { derivedStateOf { headerGone || listState.firstVisibleItemScrollOffset > 0 } }
    val titleAlpha by animateFloatAsState(if (headerGone) 1f else 0f, label = "showTitle")
    val barAlpha by animateFloatAsState(if (scrolled) 1f else 0f, label = "showBar")
    val tabsPinned by remember(barHeightPx) {
        derivedStateOf {
            val tabsItem = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == TABS_KEY }
            when {
                tabsItem != null -> tabsItem.offset < barHeightPx
                tabsIndex.intValue < 0 -> false
                else -> listState.firstVisibleItemIndex > tabsIndex.intValue
            }
        }
    }
    val barColor = MaterialTheme.colorScheme.surfaceColorAtElevation(3.dp)
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(bottom = 120.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            content(ShowScope(listState, barHeight, tabsPinned, tabsIndex))
        }
        if (tabs != null && tabs.tabs.size > 1 && tabsPinned) {
            Box(Modifier.padding(top = barHeight)) {
                ShowTabBar(
                    tabs = tabs.tabs,
                    selected = tabs.selected,
                    onSelect = { tab ->
                        tabs.onSelect(tab)
                        val index = tabsIndex.intValue
                        if (index >= 0) coroutines.launch { listState.scrollToItem(index, -barHeightPx) }
                    },
                    background = barColor,
                )
            }
        }
        AppBar(
            titleContent = { AppBarTitle(title, modifier = Modifier.alpha(titleAlpha)) },
            modifier = Modifier.onSizeChanged { barHeightPx = it.height },
            backgroundColor = barColor.copy(alpha = barAlpha),
            navigateUp = onBack,
            actions = { if (menu.isNotEmpty()) AppBarActions(menu) },
        )
    }
}

/** The tab bar in the list; while it is pinned the scaffold draws the copy under the top bar instead. */
fun LazyListScope.showTabs(scope: ShowScope, tabs: ShowTabs) {
    if (tabs.tabs.size < 2) return
    item(key = TABS_KEY) {
        scope.listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == TABS_KEY }?.let {
            scope.tabsIndex.intValue = it.index
        }
        Box(Modifier.alpha(if (scope.tabsPinned) 0f else 1f)) {
            ShowTabBar(tabs.tabs, tabs.selected, tabs.onSelect, background = Color.Transparent)
        }
    }
}

/** The menu and tile callbacks the page reports back to the screen. */
class ShowPageActions(
    val onBack: () -> Unit,
    val onToggleFavorite: () -> Unit,
    val onEditCategories: () -> Unit,
    val onShare: () -> Unit,
    val onWebView: () -> Unit,
    val onOpenBrowser: () -> Unit,
    val onTrailer: (String) -> Unit,
    val onRefresh: () -> Unit,
    val onMarkAll: (Boolean) -> Unit,
    val onOpenTracking: () -> Unit,
    val onOpenRelation: (ShowRelation) -> Unit,
    val onOpenRec: (TvRec) -> Unit,
    val onPlay: (EpisodeRow?) -> Unit,
    val onPicker: (EpisodeRow) -> Unit,
    /** "Match with AniList", for a source's anime without a known AniList entry. */
    val onMatchAniList: (() -> Unit)? = null,
    /** "Recommend to a friend", while signed in to a Yorin account. */
    val onRecommend: (() -> Unit)? = null,
    /** "Move to Anime", for a library title saved as TV or a movie that is anime. */
    val onMoveToAnime: (() -> Unit)? = null,
)

/**
 * The source's show page in its kind's identity: anime and TV get the manga-style header and Episodes; movies get
 * the cinematic header, one big Play and More like this (see docs/media-detail-v2.md).
 */
@Composable
fun ShowPage(
    state: MediaDetailViewModel.State,
    fallbackTitle: String?,
    fallbackCover: String?,
    actions: ShowPageActions,
    resolving: Long?,
    episodeActions: EpisodesTabActions,
    searchOpen: Boolean,
    selectedTab: String,
    onSelectTab: (ShowTab) -> Unit,
    seasonRow: AnimeSeasonRowModel?,
    seasonActions: AnimeSeasonRowActions,
    downloads: Map<Long, MediaDownloadItem> = emptyMap(),
    /** The add-on or server downloads come from, once chosen. */
    downloadSource: String? = null,
    /** The selected episodes' URLs while selecting, else null. */
    selection: Set<String>? = null,
) {
    val kind = state.showKind
    val movie = state.movieLayout
    val detail = state.detail
    val info = state.info
    val anilist = info?.anilist
    val tmdb = info?.tmdb
    val sourceTitle = detail?.item?.title?.ifBlank { null } ?: state.media?.title ?: fallbackTitle.orEmpty()
    // English titles are cached under the library title
    val titles by rememberTitleAliasState()
    val aliasKind = TitleKind.ANIME.takeIf { kind == ShowKind.ANIME }
    val aliasTitle = state.media?.title ?: sourceTitle
    val title = titles.display(aliasTitle, aliasKind).takeIf { it != aliasTitle } ?: sourceTitle
    val otherName = titles.otherName(aliasTitle, aliasKind)
    val cover = detail?.item?.cover ?: state.media?.thumbnailUrl ?: fallbackCover
    val backdrop = anilist?.banner ?: info?.cinemeta?.background ?: state.media?.backgroundUrl
    val trailer = state.trailer ?: tmdb?.trailerYoutube
    val characters = anilist?.characters.orEmpty().ifEmpty {
        tmdb?.cast.orEmpty().map { ShowCharacter(ShowPerson(it.id, it.name, it.profile), it.character, null) }
    }
    val castNames = info?.cinemeta?.cast.orEmpty()
    val relations = remember(anilist) { AniListShowClient.watchable(anilist?.relations.orEmpty()) }
    val tabs = buildList {
        if (!movie) add(ShowTab.EPISODES)
        if (kind != ShowKind.ANIME) add(ShowTab.MORE_LIKE_THIS)
        if (characters.isNotEmpty() || castNames.isNotEmpty()) add(ShowTab.CAST)
        if (relations.isNotEmpty()) add(ShowTab.RELATIONS)
        add(ShowTab.DETAILS)
    }
    val selected = ShowTab.valueOf(selectedTab).takeIf { it in tabs } ?: tabs.first()
    val showTabs = ShowTabs(tabs, selected, onSelectTab)
    var castExpanded by rememberSaveable { mutableStateOf(false) }
    val rows = remember(
        state.episodes,
        state.season,
        state.info,
        state.sourceExtras,
        state.display,
        state.query,
        state.franchise,
    ) {
        EpisodeDisplay.apply(state.decorated(), state.display, state.query)
    }
    val genres = anilist?.genres.orEmpty().ifEmpty { info?.cinemeta?.genres.orEmpty() }
        .ifEmpty { detail?.genres.orEmpty().ifEmpty { detail?.item?.genres.orEmpty() } }
    val recs = rememberMoreLikeThis(state, kind)
    val menu = showMenu(state, kind, actions)

    ShowScaffold(title = title, onBack = actions.onBack, menu = menu, tabs = showTabs) { scope ->
        item(key = "header") {
            ShowHero(
                kind = kind,
                title = title,
                subtitle = otherName,
                cover = cover,
                backdrop = backdrop,
                facts = when {
                    movie -> movieFacts(state)
                    kind == ShowKind.ANIME && !state.fromStremio -> animeFacts(state)
                    else -> tvFacts(state)
                },
                // A movie's ratings sit in the pills under the header.
                rating = info?.rating.takeUnless { movie },
                topPadding = scope.barHeight,
            )
        }
        if (movie) {
            movieItems(state, actions, downloads, downloadSource, episodeActions)
            // An anime film that is one of a franchise's extras switches back from here.
            animeSeasonItems(seasonRow, seasonActions)
        }
        item(key = "actions") { ShowActionRow(actionTiles(state, kind, trailer, actions)) }
        if (state.offersMoveToAnime && actions.onMoveToAnime != null) {
            item(key = "moveToAnime") { MoveToAnimeLine(actions.onMoveToAnime) }
        }
        (detail?.description?.ifBlank { null } ?: anilist?.description)?.let { description ->
            item(key = "description") { ShowDescription(description) }
        }
        if (genres.isNotEmpty()) item(key = "genreChips") { GenreChips(genres) }
        item(key = "tabsGap") { Box(Modifier.height(14.dp)) }
        showTabs(scope, showTabs)
        if (selected == ShowTab.EPISODES) animeSeasonItems(seasonRow, seasonActions)
        when (selected) {
            ShowTab.EPISODES -> episodeItems(
                EpisodesTabModel(
                    rows = rows,
                    total = state.visibleEpisodes.size,
                    seasons = SeasonCards.cards(state.episodes, info?.tmdb?.seasonPosters.orEmpty(), cover),
                    season = state.shownSeason,
                    dubAvailable = state.dubAvailable,
                    dub = state.category == "dub",
                    loading = state.loading,
                    display = state.display,
                    query = state.query,
                    searchOpen = searchOpen,
                    fallbackStill = backdrop ?: cover,
                    downloads = downloads,
                    selection = selection,
                ),
                episodeActions,
            )
            ShowTab.MORE_LIKE_THIS -> moreLikeItems(recs, actions.onOpenRec)
            ShowTab.CAST -> castItems(characters, castNames, castExpanded) { castExpanded = true }
            ShowTab.RELATIONS -> relationItems(relations, resolving, actions.onOpenRelation)
            ShowTab.DETAILS -> detailItems(detail, info, state.sourceName)
        }
    }
}

/** Under the movie header: tagline, ratings and the big Play / Resume. */
private fun LazyListScope.movieItems(
    state: MediaDetailViewModel.State,
    actions: ShowPageActions,
    downloads: Map<Long, MediaDownloadItem>,
    downloadSource: String?,
    episodeActions: EpisodesTabActions,
) {
    val info = state.info
    info?.tmdb?.tagline?.let { item(key = "tagline") { Tagline(it) } }
    val ratings = listOfNotNull(
        info?.anilist?.rating?.let { it to "AniList" },
        info?.cinemeta?.imdbRating?.let { it to "IMDb" },
        info?.tmdb?.rating?.let { it to "TMDB" },
    )
    if (ratings.isNotEmpty()) item(key = "ratings") { RatingPills(ratings) }
    if (state.showsSubDub) {
        item(key = "subdub") {
            Box(Modifier.fillMaxWidth().padding(top = 12.dp), contentAlignment = Alignment.Center) {
                SubDubToggle(dub = state.category == "dub", onDub = episodeActions.onDub)
            }
        }
    }
    item(key = "play") {
        val resume = state.resume
        val left = resume?.takeIf { !it.seen }?.let { remainingText(it.positionMs, it.durationMs) }
        MoviePlayButton(
            label = stringResource(if (left != null) MR.strings.action_resume else MR.strings.media_play),
            caption = when {
                left != null -> stringResource(MR.strings.media_time_left, left)
                resume?.seen == true -> stringResource(MR.strings.media_watched_movie)
                else -> null
            },
            progress = resume?.progress ?: 0f,
            onClick = { actions.onPlay(resume) },
            onLongClick = { resume?.let(actions.onPicker) },
        )
    }
    val movie = state.resume ?: return
    item(key = "download") {
        MovieDownloadButton(
            item = movie.id?.let { downloads[it] },
            source = downloadSource,
            onDownload = { episodeActions.onDownload(movie) },
            onChooseSource = { episodeActions.onChooseDownload(movie) },
            onAction = { episodeActions.onDownloadAction(movie, it) },
        )
    }
}

/** Library, Tracking, Trailer (Movies & TV, when there is one) and WebView, as on the manga page. */
@Composable
private fun actionTiles(
    state: MediaDetailViewModel.State,
    kind: ShowKind,
    trailer: String?,
    actions: ShowPageActions,
): List<ShowAction> = buildList {
    add(
        ShowAction(
            label = stringResource(if (state.favorite) MR.strings.in_library else MR.strings.add_to_library),
            icon = if (state.favorite) MaterialSymbols.RoundedFilled.Favorite else MaterialSymbols.Rounded.Favorite,
            filled = state.favorite,
            onLongClick = actions.onEditCategories.takeIf { state.favorite },
            onClick = actions.onToggleFavorite,
        ),
    )
    val count = state.tracks.size
    add(
        ShowAction(
            label = if (count == 0) {
                stringResource(MR.strings.manga_tracking_tab)
            } else {
                pluralStringResource(MR.plurals.num_trackers, count, count)
            },
            icon = if (count == 0) MaterialSymbols.Rounded.Sync else MaterialSymbols.Rounded.Check,
            filled = count > 0,
            onClick = actions.onOpenTracking,
        ),
    )
    if (trailer != null && kind != ShowKind.ANIME) {
        add(
            ShowAction(
                label = stringResource(MR.strings.media_trailer),
                icon = MaterialSymbols.Rounded.SmartDisplay,
                onClick = { actions.onTrailer(trailer) },
            ),
        )
    }
    add(
        ShowAction(
            label = stringResource(MR.strings.action_web_view),
            icon = MaterialSymbols.Rounded.Public,
            onLongClick = actions.onOpenBrowser,
            onClick = actions.onWebView,
        ),
    )
}

/** The top bar's overflow menu, in the manga menu's order where it applies. */
@Composable
private fun showMenu(
    state: MediaDetailViewModel.State,
    kind: ShowKind,
    actions: ShowPageActions,
): List<AppBar.AppBarAction> {
    val allSeen = state.episodes.isNotEmpty() && state.episodes.all { it.seen }
    val markLabel = when {
        state.movieLayout && allSeen -> MR.strings.media_mark_unwatched
        state.movieLayout -> MR.strings.media_mark_watched
        allSeen -> MR.strings.media_mark_all_unwatched
        else -> MR.strings.media_mark_all_watched
    }
    return buildList {
        add(AppBar.OverflowAction(stringResource(MR.strings.media_refresh), onClick = actions.onRefresh))
        if (state.episodes.isNotEmpty()) {
            add(AppBar.OverflowAction(stringResource(markLabel), onClick = { actions.onMarkAll(!allSeen) }))
        }
        if (state.favorite) {
            add(
                AppBar.OverflowAction(
                    stringResource(MR.strings.action_edit_categories),
                    onClick = actions.onEditCategories,
                ),
            )
        }
        add(AppBar.OverflowAction(stringResource(MR.strings.manga_tracking_tab), onClick = actions.onOpenTracking))
        val match = actions.onMatchAniList
        if (match != null && state.kind == MediaKind.ANIME && state.info != null && !state.anilistLinked) {
            add(AppBar.OverflowAction(stringResource(MR.strings.media_match_anilist), onClick = match))
        }
        add(AppBar.OverflowAction(stringResource(MR.strings.action_share), onClick = actions.onShare))
        actions.onRecommend?.let {
            add(AppBar.OverflowAction(stringResource(MR.strings.account_recommend), onClick = it))
        }
        add(AppBar.OverflowAction(stringResource(MR.strings.action_open_in_browser), onClick = actions.onOpenBrowser))
    }
}

/** "More like this": TMDB's recommendations from the details, else TMDB / Trakt by id; null while loading. */
@Composable
private fun rememberMoreLikeThis(state: MediaDetailViewModel.State, kind: ShowKind): List<TvRec>? {
    val context = LocalContext.current
    val recommendations = remember { context.appGraph.tvRecommendations }
    val info = state.info
    val ids = buildMap {
        info?.cinemeta?.imdbId?.takeIf { it.startsWith("tt") }?.let { put("imdb", it) }
        (info?.tmdb?.tmdbId ?: state.detail?.tmdbId)?.let { put("tmdb", it.toString()) }
    }
    val mediaKind = if (kind == ShowKind.MOVIE) MediaKind.MOVIE else MediaKind.TV
    val waiting = state.info == null || state.infoLoading
    val recs by produceState<List<TvRec>?>(null, kind, waiting, ids, info?.tmdb) {
        if (kind == ShowKind.ANIME) {
            value = emptyList()
            return@produceState
        }
        if (waiting) return@produceState
        value = info?.tmdb?.recommendations?.takeIf { it.isNotEmpty() }
            ?: if (ids.isEmpty()) emptyList() else recommendations.moreLikeThis(mediaKind, ids)
    }
    return recs
}

@Composable
private fun animeFacts(state: MediaDetailViewModel.State): List<ShowFact> {
    val anilist = state.info?.anilist
    val detail = state.detail
    val episodes = anilist?.episodes ?: state.episodes.size.takeIf { it > 0 }
    val firstLine = listOfNotNull(
        (anilist?.seasonYear ?: detail?.item?.year)?.toString(),
        AniListShowClient.humanize(anilist?.format)
            ?: detail?.item?.type?.takeIf { it.length > 2 }?.replaceFirstChar { it.uppercase() },
        episodes?.let { pluralStringResource(MR.plurals.media_episode_count, it, it) },
    ).joinToString(" · ")
    val status = AniListShowClient.humanize(anilist?.status) ?: detail?.status?.takeIf { it != "unknown" }
    val studio = anilist?.studios?.firstOrNull() ?: detail?.studios?.firstOrNull()
    val season = state.seasonHeader?.let { header ->
        val text = stringResource(MR.strings.media_anime_season_of, header.number, header.total)
        header.part?.let { "$text · ${stringResource(MR.strings.media_anime_season_part, it)}" } ?: text
    }
    return listOfNotNull(
        season?.let { ShowFact(MaterialSymbols.Rounded.VideoLibrary, it) },
        firstLine.ifEmpty { null }?.let { ShowFact(MaterialSymbols.Rounded.CalendarMonth, it) },
        status?.let { ShowFact(statusIcon(anilist?.status ?: detail?.status), it) },
        studio?.let { ShowFact(MaterialSymbols.RoundedFilled.Brush, it) },
    )
}

@Composable
private fun tvFacts(state: MediaDetailViewModel.State): List<ShowFact> {
    val meta = state.info?.cinemeta
    val tmdb = state.info?.tmdb
    val detail = state.detail
    val seasons = state.seasons.count { it > 0 }
    val episodes = state.episodes.size
    val years = listOfNotNull(meta?.releaseInfo ?: detail?.item?.year?.toString(), tmdb?.certification)
        .joinToString(" · ")
    val counts = listOfNotNull(
        seasons.takeIf { it > 1 }?.let { pluralStringResource(MR.plurals.media_season_count, it, it) },
        episodes.takeIf { it > 0 }?.let { pluralStringResource(MR.plurals.media_episode_count, it, it) },
    ).joinToString(" · ")
    val status = detail?.status?.takeIf { it.isNotBlank() && it != "unknown" }
    val network = tmdb?.networks?.firstOrNull() ?: detail?.studios?.firstOrNull()
    val runtime = tmdb?.runtimeMinutes?.let { stringResource(MR.strings.media_minutes, it) } ?: meta?.runtime
    return listOfNotNull(
        years.ifEmpty { null }?.let { ShowFact(MaterialSymbols.Rounded.CalendarMonth, it) },
        counts.ifEmpty { null }?.let { ShowFact(MaterialSymbols.Rounded.VideoLibrary, it) },
        status?.let { ShowFact(statusIcon(it), it.replaceFirstChar { c -> c.uppercase() }) },
        network?.let { ShowFact(MaterialSymbols.Rounded.Hub, it) },
        runtime?.let { ShowFact(MaterialSymbols.Rounded.Schedule, it) },
    )
}

/** A movie's lines: "2021 · PG-13", the runtime, the director (or the studio for an anime film). */
@Composable
private fun movieFacts(state: MediaDetailViewModel.State): List<ShowFact> {
    val meta = state.info?.cinemeta
    val tmdb = state.info?.tmdb
    val anilist = state.info?.anilist
    val runtime = tmdb?.runtimeMinutes?.let(::hoursAndMinutes)
        ?: meta?.runtime
        ?: (state.detail?.raw?.get("runtime") as? JsonPrimitive)?.content
        ?: anilist?.durationMinutes?.let(::hoursAndMinutes)
    val year = state.detail?.item?.year ?: anilist?.seasonYear ?: meta?.releaseInfo?.take(4)?.toIntOrNull()
    val first = listOfNotNull(year?.toString(), tmdb?.certification).joinToString(" · ")
    val director = meta?.directors?.firstOrNull()
    val studio = anilist?.studios?.firstOrNull()
    return listOfNotNull(
        first.ifEmpty { null }?.let { ShowFact(MaterialSymbols.Rounded.CalendarMonth, it) },
        runtime?.let { ShowFact(MaterialSymbols.Rounded.Schedule, it) },
        director?.let { ShowFact(MaterialSymbols.Rounded.Person, it) }
            ?: studio?.let { ShowFact(MaterialSymbols.RoundedFilled.Brush, it) },
    )
}

/** 155 → "2h 35m". */
fun hoursAndMinutes(minutes: Int): String = when {
    minutes < 60 -> "${minutes}m"
    minutes % 60 == 0 -> "${minutes / 60}h"
    else -> "${minutes / 60}h ${minutes % 60}m"
}

private fun statusIcon(status: String?) = when (status?.lowercase()) {
    "releasing", "ongoing", "continuing", "returning series", "airing" -> MaterialSymbols.Rounded.NewReleases
    "not_yet_released", "upcoming", "in production", "planned" -> MaterialSymbols.Rounded.HourglassEmpty
    else -> MaterialSymbols.Rounded.DoneAll
}
