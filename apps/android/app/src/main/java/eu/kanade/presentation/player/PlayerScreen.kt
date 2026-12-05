package eu.kanade.presentation.player

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import eu.kanade.presentation.components.GlassTheme
import eu.kanade.tachiyomi.ui.player.LoadingStatus
import eu.kanade.tachiyomi.ui.player.PlayerGestures
import eu.kanade.tachiyomi.ui.player.PlayerPhase
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import eu.kanade.tachiyomi.ui.player.PlayerViewModel
import eu.kanade.tachiyomi.ui.player.SubtitleStyle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import mihon.feature.media.core.StreamKind
import mihon.feature.media.torrent.TorrentWarningDialog
import mihon.feature.media.ui.detail.StreamGroups
import mihon.feature.titles.displayTitle
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Lock
import mihon.icons.materialsymbols.rounded.Settings
import mihon.icons.materialsymbols.rounded.Speed
import mihon.icons.materialsymbols.rounded.Storage
import mihon.icons.materialsymbols.rounded.Subtitles
import mihon.icons.materialsymbols.rounded.Tune
import mihon.icons.materialsymbols.roundedfilled.Pause
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.LocalIsTv
import tachiyomi.presentation.core.util.collectAsState as collectPreference

private const val AUTO_HIDE_MS = 4_000L
private const val TV_SEEK_MS = 10_000L

/** Width from which the player shows the watch page as a side panel next to the video (tablets, desktop). */
private val WIDE_MIN = 840.dp

/**
 * Shorter side a tablet has at least. Big phones are wider than [WIDE_MIN] in landscape, where the video has to fill
 * the screen instead.
 */
private val TABLET_MIN = 600.dp

/** The iOS watch page's background (white 0.06). */
private val PageBackground = Color(0xFF0F0F0F)

/** Layout state the activity also drives (keyboard "F", the fullscreen button on tablets). */
@Stable
class PlayerWindow {
    var wide by mutableStateOf(false)
    var panelHidden by mutableStateOf(false)
}

/**
 * The player, laid out like the iOS `PlayerView`: a portrait watch page (16:9 video on top, title, quick actions and
 * episodes below) that becomes full screen video in landscape, with panels as bottom sheets in portrait and a dark
 * glass side panel in landscape. Wide screens keep the watch page beside the video.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerScreen(
    viewModel: PlayerViewModel,
    preferences: PlayerPreferences,
    system: PlayerSystemControls,
    landscape: Boolean,
    window: PlayerWindow,
    videoSurface: @Composable (Modifier) -> Unit,
    onBack: () -> Unit,
    onToggleFullscreen: () -> Unit,
    onEnterPip: (() -> Unit)?,
    onOpenTitle: (() -> Unit)? = null,
) {
    val state by viewModel.state.collectAsState()
    var sheet by remember { mutableStateOf<PlayerSheet?>(null) }
    val subtitleFile = rememberSubtitleFilePicker(viewModel)
    val actions = remember(viewModel) {
        PlayerSheetActions(
            setRate = viewModel::setRate,
            selectQuality = viewModel::selectQuality,
            selectStream = { index -> viewModel.state.value.streams.getOrNull(index)?.let(viewModel::selectStream) },
            switchKind = viewModel::switchKind,
            selectAudio = viewModel::selectAudio,
            selectSubtitle = viewModel::selectSubtitle,
            setSubtitleDelay = viewModel::setSubtitleDelay,
            resetSubtitleTiming = viewModel::resetSubtitleTiming,
            searchOpenSubtitles = viewModel::searchOpenSubtitles,
            startSubtitleSync = viewModel::startSubtitleSync,
            searchSubtitleCat = viewModel::searchSubtitleCat,
            openSubtitleCatRelease = viewModel::openSubtitleCatRelease,
            setAllSubtitleLanguages = viewModel::setAllSubtitleLanguages,
            loadSubtitleFile = subtitleFile,
            playEpisode = viewModel::playEpisode,
            switchSource = viewModel::switchSource,
            setSleepMinutes = viewModel::setSleepMinutes,
            setSleepEndOfEpisode = viewModel::setSleepEndOfEpisode,
            cancelSleepTimer = viewModel::cancelSleepTimer,
            enterPip = onEnterPip,
            open = { sheet = it },
            close = { sheet = null },
        )
    }

    BackHandler(enabled = sheet != null || state.locked) {
        if (sheet != null) sheet = null
    }
    BackHandler(enabled = sheet == null && !state.locked && state.subtitleSync != null) {
        viewModel.cancelSubtitleSync()
    }

    if (state.inPip) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            VideoArea(viewModel, preferences, system, VideoMode.PIP, videoSurface, onBack, onToggleFullscreen, null) {}
        }
        return
    }

    GlassTheme {
        BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black)) {
            val wide = maxWidth >= WIDE_MIN && (LocalIsTv.current || minOf(maxWidth, maxHeight) >= TABLET_MIN)
            LaunchedEffect(wide) { window.wide = wide }
            when {
                wide -> {
                    Row(Modifier.fillMaxSize()) {
                        Box(Modifier.weight(1f).fillMaxHeight()) {
                            VideoArea(
                                viewModel,
                                preferences,
                                system,
                                if (window.panelHidden) VideoMode.FULLSCREEN else VideoMode.WIDE,
                                videoSurface,
                                onBack,
                                onToggleFullscreen,
                                onEnterPip,
                                sheetOpen = sheet != null,
                                onOpenTitle = onOpenTitle,
                            ) { sheet = it }
                        }
                        AnimatedVisibility(
                            visible = !window.panelHidden,
                            enter = slideInHorizontally { it } + fadeIn(),
                            exit = slideOutHorizontally { it } + fadeOut(),
                        ) {
                            Box(Modifier.width(400.dp).fillMaxHeight().background(PageBackground).statusBarsPadding()) {
                                WatchPage(viewModel, onSheet = { sheet = it })
                            }
                        }
                    }
                    SidePanel(visible = sheet != null, onDismiss = { sheet = null }) {
                        sheet?.let { PlayerSheetContent(it, state, preferences, actions) }
                    }
                }
                landscape -> {
                    VideoArea(
                        viewModel,
                        preferences,
                        system,
                        VideoMode.FULLSCREEN,
                        videoSurface,
                        onBack,
                        onToggleFullscreen,
                        onEnterPip,
                        sheetOpen = sheet != null,
                        onOpenTitle = onOpenTitle,
                    ) { sheet = it }
                    SidePanel(visible = sheet != null, onDismiss = { sheet = null }) {
                        sheet?.let { PlayerSheetContent(it, state, preferences, actions) }
                    }
                }
                else -> {
                    Column(Modifier.fillMaxSize().background(PageBackground)) {
                        Box(
                            Modifier
                                .background(Color.Black)
                                .statusBarsPadding()
                                .fillMaxWidth()
                                .aspectRatio(16f / 9f),
                        ) {
                            VideoArea(
                                viewModel,
                                preferences,
                                system,
                                VideoMode.PORTRAIT,
                                videoSurface,
                                onBack,
                                onToggleFullscreen,
                                onEnterPip,
                            ) { sheet = it }
                        }
                        WatchPage(viewModel, onSheet = { sheet = it })
                    }
                    sheet?.let { current ->
                        val sheetState = rememberModalBottomSheetState()
                        ModalBottomSheet(
                            onDismissRequest = { sheet = null },
                            sheetState = sheetState,
                            containerColor = Color(0xFF1C1C1E),
                            contentColor = Color.White,
                            scrimColor = Color.Black.copy(alpha = 0.4f),
                            contentWindowInsets = { WindowInsets.navigationBars },
                        ) {
                            GlassTheme { PlayerSheetContent(current, state, preferences, actions) }
                        }
                    }
                }
            }
        }
    }
}

private enum class VideoMode { PORTRAIT, FULLSCREEN, WIDE, PIP }

/** iOS `PlayerSidePanel`: dark glass on the right, over the video, with a light scrim that closes it. */
@Composable
private fun SidePanel(visible: Boolean, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    AnimatedVisibility(visible = visible, enter = fadeIn(), exit = fadeOut()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.25f))
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = onDismiss,
                ),
        )
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.CenterEnd) {
        AnimatedVisibility(
            visible = visible,
            enter = slideInHorizontally { it },
            exit = slideOutHorizontally { it },
        ) {
            Box(
                Modifier
                    // Wider on TV, where its rows are read from across the room.
                    .width(if (LocalIsTv.current) 460.dp else 360.dp)
                    .fillMaxHeight()
                    // No backdrop blur over video here, so the panel is near-opaque where iOS frosts.
                    .background(Color(0xFF1C1C1E).copy(alpha = 0.96f))
                    .windowInsetsPadding(WindowInsets.displayCutout)
                    .padding(top = 8.dp)
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {},
            ) {
                // On TV the remote has to land in the panel to reach its tracks.
                val isTv = LocalIsTv.current
                val panelFocus = remember { FocusRequester() }
                if (isTv) {
                    LaunchedEffect(Unit) {
                        withFrameNanos {}
                        runCatching { panelFocus.requestFocus() }
                    }
                }
                Box(Modifier.focusRequester(panelFocus).focusGroup()) { content() }
            }
        }
    }
}

@Composable
private fun subtitleStyle(preferences: PlayerPreferences): SubtitleStyle {
    val size by preferences.subtitleSize.collectPreference()
    val weight by preferences.subtitleWeight.collectPreference()
    val color by preferences.subtitleColor.collectPreference()
    val opacity by preferences.subtitleBackgroundOpacity.collectPreference()
    val outline by preferences.subtitleOutline.collectPreference()
    val vertical by preferences.subtitleVerticalPercent.collectPreference()
    return SubtitleStyle(size, weight, color, opacity, outline, vertical)
}

@Composable
private fun VideoArea(
    viewModel: PlayerViewModel,
    preferences: PlayerPreferences,
    system: PlayerSystemControls,
    mode: VideoMode,
    videoSurface: @Composable (Modifier) -> Unit,
    onBack: () -> Unit,
    onToggleFullscreen: () -> Unit,
    onEnterPip: (() -> Unit)?,
    sheetOpen: Boolean = false,
    onOpenTitle: (() -> Unit)? = null,
    onSheet: (PlayerSheet) -> Unit,
) {
    val state by viewModel.state.collectAsState()
    val position by viewModel.position.collectAsState()
    val cues by viewModel.cues.collectAsState()
    val style = subtitleStyle(preferences)
    val notice by viewModel.notices.collectAsState(null)
    val step by preferences.doubleTapSeconds.collectPreference()
    var controlsVisible by remember { mutableStateOf(true) }
    var scrubbing by remember { mutableStateOf(false) }
    var unlockVisible by remember { mutableStateOf(false) }
    var interaction by remember { mutableIntStateOf(0) }
    val gestures = remember { GestureUiState() }
    val density = LocalDensity.current
    val minimal = mode == VideoMode.PIP
    val fullscreen = mode != VideoMode.PORTRAIT
    val isTv = LocalIsTv.current
    val keyFocus = remember { FocusRequester() }
    // OK with only the video showing: a Play or Pause badge pops in the middle and fades.
    var flash by remember { mutableIntStateOf(0) }
    var flashPlaying by remember { mutableStateOf(false) }
    val playFocus = remember { FocusRequester() }

    // On TV a sheet keeps the controls up, so Back from it lands on the button that opened it.
    val keepVisible = !state.isPlaying || scrubbing || state.phase == PlayerPhase.FAILED || (isTv && sheetOpen)
    LaunchedEffect(controlsVisible, keepVisible, interaction) {
        if (controlsVisible && !keepVisible) {
            delay(AUTO_HIDE_MS)
            controlsVisible = false
        }
    }
    LaunchedEffect(unlockVisible) {
        if (unlockVisible) {
            delay(2_500)
            unlockVisible = false
        }
    }
    fun bump() {
        interaction++
    }
    val openSheet: (PlayerSheet) -> Unit = {
        bump()
        onSheet(it)
    }

    // On TV the video itself holds focus while the controls are hidden, so the remote seeks and plays instead of
    // walking focus; with the controls up, the D-pad moves between them as usual.
    val remote = if (isTv && !minimal) {
        Modifier
            .focusRequester(keyFocus)
            .onPreviewKeyEvent {
                bump()
                false
            }
            .onKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown || viewModel.state.value.locked) return@onKeyEvent false
                when (event.key) {
                    Key.DirectionLeft, Key.DirectionRight -> {
                        if (controlsVisible) return@onKeyEvent false
                        viewModel.seekBy(if (event.key == Key.DirectionLeft) -TV_SEEK_MS else TV_SEEK_MS)
                    }
                    Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> {
                        // With only the video showing, OK plays and pauses; Up or Down brings the controls.
                        if (controlsVisible) return@onKeyEvent false
                        flashPlaying = !viewModel.state.value.isPlaying
                        flash++
                        viewModel.togglePlay()
                    }
                    Key.DirectionUp, Key.DirectionDown -> {
                        if (controlsVisible) return@onKeyEvent false
                        controlsVisible = true
                    }
                    else -> return@onKeyEvent false
                }
                true
            }
            .focusable()
    } else {
        Modifier
    }
    Box(Modifier.fillMaxSize().background(Color.Black).clipToBounds().then(remote)) {
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val (width, height) = PlayerGestures.videoSize(
                constraints.maxWidth,
                constraints.maxHeight,
                state.videoWidth,
                state.videoHeight,
                state.fit,
                state.zoom,
            )
            with(density) { videoSurface(Modifier.requiredSize(width.toDp(), height.toDp())) }
        }

        // The loading screen covers the video until the stream's first frame; another stream (a failover, a source
        // switch) or the next episode brings it back. Pausing later never does.
        var started by remember(state.episode?.id, state.activeStream?.url) { mutableStateOf(false) }
        if (state.phase == PlayerPhase.PLAYING || state.phase == PlayerPhase.PAUSED ||
            state.phase == PlayerPhase.BUFFERING || state.phase == PlayerPhase.ENDED
        ) {
            started = true
        }
        val loading = !started && !minimal && state.phase != PlayerPhase.FAILED
        // On TV the loading screen starts clean; Up or Down still brings the controls (Sources, Back).
        if (isTv) LaunchedEffect(loading) { if (loading) controlsVisible = false }
        AnimatedVisibility(
            visible = loading,
            enter = fadeIn(tween(200)),
            exit = fadeOut(tween(420)),
        ) {
            val stream = state.activeStream
            PlayerLoadingScreen(
                title = displayTitle(state.title, state.titleKind),
                logoUrl = state.logoUrl,
                backdropUrl = state.artworkUrl,
                episodeLine = if (state.single) null else episodeLine(state.episode),
                source = stream?.let(StreamGroups::provider),
                status = LoadingStatus.of(
                    phase = state.phase,
                    torrentStream = stream?.torrent != null || state.torrent != null,
                    torrent = state.torrent,
                    source = stream?.let(StreamGroups::provider),
                    bufferedAheadMs = (position.bufferedMs - position.positionMs).coerceAtLeast(0),
                ),
                tv = isTv,
            )
        }

        val showChrome = controlsVisible && !state.locked && !minimal && state.phase != PlayerPhase.FAILED
        // On TV, Back first puts the controls away; the next one leaves the player.
        BackHandler(enabled = isTv && showChrome && !sheetOpen) { controlsVisible = false }
        if (isTv && !minimal) {
            LaunchedEffect(showChrome) {
                // The controls fade in over a few frames: keep asking until Play/Pause has focus.
                repeat(3) {
                    withFrameNanos {}
                    runCatching { if (showChrome) playFocus.requestFocus() else keyFocus.requestFocus() }
                }
            }
        }
        val subtitleInset = when {
            minimal -> 8.dp
            // Above the title and episode lines, not over them.
            showChrome && isTv -> 260.dp
            showChrome && fullscreen -> 130.dp
            showChrome -> 52.dp
            else -> if (fullscreen) 32.dp else 12.dp
        }
        SubtitleOverlay(cues, style, if (fullscreen) 1f else 0.75f, subtitleInset)
        if (minimal) return@Box

        PlayerGestureLayer(
            ui = gestures,
            locked = state.locked,
            controlsVisible = controlsVisible,
            stepSeconds = step,
            positionMs = { viewModel.position.value.positionMs },
            durationMs = { viewModel.position.value.durationMs },
            zoom = { viewModel.state.value.zoom },
            system = system,
            onShowControls = {
                controlsVisible = it
                bump()
            },
            onToggleControls = {
                controlsVisible = !controlsVisible
                bump()
            },
            onLockedTap = { unlockVisible = true },
            onSeekBy = viewModel::seekBy,
            onSeekTo = viewModel::seekTo,
            onBoost = viewModel::holdBoost,
            onZoom = viewModel::setZoom,
        )
        SeekRipple(gestures.seekSide, gestures.seekTotal, gestures.seekTick)

        Column(
            modifier = Modifier.align(Alignment.Center),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            gestures.levelKind?.let { kind ->
                LevelHud(
                    label = stringResource(
                        if (kind == LevelKind.BRIGHTNESS) MR.strings.player_brightness else MR.strings.player_volume,
                    ),
                    level = gestures.level,
                    max = if (kind == LevelKind.BRIGHTNESS) 1f else system.maxVolume,
                )
            }
            gestures.scrubTarget?.let { ScrubBubble(it, gestures.scrubDelta, state.episode?.still ?: state.artworkUrl) }
        }
        if (isTv) PlayPauseFlash(flash, flashPlaying, Modifier.align(Alignment.Center))
        if (state.boosting) BoostBadge(Modifier.align(Alignment.TopCenter).padding(top = 24.dp))

        val cutout = if (fullscreen) Modifier.windowInsetsPadding(WindowInsets.displayCutout) else Modifier
        if (isTv) {
            AnimatedVisibility(visible = showChrome, enter = fadeIn(), exit = fadeOut()) {
                TvPlayerControls(
                    state = state,
                    position = position,
                    hasNext = state.episodes.indexOfFirst { it.id == state.episode?.id } in
                        0 until state.episodes.lastIndex,
                    playFocus = playFocus,
                    onTogglePlay = {
                        bump()
                        viewModel.togglePlay()
                    },
                    onSeekTo = {
                        bump()
                        viewModel.seekTo(it)
                    },
                    onNext = {
                        bump()
                        viewModel.next()
                    },
                    onSheet = openSheet,
                    sheetOpen = sheetOpen,
                    onOpenTitle = onOpenTitle,
                    onHide = { controlsVisible = false },
                    onInteract = ::bump,
                    onScrubbing = { scrubbing = it },
                )
            }
        }
        AnimatedVisibility(visible = showChrome && !isTv, enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxSize().background(ControlsScrim)) {
                Column(
                    Modifier
                        .fillMaxSize()
                        .then(cutout)
                        .padding(
                            horizontal = if (fullscreen) 24.dp else 10.dp,
                            vertical = if (fullscreen) 14.dp else 6.dp,
                        ),
                ) {
                    PlayerTopBar(
                        state = state,
                        fullscreen = fullscreen,
                        onBack = onBack,
                        onLock = {
                            viewModel.setLocked(true)
                            unlockVisible = true
                        },
                        onSettings = { openSheet(PlayerSheet.MORE) },
                        onPip = onEnterPip,
                    )
                    Spacer(Modifier.weight(1f))
                    PlayerBottomBar(
                        state = state,
                        position = position,
                        fullscreen = fullscreen,
                        onSeek = {
                            bump()
                            viewModel.seekTo(it)
                        },
                        onScrubbing = { scrubbing = it },
                        onSheet = openSheet,
                        onCycleFit = {
                            bump()
                            viewModel.cycleFit()
                        },
                        onToggleFullscreen = onToggleFullscreen,
                    )
                }
                PlayerCenterControls(
                    state = state,
                    hasNext = state.episodes.indexOfFirst { it.id == state.episode?.id } in
                        0 until state.episodes.lastIndex,
                    compact = !fullscreen,
                    onPrevious = {
                        bump()
                        viewModel.previous()
                    },
                    onTogglePlay = {
                        bump()
                        viewModel.togglePlay()
                    },
                    onNext = {
                        bump()
                        viewModel.next()
                    },
                    modifier = Modifier.align(Alignment.Center),
                    playFocus = playFocus.takeIf { isTv },
                )
            }
        }

        if (state.locked) {
            AnimatedVisibility(
                visible = unlockVisible,
                enter = fadeIn(),
                exit = fadeOut(),
                modifier = Modifier.align(Alignment.Center),
            ) {
                Row(
                    modifier = Modifier
                        .readerGlass(RoundedCornerShape(50))
                        .clickable {
                            viewModel.setLocked(false)
                            controlsVisible = true
                            bump()
                        }
                        .padding(horizontal = 18.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(MaterialSymbols.Rounded.Lock, contentDescription = null, tint = Color.White)
                    Spacer(Modifier.width(8.dp))
                    Text(
                        stringResource(MR.strings.player_unlock),
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 15.sp,
                        color = Color.White,
                    )
                }
            }
        }

        // What floats over the video regardless of the controls (iOS `PlayerOverlays`).
        // The player's own toast, then the caller's notice ("AniList updated · Undo"), like iOS stacks them.
        Column(
            modifier = Modifier.align(Alignment.TopCenter).padding(top = if (fullscreen) 70.dp else 50.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            PlayerToastView(state.toast, onUndo = viewModel::undoSkip)
            PlayerNoticeView(notice, viewModel::noticeAction, viewModel::dismissNotice)
        }

        state.subtitleSync?.let { sync ->
            SyncBanner(
                step = sync.step,
                text = sync.text,
                onTap = viewModel::subtitleSyncTap,
                onDone = viewModel::finishSubtitleSync,
                onCancel = viewModel::cancelSubtitleSync,
                modifier = Modifier.align(Alignment.TopCenter).then(cutout).padding(top = 56.dp),
            )
        }

        val pillBottom = if (controlsVisible && !state.locked) {
            if (isTv) {
                200.dp
            } else if (fullscreen) {
                120.dp
            } else {
                52.dp
            }
        } else {
            if (fullscreen) 28.dp else 12.dp
        }
        if (!state.locked) {
            Row(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .then(cutout)
                    .padding(horizontal = if (fullscreen) 28.dp else 12.dp)
                    .padding(bottom = pillBottom),
                verticalAlignment = Alignment.Bottom,
            ) {
                state.resumePrompt?.let { ResumePill(it, onStartOver = viewModel::startOver) }
                Spacer(Modifier.weight(1f))
                val pill = state.skipPill
                val upNext = state.upNext
                when {
                    pill != null -> SkipPill(pill, onSkip = { viewModel.skipSegment(pill) })
                    upNext != null && upNext.countdown == null -> NextEpisodePill(onClick = viewModel::playUpNext)
                }
            }
            val upNext = state.upNext
            AnimatedVisibility(
                visible = upNext?.countdown != null,
                enter = scaleIn(initialScale = 0.92f) + fadeIn(),
                exit = scaleOut(targetScale = 0.92f) + fadeOut(),
                modifier = Modifier.align(Alignment.Center).padding(16.dp),
            ) {
                if (upNext != null) {
                    UpNextCard(
                        upNext,
                        fallbackStill = state.artworkUrl,
                        onPlay = viewModel::playUpNext,
                        onCancel = viewModel::cancelUpNext,
                    )
                }
            }
        }

        if (state.torrentConsent != null) {
            TorrentWarningDialog(
                onConfirm = { viewModel.answerTorrentConsent(true) },
                onDismissRequest = { viewModel.answerTorrentConsent(false) },
            )
        }

        state.deadEnd?.let { deadEnd ->
            if (state.phase == PlayerPhase.FAILED) {
                DeadEndCard(
                    deadEnd = deadEnd,
                    showSources = state.streams.size > 1,
                    onRetry = viewModel::retry,
                    onPickSource = { openSheet(PlayerSheet.SOURCES) },
                    onBack = onBack,
                    modifier = Modifier.align(Alignment.Center).padding(16.dp),
                )
            }
        }
    }
}

/** Two-tap sync: "Tap when you hear" a line, then a later one. */
@Composable
private fun SyncBanner(
    step: Int,
    text: String,
    onTap: () -> Unit,
    onDone: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .widthIn(max = 420.dp)
            .readerGlass(RoundedCornerShape(20.dp), tint = 0.55f)
            .padding(14.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            stringResource(MR.strings.player_sync_step, step),
            fontSize = 12.sp,
            color = Color.White.copy(alpha = 0.7f),
            fontWeight = FontWeight.SemiBold,
        )
        Text(stringResource(MR.strings.player_sync_hint), fontSize = 13.sp, color = Color.White)
        Text(
            text = styled(text),
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            textAlign = TextAlign.Center,
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SyncButton(stringResource(MR.strings.player_sync_now), primary = true, onClick = onTap)
            if (step == 2) SyncButton(stringResource(MR.strings.player_sync_done), primary = false, onClick = onDone)
            SyncButton(stringResource(MR.strings.action_cancel), primary = false, onClick = onCancel)
        }
    }
}

@Composable
private fun SyncButton(text: String, primary: Boolean, onClick: () -> Unit) {
    Text(
        text = text,
        color = if (primary) Color.Black else Color.White,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .background(if (primary) Color.White else ControlFill)
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 9.dp),
    )
}

/** iOS `PlayerWatchPage`: title, quick actions, the version picker and the episode list under the video. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun WatchPage(viewModel: PlayerViewModel, onSheet: (PlayerSheet) -> Unit) {
    val state by viewModel.state.collectAsState()
    val panel = rememberEpisodePanelState(state.episodes, state.episode?.id)
    val listState = rememberLazyListState()
    if (!state.single) {
        // Header, actions, the Sub/Dub picker and the "Episodes" title come first.
        val before = 3 + if (state.availableKinds.size > 1) 1 else 0
        EpisodePanelScroll(panel, state.episodes, state.episode?.id, listState, before)
    }

    LazyColumn(
        state = listState,
        modifier = Modifier.fillMaxSize().background(PageBackground),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item(key = "header") {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    displayTitle(state.title, state.titleKind),
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                val line = if (state.single) "" else episodeLine(state.episode)
                if (line.isNotEmpty()) Text(line, color = Color.White.copy(alpha = 0.7f), fontSize = 15.sp)
                state.activeStream?.let { stream ->
                    val kind = stream.kind.takeIf { it != StreamKind.UNKNOWN }?.let { kindTitle(it) }
                    Text(
                        text = listOfNotNull(stream.label, stream.quality, kind).joinToString(" · "),
                        color = Color.White.copy(alpha = 0.5f),
                        fontSize = 12.sp,
                    )
                }
            }
        }
        item(key = "actions") {
            // Wraps onto a second line instead of scrolling sideways, so every action stays in view.
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ControlLabel(
                    MaterialSymbols.Rounded.Speed,
                    if (state.rate == 1f) stringResource(MR.strings.player_speed) else "${formatRate(state.rate)}×",
                    { onSheet(PlayerSheet.SPEED) },
                )
                ControlLabel(
                    MaterialSymbols.Rounded.Subtitles,
                    stringResource(MR.strings.player_audio_subs),
                    { onSheet(PlayerSheet.AUDIO_SUBS) },
                )
                ControlLabel(MaterialSymbols.Rounded.Tune, qualityLabel(state), { onSheet(PlayerSheet.QUALITY) })
                ControlLabel(
                    MaterialSymbols.Rounded.Storage,
                    stringResource(MR.strings.player_sources),
                    { onSheet(PlayerSheet.SOURCES) },
                )
                ControlLabel(
                    MaterialSymbols.Rounded.Settings,
                    stringResource(MR.strings.action_settings),
                    { onSheet(PlayerSheet.MORE) },
                )
            }
        }
        if (state.availableKinds.size > 1) {
            item(key = "kinds") {
                KindPicker(state.availableKinds, state.kind, viewModel::switchKind)
            }
        }
        if (state.single) {
            item { Spacer(Modifier.height(8.dp).windowInsetsPadding(WindowInsets.navigationBars)) }
            return@LazyColumn
        }
        item(key = "episodesTitle") {
            Text(
                text = stringResource(MR.strings.player_episodes),
                fontWeight = FontWeight.SemiBold,
                fontSize = 17.sp,
                color = Color.White,
                modifier = Modifier.padding(top = 6.dp),
            )
        }
        episodePanelItems(panel, state.episodes, state.episode?.id, state.artworkUrl) { episode ->
            if (episode.id != state.episode?.id) viewModel.playEpisode(episode)
        }
        item { Spacer(Modifier.height(8.dp).windowInsetsPadding(WindowInsets.navigationBars)) }
    }
}

@Composable
private fun kindTitle(kind: StreamKind): String = stringResource(
    when (kind) {
        StreamKind.DUB -> MR.strings.player_dub
        StreamKind.RAW -> MR.strings.player_raw
        else -> MR.strings.player_sub
    },
)

/** iOS segmented `PlayerKindPicker`: Sub · Dub · Raw. */
@Composable
fun KindPicker(kinds: List<StreamKind>, selected: StreamKind?, onSelect: (StreamKind) -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(9.dp))
            .background(Color.White.copy(alpha = 0.12f))
            .padding(2.dp),
    ) {
        kinds.forEach { kind ->
            val on = kind == selected
            Text(
                text = kindTitle(kind),
                color = Color.White,
                fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium,
                fontSize = 13.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(7.dp))
                    .background(if (on) Color.White.copy(alpha = 0.3f) else Color.Transparent)
                    .clickable { onSelect(kind) }
                    .padding(vertical = 7.dp),
            )
        }
    }
}

/** The TV's answer to OK while only the video shows: a round Play or Pause badge that grows and fades. */
@Composable
private fun PlayPauseFlash(tick: Int, playing: Boolean, modifier: Modifier = Modifier) {
    val alpha = remember { androidx.compose.animation.core.Animatable(0f) }
    val scale = remember { androidx.compose.animation.core.Animatable(1f) }
    LaunchedEffect(tick) {
        if (tick == 0) return@LaunchedEffect
        alpha.snapTo(1f)
        scale.snapTo(0.8f)
        launch { scale.animateTo(1.25f, androidx.compose.animation.core.tween(650)) }
        delay(250)
        alpha.animateTo(0f, androidx.compose.animation.core.tween(400))
    }
    if (alpha.value == 0f) return
    Box(
        modifier
            .graphicsLayer {
                this.alpha = alpha.value
                scaleX = scale.value
                scaleY = scale.value
            }
            .size(96.dp)
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.55f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            if (playing) MaterialSymbols.RoundedFilled.PlayArrow else MaterialSymbols.RoundedFilled.Pause,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier.size(52.dp),
        )
    }
}
