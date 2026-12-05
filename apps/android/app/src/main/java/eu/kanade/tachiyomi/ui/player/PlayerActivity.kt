package eu.kanade.tachiyomi.ui.player

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.media.audiofx.LoudnessEnhancer
import android.net.ConnectivityManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Rational
import android.view.KeyEvent
import android.view.OrientationEventListener
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.viewModels
import androidx.annotation.OptIn
import androidx.compose.foundation.LocalIndication
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import eu.kanade.presentation.player.PlayerScreen
import eu.kanade.presentation.player.PlayerSpeeds
import eu.kanade.presentation.player.PlayerSystemControls
import eu.kanade.presentation.player.PlayerWindow
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.R
import eu.kanade.tachiyomi.ui.base.activity.BaseActivity
import eu.kanade.tachiyomi.ui.main.MainActivity
import eu.kanade.tachiyomi.util.view.setComposeContent
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.core.AniSkipClient
import mihon.feature.media.core.SubtitleCat
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.util.LocalIsTv
import tachiyomi.presentation.core.util.TvFocusIndication
import tachiyomi.presentation.core.util.isTelevision
import tachiyomi.presentation.core.i18n.stringResource as composeString

/**
 * Fullscreen player for a [PlaybackSession]. Rotation, size and PiP changes are handled in place (configChanges), so
 * playback never restarts; the view model owns the engine.
 */
@OptIn(UnstableApi::class)
class PlayerActivity : BaseActivity() {

    private var sessionKey: String? = null
    private lateinit var preferences: PlayerPreferences
    private lateinit var exo: ExoEngine
    private var controllerFuture: ListenableFuture<MediaController>? = null
    private var loudness: LoudnessEnhancer? = null
    private var pipReceiverRegistered = false
    private var started = false

    /** Shared with the screen: tablet layout and whether its side panel is hidden. */
    private val playerWindow = PlayerWindow()

    private val viewModel: PlayerViewModel by viewModels {
        val graph = appGraph
        val session = PlaybackSessionHolder.get(sessionKey)!!
        val client = graph.networkHelper.client
        val http = OkHttpMediaHttp(client)
        val aniSkip = AniSkipClient(http)
        val stremio = graph.stremioProvider
        PlayerViewModel.Factory {
            PlayerViewModel(
                session = session,
                engine = ExoEngine(applicationContext, client, graph.mediaDownloads),
                settings = graph.playerPreferences.snapshot(metered = isMetered()),
                subtitleFetcher = HttpSubtitleFetcher(applicationContext, client),
                skipTimes = aniSkip::skipTimes,
                openSubtitles = { imdbId, season, episode, file -> stremio.subtitles(imdbId, season, episode, file) },
                subtitleCat = subtitleCat(http),
            )
        }
    }

    private val audioManager by lazy { getSystemService(AUDIO_SERVICE) as AudioManager }

    private val system = object : PlayerSystemControls {
        override var brightness: Float
            get() = window.attributes.screenBrightness.takeIf { it >= 0 }
                ?: (Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255f)
            set(value) {
                window.attributes = window.attributes.apply { screenBrightness = value.coerceIn(0.01f, 1f) }
            }

        override var volume: Float
            get() {
                val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                val base = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max
                return if (base >= 1f) 1f + boost else base
            }
            set(value) {
                val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                audioManager.setStreamVolume(
                    AudioManager.STREAM_MUSIC,
                    (value.coerceAtMost(1f) * max).toInt(),
                    0,
                )
                setBoost((value - 1f).coerceAtLeast(0f))
            }

        override val maxVolume: Float
            get() = if (preferences.volumeBoost.get()) 2f else 1f
    }

    /** 0–1 above full volume, applied through a [LoudnessEnhancer] on the player's audio session. */
    private var boost = 0f

    private fun setBoost(value: Float) {
        boost = value
        try {
            if (value <= 0f) {
                loudness?.enabled = false
                return
            }
            val enhancer = loudness ?: LoudnessEnhancer(exo.player.audioSessionId).also { loudness = it }
            enhancer.setTargetGain((value * MAX_BOOST_MB).toInt())
            enhancer.enabled = true
        } catch (_: RuntimeException) {
            // Some devices refuse audio effects; the gesture just stops at 100%.
            boost = 0f
        }
    }

    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(EXTRA_PIP_CONTROL, 0)) {
                PIP_PLAY_PAUSE -> viewModel.togglePlay()
                PIP_NEXT -> viewModel.next()
                PIP_PREVIOUS -> viewModel.previous()
            }
        }
    }

    /** After the fullscreen button forced an orientation: hands rotation back once the device is held that way. */
    private var forcedLandscape: Boolean? = null
    private val orientationListener by lazy {
        object : OrientationEventListener(this) {
            override fun onOrientationChanged(degrees: Int) {
                val forced = forcedLandscape ?: return disable()
                if (degrees == ORIENTATION_UNKNOWN) return
                // With rotation locked the forced orientation stays until the button is used again.
                if (!autoRotate()) return
                val landscape = degrees in 60..120 || degrees in 240..300
                val portrait = degrees <= 30 || degrees >= 330 || degrees in 150..210
                if ((forced && landscape) || (!forced && portrait)) {
                    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                    forcedLandscape = null
                    disable()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A TV is wide enough for the episodes panel, but there the video should fill the screen.
        if (isTelevision()) playerWindow.panelHidden = true
        sessionKey = intent.getStringExtra(PlaybackSessionHolder.EXTRA_KEY)
        if (PlaybackSessionHolder.get(sessionKey) == null) {
            // The session (lambdas) died with the process; the caller's screen reloads on its own.
            if (savedInstanceState != null) {
                Toast.makeText(this, stringResource(MR.strings.player_closed_by_system), Toast.LENGTH_SHORT).show()
            }
            finish()
            return
        }
        preferences = appGraph.playerPreferences
        WindowCompat.setDecorFitsSystemWindows(window, false)
        applySystemBars(resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE)

        val policy = preferences.cellularStreaming.get()
        if (savedInstanceState == null && policy != CellularStreaming.ALWAYS && isMetered()) {
            setComposeContent {
                AlertDialog(
                    onDismissRequest = ::finish,
                    title = { Text(composeString(MR.strings.player_cellular_title)) },
                    text = {
                        Text(
                            composeString(
                                if (policy == CellularStreaming.NEVER) {
                                    MR.strings.player_cellular_blocked
                                } else {
                                    MR.strings.player_cellular_ask
                                },
                            ),
                        )
                    },
                    confirmButton = {
                        TextButton(onClick = ::startPlayer) { Text(composeString(MR.strings.player_cellular_play)) }
                    },
                    dismissButton = {
                        TextButton(onClick = ::finish) { Text(composeString(MR.strings.action_cancel)) }
                    },
                )
            }
        } else {
            startPlayer()
        }
    }

    private fun startPlayer() {
        if (started) return
        started = true
        exo = viewModel.engine as ExoEngine
        // Registered after the view model store's own observer, so it runs first on the way down: the session lets
        // go of the player before the view model releases it.
        lifecycle.addObserver(
            LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_DESTROY && isFinishing) PlaybackService.detach(exo.player)
            },
        )

        setComposeContent {
            val configuration = LocalConfiguration.current
            // Phone-sized controls read small from the couch: on a TV the whole player draws a quarter larger.
            val density = LocalDensity.current
            val isTv = LocalIsTv.current
            CompositionLocalProvider(
                LocalDensity provides if (isTv) {
                    Density(density.density * TV_SCALE, density.fontScale)
                } else {
                    density
                },
                // Over video a ring reads as a glitch: focused controls fill white instead.
                LocalIndication provides
                    if (isTv) TvFocusIndication(Color.White, fillOnly = true) else LocalIndication.current,
            ) {
                PlayerScreen(
                    viewModel = viewModel,
                    preferences = preferences,
                    system = system,
                    landscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE,
                    window = playerWindow,
                    videoSurface = { modifier ->
                        AndroidView(
                            factory = { context -> SurfaceView(context).also { exo.player.setVideoSurfaceView(it) } },
                            onRelease = { exo.player.clearVideoSurfaceView(it) },
                            modifier = modifier,
                        )
                    },
                    onBack = ::onPlayerBack,
                    onToggleFullscreen = ::toggleFullscreen,
                    onEnterPip = if (pipSupported) ::enterPip else null,
                    onOpenTitle = PlaybackSessionHolder.get(sessionKey)?.titlePage?.let { page ->
                        { openTitlePage(page) }
                    },
                )
            }
        }

        lifecycleScope.launch {
            merge(
                preferences.doubleTapSeconds.changes(),
                preferences.autoplay.changes(),
                preferences.skipFiller.changes(),
                preferences.skipIntro.changes(),
                preferences.skipOutro.changes(),
                preferences.skipRecap.changes(),
                preferences.resumeBehaviour.changes(),
                preferences.defaultQuality.changes(),
                preferences.defaultQualityCellular.changes(),
                preferences.watchedPercent.changes(),
                preferences.preferredSubtitleLanguages.changes(),
                preferences.preferredAudio.changes(),
            ).collect { viewModel.updateSettings(preferences.snapshot(metered = isMetered())) }
        }
        lifecycleScope.launch {
            // "Switch source for this show": the same episode on the new source, in a fresh player.
            viewModel.restart.filterNotNull().first().let { next ->
                startActivity(newIntent(this@PlayerActivity, next))
                finish()
            }
        }
        lifecycleScope.launch {
            // Play from the last source found nothing that plays: its title page opens Where to watch with a note.
            viewModel.sourceUnavailable.first { it }
            PlaybackSessionHolder.get(sessionKey)?.titlePage?.let(::openTitlePage) ?: finish()
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.CREATED) {
                viewModel.state
                    .map { Triple(it.isPlaying, it.videoWidth to it.videoHeight, it.episode?.id) }
                    .distinctUntilChanged()
                    .collect { (playing, _, _) ->
                        if (playing) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        if (pipSupported) setPictureInPictureParams(pipParams())
                    }
            }
        }

        if (pipSupported) {
            ContextCompat.registerReceiver(
                this,
                pipReceiver,
                IntentFilter(ACTION_PIP_CONTROL),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            pipReceiverRegistered = true
        }
        connectMediaSession()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val key = intent.getStringExtra(PlaybackSessionHolder.EXTRA_KEY) ?: return
        if (key == sessionKey || PlaybackSessionHolder.get(key) == null) return
        // Another title while this one is open (singleTask): save and release this one, then rebuild in place.
        // finish() + startActivity() would hand the intent back to this finishing instance.
        val old = sessionKey
        setIntent(intent)
        if (started) {
            PlaybackService.detach(exo.player)
            viewModelStore.clear()
        }
        PlaybackSessionHolder.remove(old)
        recreate()
    }

    private fun connectMediaSession() {
        PlaybackService.attach(exo.player)
        val token = SessionToken(this, ComponentName(this, PlaybackService::class.java))
        controllerFuture = MediaController.Builder(this, token).buildAsync()
    }

    private fun isMetered(): Boolean =
        (getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered

    private fun autoRotate(): Boolean =
        Settings.System.getInt(contentResolver, Settings.System.ACCELEROMETER_ROTATION, 0) == 1

    private val isLandscape: Boolean
        get() = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

    /** Tablets hide or show the side panel; phones rotate, even with rotation locked. */
    private fun toggleFullscreen() {
        if (playerWindow.wide) {
            playerWindow.panelHidden = !playerWindow.panelHidden
            return
        }
        val toLandscape = !isLandscape
        requestedOrientation = if (toLandscape) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        forcedLandscape = toLandscape
        if (orientationListener.canDetectOrientation()) orientationListener.enable()
    }

    /** Back leaves fullscreen first on phones, then closes. */
    private fun onPlayerBack() {
        if (!playerWindow.wide && isLandscape) toggleFullscreen() else finish()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (!started) return super.onKeyDown(keyCode, event)
        val action = PlayerShortcuts.action(keyCode, event.isShiftPressed) ?: return super.onKeyDown(keyCode, event)
        val step = preferences.doubleTapSeconds.get() * 1000L
        when (action) {
            PlayerShortcut.PLAY_PAUSE -> viewModel.togglePlay()
            PlayerShortcut.SEEK_BACK -> viewModel.seekBy(-step)
            PlayerShortcut.SEEK_FORWARD -> viewModel.seekBy(step)
            PlayerShortcut.VOLUME_UP -> system.volume = (system.volume + 0.1f).coerceAtMost(system.maxVolume)
            PlayerShortcut.VOLUME_DOWN -> system.volume = (system.volume - 0.1f).coerceAtLeast(0f)
            PlayerShortcut.NEXT -> viewModel.next()
            PlayerShortcut.PREVIOUS -> viewModel.previous()
            PlayerShortcut.FULLSCREEN -> toggleFullscreen()
            PlayerShortcut.SUBTITLES -> viewModel.toggleSubtitles()
            PlayerShortcut.SKIP -> viewModel.skipCurrentSegment()
            PlayerShortcut.SPEED_DOWN, PlayerShortcut.SPEED_UP -> {
                val rate = viewModel.state.value.rate
                val index = PlayerSpeeds.indexOfFirst { it >= rate }.coerceAtLeast(0)
                val next = if (action == PlayerShortcut.SPEED_UP) index + 1 else index - 1
                PlayerSpeeds.getOrNull(next)?.let(viewModel::setRate)
            }
        }
        return true
    }

    private val pipSupported: Boolean by lazy {
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun pipParams(): PictureInPictureParams {
        val state = viewModel.state.value
        val (width, height) = PlayerGestures.pipAspect(state.videoWidth, state.videoHeight)
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(width, height))
            .setActions(
                listOf(
                    pipAction(PIP_PREVIOUS, R.drawable.ic_player_previous, stringResource(MR.strings.player_previous)),
                    if (state.isPlaying) {
                        pipAction(PIP_PLAY_PAUSE, R.drawable.ic_player_pause, stringResource(MR.strings.player_pause))
                    } else {
                        pipAction(PIP_PLAY_PAUSE, R.drawable.ic_player_play, stringResource(MR.strings.player_play))
                    },
                    pipAction(PIP_NEXT, R.drawable.ic_player_next, stringResource(MR.strings.player_next)),
                ),
            )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(state.isPlaying && preferences.pipOnLeave.get())
                .setSeamlessResizeEnabled(false)
        }
        return builder.build()
    }

    private fun pipAction(code: Int, icon: Int, title: String): RemoteAction {
        val intent = PendingIntent.getBroadcast(
            this,
            code,
            Intent(ACTION_PIP_CONTROL).setPackage(packageName).putExtra(EXTRA_PIP_CONTROL, code),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return RemoteAction(Icon.createWithResource(this, icon), title, title, intent)
    }

    private fun enterPip() {
        if (!pipSupported) return
        try {
            enterPictureInPictureMode(pipParams())
        } catch (_: IllegalStateException) {
            // PiP disabled for the app in system settings.
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (!started) return
        // API 31+ enters on its own through setAutoEnterEnabled.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            viewModel.state.value.isPlaying &&
            preferences.pipOnLeave.get()
        ) {
            enterPip()
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (!started) return
        viewModel.onPipChanged(isInPictureInPictureMode)
        // Closing the PiP window stops the activity without resuming it: pause.
        if (!isInPictureInPictureMode && !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) viewModel.pause()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applySystemBars(newConfig.orientation == Configuration.ORIENTATION_LANDSCAPE)
    }

    private fun applySystemBars(landscape: Boolean) {
        val controller = WindowInsetsControllerCompat(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (landscape) {
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
        controller.isAppearanceLightStatusBars = false
        controller.isAppearanceLightNavigationBars = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.isNavigationBarContrastEnforced = false
        // The app theme's light navigation bar would show under the dark watch page.
        @Suppress("DEPRECATION")
        window.navigationBarColor = android.graphics.Color.BLACK
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    override fun onStop() {
        super.onStop()
        if (isFinishing || !started || isChangingConfigurations) return
        if (isInPictureInPictureMode) return
        // Background play: the service (foreground while playing) keeps the sound going without the surface.
        if (!(preferences.backgroundPlay.get() && viewModel.state.value.isPlaying)) viewModel.pause()
        viewModel.onStop()
    }

    override fun onDestroy() {
        if (forcedLandscape != null) orientationListener.disable()
        if (pipReceiverRegistered) unregisterReceiver(pipReceiver)
        controllerFuture?.let { MediaController.releaseFuture(it) }
        if (isFinishing) {
            loudness?.release()
            PlaybackSessionHolder.remove(sessionKey)
        }
        super.onDestroy()
    }

    /** Leaves the player for the title's page in the main screen. */
    private fun openTitlePage(page: PlayerTitlePage) {
        startActivity(
            Intent(this, MainActivity::class.java)
                .setAction(MainActivity.INTENT_OPEN_MEDIA)
                .putExtra(MainActivity.INTENT_MEDIA_SOURCE, page.sourceId)
                .putExtra(MainActivity.INTENT_MEDIA_URL, page.url)
                .putExtra(MainActivity.INTENT_MEDIA_TITLE, page.title)
                .putExtra(MainActivity.INTENT_MEDIA_COVER, page.cover)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        finish()
    }

    companion object {
        private const val ACTION_PIP_CONTROL = "eu.kanade.tachiyomi.ui.player.PIP_CONTROL"
        private const val EXTRA_PIP_CONTROL = "control"
        private const val PIP_PLAY_PAUSE = 1
        private const val PIP_NEXT = 2
        private const val PIP_PREVIOUS = 3
        private const val TV_SCALE = 1.25f

        /** Loudness gain at 200% volume, in millibels. */
        private const val MAX_BOOST_MB = 1000

        /** One for the process, so its cache spares subtitlecat.com repeated searches. */
        private var sharedSubtitleCat: SubtitleCat? = null

        private fun subtitleCat(http: OkHttpMediaHttp): SubtitleCat = sharedSubtitleCat
            ?: SubtitleCat(http, "Yorin/${BuildConfig.VERSION_NAME} (+https://yorin.app)").also {
                sharedSubtitleCat = it
            }

        /** Opens the player on [session]. */
        fun newIntent(context: Context, session: PlaybackSession): Intent =
            Intent(context, PlayerActivity::class.java)
                .putExtra(PlaybackSessionHolder.EXTRA_KEY, PlaybackSessionHolder.put(session))
    }
}
