package eu.kanade.tachiyomi.ui.main

import android.animation.ValueAnimator
import android.app.SearchManager
import android.app.assist.AssistContent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.animation.PathInterpolator
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.windowInsetsBottomHeight
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.core.animation.doOnEnd
import androidx.core.net.toUri
import androidx.core.splashscreen.SplashScreen
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.util.Consumer
import androidx.interpolator.view.animation.LinearOutSlowInInterpolator
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.Navigator
import cafe.adriel.voyager.navigator.NavigatorDisposeBehavior
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.zacsweers.metro.Inject
import eu.kanade.domain.base.BasePreferences
import eu.kanade.domain.source.interactor.GetIncognitoState
import eu.kanade.presentation.components.AppStateBanners
import eu.kanade.presentation.components.DownloadedOnlyBannerBackgroundColor
import eu.kanade.presentation.components.IncognitoModeBannerBackgroundColor
import eu.kanade.presentation.components.IndexingBannerBackgroundColor
import eu.kanade.presentation.more.AppMigratingScreen
import eu.kanade.presentation.more.settings.screen.browse.ExtensionStoresScreen
import eu.kanade.presentation.more.settings.screen.data.RestoreBackupScreen
import eu.kanade.presentation.util.AssistContentScreen
import eu.kanade.presentation.util.DefaultNavigatorScreenTransition
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.data.download.DownloadCache
import eu.kanade.tachiyomi.data.notification.NotificationReceiver
import eu.kanade.tachiyomi.extension.ExtensionManager
import eu.kanade.tachiyomi.ui.base.activity.BaseActivity
import eu.kanade.tachiyomi.ui.browse.source.browse.BrowseSourceScreen
import eu.kanade.tachiyomi.ui.browse.source.globalsearch.GlobalSearchScreen
import eu.kanade.tachiyomi.ui.deeplink.DeepLinkScreen
import eu.kanade.tachiyomi.ui.home.HomeScreen
import eu.kanade.tachiyomi.ui.manga.MangaScreen
import eu.kanade.tachiyomi.ui.more.NewUpdateScreen
import eu.kanade.tachiyomi.ui.more.OnboardingScreen
import eu.kanade.tachiyomi.ui.reader.ReaderActivity
import eu.kanade.tachiyomi.ui.setting.SettingsScreen
import eu.kanade.tachiyomi.util.system.dpToPx
import eu.kanade.tachiyomi.util.system.isBenchmarkBuildType
import eu.kanade.tachiyomi.util.system.isNavigationBarNeedsScrim
import eu.kanade.tachiyomi.util.system.toast
import eu.kanade.tachiyomi.util.system.updaterEnabled
import eu.kanade.tachiyomi.util.view.setComposeContent
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.launch
import logcat.LogPriority
import mihon.app.di.AppGraph
import mihon.app.di.appGraph
import mihon.core.metro.metroGraph
import mihon.core.migration.Migrator
import mihon.data.cache.ChapterCache
import mihon.domain.database.repository.DatabaseRepository
import mihon.feature.account.AccountLinks
import mihon.feature.friends.cards.CardsHubScreen
import mihon.feature.friends.ui.ArenaAlerts
import mihon.feature.friends.ui.ArenaScreen
import mihon.feature.habits.HabitsShortcuts
import mihon.feature.habits.TodayScreen
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.feature.sourcehealth.SourceHealthMonitor
import mihon.feature.sourcehealth.SourceHealthScreen
import mihon.feature.tv.TvRootScreen
import mihon.feature.whatsnew.WhatsNewSheet
import mihon.feature.whatsnew.shouldShowWhatsNew
import tachiyomi.core.common.Constants
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.history.interactor.GetNextChapters
import tachiyomi.domain.library.service.LibraryPreferences
import tachiyomi.domain.release.interactor.GetApplicationRelease
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.components.material.padding
import tachiyomi.presentation.core.util.LocalIsTv
import tachiyomi.presentation.core.util.collectAsState
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlin.time.times

class MainActivity : BaseActivity() {

    private val graph: AppGraph by lazy { metroGraph() }

    @Inject private lateinit var libraryPreferences: LibraryPreferences

    @Inject private lateinit var preferences: BasePreferences

    @Inject private lateinit var downloadCache: DownloadCache

    @Inject private lateinit var chapterCache: ChapterCache

    @Inject private lateinit var databaseRepository: DatabaseRepository

    private val isAppMigrating = MutableStateFlow(Migrator.isRunning)

    @Inject private lateinit var getIncognitoState: GetIncognitoState

    @Inject private lateinit var extensionManager: ExtensionManager

    @Inject private lateinit var getNextChapters: GetNextChapters

    // To be checked by splash screen. If true then splash screen will be removed.
    var ready = false

    private var navigator: Navigator? = null

    init {
        registerSecureActivity(this)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        graph.inject(this)
        val isLaunch = savedInstanceState == null

        // Prevent splash screen showing up on configuration changes
        val splashScreen = if (isLaunch) installSplashScreen() else null

        super.onCreate(savedInstanceState)

        lifecycleScope.launch {
            Migrator.awaitAndRelease()
            isAppMigrating.value = false
        }
        // Uncaught on purpose: a failed database migration otherwise leaves the migrating screen up for good,
        // while the crash screen tells what went wrong and lets the logs be shared
        lifecycleScope.launch { databaseRepository.awaitOpen() }

        // Do not let the launcher create a new activity http://stackoverflow.com/questions/16283079
        if (!isTaskRoot) {
            finish()
            return
        }

        setComposeContent {
            val appMigrating by isAppMigrating.collectAsState()
            val databaseMigrating by databaseRepository.isMigrating.collectAsState()
            val migrating = appMigrating || databaseMigrating
            var migratingSince by remember { mutableStateOf(if (migrating) TimeSource.Monotonic.markNow() else null) }
            LaunchedEffect(migrating) {
                val since = migratingSince
                if (migrating) {
                    if (since == null) migratingSince = TimeSource.Monotonic.markNow()
                } else if (since != null) {
                    // A migration that finishes right away would otherwise only flash the screen
                    delay(MIGRATING_SCREEN_MIN_DURATION - since.elapsedNow())
                    migratingSince = null
                }
            }
            if (migrating || migratingSince != null) {
                AppMigratingScreen()
                // Release the splash screen so the reason for the wait shows
                LaunchedEffect(Unit) { ready = true }
                return@setComposeContent
            }

            val context = LocalContext.current

            var incognito by remember { mutableStateOf(false) }
            val downloadOnly by preferences.downloadedOnly.collectAsState()
            val indexing by downloadCache.isInitializing.collectAsState()

            val isSystemInDarkTheme = isSystemInDarkTheme()
            val statusBarBackgroundColor = when {
                indexing -> IndexingBannerBackgroundColor
                downloadOnly -> DownloadedOnlyBannerBackgroundColor
                incognito -> IncognitoModeBannerBackgroundColor
                else -> MaterialTheme.colorScheme.surface
            }
            LaunchedEffect(isSystemInDarkTheme, statusBarBackgroundColor) {
                // Draw edge-to-edge and set system bars color to transparent
                val lightStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.BLACK)
                val darkStyle = SystemBarStyle.dark(Color.TRANSPARENT)
                enableEdgeToEdge(
                    statusBarStyle = if (statusBarBackgroundColor.luminance() > 0.5) lightStyle else darkStyle,
                    navigationBarStyle = if (isSystemInDarkTheme) darkStyle else lightStyle,
                )
            }

            Navigator(
                screen = if (LocalIsTv.current) TvRootScreen else HomeScreen,
                disposeBehavior = NavigatorDisposeBehavior(disposeNestedNavigators = false, disposeSteps = true),
            ) { navigator ->
                LaunchedEffect(navigator) {
                    this@MainActivity.navigator = navigator

                    if (isLaunch) {
                        // Set start screen
                        handleIntentAction(intent, navigator)

                        // Reset Incognito Mode on relaunch
                        preferences.incognitoMode.set(false)
                    }
                }
                LaunchedEffect(navigator.lastItem) {
                    (navigator.lastItem as? BrowseSourceScreen)?.sourceId
                        .let(getIncognitoState::subscribe)
                        .collectLatest { incognito = it }
                }

                val scaffoldInsets = WindowInsets.navigationBars.only(WindowInsetsSides.Horizontal)
                Scaffold(
                    topBar = {
                        AppStateBanners(
                            downloadedOnlyMode = downloadOnly,
                            incognitoMode = incognito,
                            indexing = indexing,
                            modifier = Modifier.windowInsetsPadding(scaffoldInsets),
                        )
                    },
                    contentWindowInsets = scaffoldInsets,
                ) { contentPadding ->
                    // Consume insets already used by app state banners
                    Box {
                        // Shows current screen
                        DefaultNavigatorScreenTransition(
                            navigator = navigator,
                            modifier = Modifier
                                .padding(contentPadding)
                                .consumeWindowInsets(contentPadding),
                        )

                        // Draw navigation bar scrim when needed
                        if (remember { isNavigationBarNeedsScrim() }) {
                            Spacer(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .fillMaxWidth()
                                    .windowInsetsBottomHeight(WindowInsets.navigationBars)
                                    .alpha(0.8f)
                                    .background(MaterialTheme.colorScheme.surfaceContainer),
                            )
                        }
                    }
                }

                // Pop source-related screens when incognito mode is turned off
                LaunchedEffect(Unit) {
                    preferences.incognitoMode.changes()
                        .drop(1)
                        .filter { !it }
                        .onEach {
                            val currentScreen = navigator.lastItem
                            if (currentScreen is BrowseSourceScreen ||
                                (currentScreen is MangaScreen && currentScreen.fromSource)
                            ) {
                                navigator.popUntilRoot()
                            }
                        }
                        .launchIn(this)
                }

                HandleOnNewIntent(context = context, navigator = navigator)

                if (!isBenchmarkBuildType) {
                    if (isLaunch) CheckForUpdates()
                    ShowOnboarding()
                    ShowWhatsNew()
                }
            }
        }

        val startTime = System.currentTimeMillis()
        splashScreen?.setKeepOnScreenCondition {
            val elapsed = System.currentTimeMillis() - startTime
            elapsed <= SPLASH_MIN_DURATION || (!ready && elapsed <= SPLASH_MAX_DURATION)
        }
        setSplashScreenExitAnimation(splashScreen)

        if (isLaunch && libraryPreferences.autoClearChapterCache.get()) {
            lifecycleScope.launch { chapterCache.clear() }
        }
    }

    override fun onProvideAssistContent(outContent: AssistContent) {
        super.onProvideAssistContent(outContent)
        when (val screen = navigator?.lastItem) {
            is AssistContentScreen -> {
                screen.onProvideAssistUrl()?.let { outContent.webUri = it.toUri() }
            }
        }
    }

    override fun reportFullyDrawn() {
        try {
            super.reportFullyDrawn()
        } catch (e: SecurityException) {
            // Some Samsung Android 9 to 11 builds deny the platform's fully drawn broadcast
            // and the report only feeds startup metrics, so it shouldn't crash the app
            logcat(LogPriority.WARN, e)
        }
    }

    @Composable
    private fun HandleOnNewIntent(context: Context, navigator: Navigator) {
        LaunchedEffect(Unit) {
            callbackFlow {
                val componentActivity = context as ComponentActivity
                val consumer = Consumer<Intent> { trySend(it) }
                componentActivity.addOnNewIntentListener(consumer)
                awaitClose { componentActivity.removeOnNewIntentListener(consumer) }
            }
                .collectLatest { handleIntentAction(it, navigator) }
        }
    }

    @Composable
    private fun CheckForUpdates() {
        val context = LocalContext.current
        val navigator = LocalNavigator.currentOrThrow

        // App updates
        LaunchedEffect(Unit) {
            if (!updaterEnabled) return@LaunchedEffect
            // On every app open: each time the app comes to the foreground.
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                try {
                    val result = context.appGraph.updateChecker.checkForUpdate()
                    if (
                        result is GetApplicationRelease.Result.NewUpdate &&
                        result.release.version != preferences.skippedAppUpdate.get() &&
                        navigator.items.none { it is NewUpdateScreen }
                    ) {
                        val updateScreen = NewUpdateScreen(
                            versionName = result.release.version,
                            changelogInfo = result.release.info,
                            releaseLink = result.release.releaseLink,
                            downloadLink = result.release.downloadLink,
                        )
                        navigator.push(updateScreen)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    logcat(LogPriority.ERROR, e)
                }
            }
        }

        // Extensions updates
        LaunchedEffect(Unit) {
            try {
                extensionManager.checkForUpdates()
            } catch (e: Exception) {
                logcat(LogPriority.ERROR, e)
            }
        }
    }

    @Composable
    private fun ShowOnboarding() {
        val navigator = LocalNavigator.currentOrThrow

        // TVs open straight on their own shell: the onboarding is the phone's setup flow (themes, storage,
        // permissions) and Back doesn't leave it, so a TV that never finished it showed it on every launch.
        val isTv = LocalIsTv.current
        LaunchedEffect(Unit) {
            if (isTv) return@LaunchedEffect
            if (!preferences.shownOnboardingFlow.get() && navigator.lastItem !is OnboardingScreen) {
                navigator.push(OnboardingScreen())
            }
        }
    }

    @Composable
    private fun ShowWhatsNew() {
        val seen = preferences.whatsNewSeenVersion
        val since = remember { seen.get() }
        var show by remember {
            mutableStateOf(
                shouldShowWhatsNew(seen.get(), BuildConfig.VERSION_CODE, preferences.shownOnboardingFlow.get()),
            )
        }
        LaunchedEffect(Unit) { if (!show) seen.set(BuildConfig.VERSION_CODE) }
        val navigator = LocalNavigator.current
        if (show) {
            WhatsNewSheet(
                sinceVersion = since,
                onSetUpAccount = { navigator?.push(mihon.feature.account.AccountSettingsScreen) },
                onDismissRequest = {
                    seen.set(BuildConfig.VERSION_CODE)
                    show = false
                },
            )
        }
    }

    /**
     * The launch intro's exit (docs/brand-launch-animation.md in the monorepo): the logo grows 14 % and fades
     * while the splash fades into the app. Android 12+ has just played the animated icon
     * (splash_icon_animated); older Android shows the still logo, and its content also slides up a little.
     *
     * Before Android 12 the status and navigation bar color is set to transparent while the custom animation
     * runs and restored after it.
     */
    @Suppress("Deprecation")
    private fun setSplashScreenExitAnimation(splashScreen: SplashScreen?) {
        if (splashScreen == null) return
        val root = findViewById<View>(android.R.id.content)
        val legacy = Build.VERSION.SDK_INT < Build.VERSION_CODES.S
        if (legacy) {
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
        }

        splashScreen.setOnExitAnimationListener { splashProvider ->
            val icon = splashProvider.iconView
            // For some reason the SplashScreen applies (incorrect) Y translation to the iconView
            if (legacy) icon.translationY = 0F

            val logoAnim = ValueAnimator.ofFloat(0F, 1F).apply {
                interpolator = PathInterpolator(0.4F, 0F, 0.7F, 0.2F)
                duration = SPLASH_EXIT_LOGO_DURATION
                addUpdateListener { va ->
                    val value = va.animatedValue as Float
                    icon.alpha = 1F - value
                    icon.scaleX = 1F + 0.14F * value
                    icon.scaleY = 1F + 0.14F * value
                }
            }

            val splashAnim = ValueAnimator.ofFloat(1F, 0F).apply {
                interpolator = PathInterpolator(0.2F, 0F, 0.2F, 1F)
                duration = SPLASH_EXIT_ANIM_DURATION
                startDelay = SPLASH_EXIT_FADE_DELAY
                addUpdateListener { va ->
                    val value = va.animatedValue as Float
                    splashProvider.view.alpha = value
                }
                doOnEnd {
                    splashProvider.remove()
                }
            }

            if (legacy) {
                ValueAnimator.ofFloat(1F, 0F).apply {
                    interpolator = LinearOutSlowInInterpolator()
                    duration = SPLASH_EXIT_ANIM_DURATION
                    addUpdateListener { va ->
                        val value = va.animatedValue as Float
                        root.translationY = value * 16.dpToPx
                    }
                }.start()
            }
            logoAnim.start()
            splashAnim.start()
        }
    }

    private fun handleIntentAction(intent: Intent, navigator: Navigator): Boolean {
        val notificationId = intent.getIntExtra("notificationId", -1)
        if (notificationId > -1) {
            NotificationReceiver.dismissNotification(
                applicationContext,
                notificationId,
                intent.getIntExtra("groupId", 0),
            )
        }

        val tabToOpen = when (intent.action) {
            Constants.SHORTCUT_LIBRARY -> HomeScreen.Tab.Library()
            Constants.SHORTCUT_MANGA -> {
                val idToOpen = intent.extras?.getLong(Constants.MANGA_EXTRA) ?: return false
                navigator.popUntilRoot()
                HomeScreen.Tab.Library(idToOpen)
            }
            Constants.SHORTCUT_UPDATES -> HomeScreen.Tab.Updates
            Constants.SHORTCUT_HISTORY -> HomeScreen.Tab.History
            Constants.SHORTCUT_SOURCES -> HomeScreen.Tab.Browse(false)
            Constants.SHORTCUT_EXTENSIONS -> HomeScreen.Tab.Browse(true)
            Constants.SHORTCUT_DOWNLOADS -> {
                navigator.popUntilRoot()
                HomeScreen.Tab.More(toDownloads = true)
            }
            Intent.ACTION_APPLICATION_PREFERENCES -> {
                navigator.popUntilRoot()
                navigator.push(SettingsScreen())
                null
            }
            HabitsShortcuts.ACTION_CONTINUE_READING -> {
                lifecycleScope.launch {
                    val chapter = getNextChapters.await(onlyUnread = false).firstOrNull()
                    if (chapter != null) {
                        startActivity(ReaderActivity.newIntent(this@MainActivity, chapter.mangaId, chapter.id))
                    } else {
                        toast(MR.strings.no_next_chapter)
                    }
                }
                HomeScreen.Tab.History
            }
            HabitsShortcuts.ACTION_TODAY -> {
                navigator.popUntilRoot()
                navigator.push(TodayScreen())
                null
            }
            HabitsShortcuts.ACTION_CARDS -> {
                navigator.popUntilRoot()
                navigator.push(CardsHubScreen())
                null
            }
            ArenaAlerts.ACTION_OPEN_ARENA -> {
                navigator.popUntilRoot()
                navigator.push(ArenaScreen())
                null
            }
            SourceHealthMonitor.ACTION_OPEN_SOURCE_HEALTH -> {
                navigator.popUntilRoot()
                navigator.push(SourceHealthScreen())
                null
            }
            Intent.ACTION_SEARCH, Intent.ACTION_SEND, "com.google.android.gms.actions.SEARCH_ACTION" -> {
                // If the intent match the "standard" Android search intent
                // or the Google-specific search intent (triggered by saying or typing "search *query* on *Tachiyomi*" in Google Search/Google Assistant)

                // Get the search query provided in extras, and if not null, perform a global search with it.
                val query = intent.getStringExtra(SearchManager.QUERY) ?: intent.getStringExtra(Intent.EXTRA_TEXT)
                if (!query.isNullOrEmpty()) {
                    navigator.popUntilRoot()
                    navigator.push(DeepLinkScreen(query))
                }
                null
            }
            INTENT_OPEN_MEDIA -> {
                val url = intent.getStringExtra(INTENT_MEDIA_URL)
                val sourceId = intent.getLongExtra(INTENT_MEDIA_SOURCE, -1)
                // Already on that page (the player left for its Where to watch): it stays, no second copy.
                val onPage = url != null && (navigator.lastItem as? MediaDetailScreen)?.shows(sourceId, url) == true
                if (url != null && sourceId != -1L && !onPage) {
                    navigator.push(
                        MediaDetailScreen(
                            sourceId,
                            url,
                            intent.getStringExtra(INTENT_MEDIA_TITLE),
                            intent.getStringExtra(INTENT_MEDIA_COVER),
                        ),
                    )
                }
                null
            }
            INTENT_SEARCH -> {
                val query = intent.getStringExtra(INTENT_SEARCH_QUERY)
                if (!query.isNullOrEmpty()) {
                    val filter = intent.getStringExtra(INTENT_SEARCH_FILTER)
                    navigator.popUntilRoot()
                    navigator.push(GlobalSearchScreen(query, filter))
                }
                null
            }
            Intent.ACTION_VIEW -> {
                // Handling opening of backup files
                if (intent.data.toString().endsWith(".tachibk")) {
                    navigator.popUntilRoot()
                    navigator.push(RestoreBackupScreen(intent.data.toString()))
                }
                // Yorin account: a device asking to be signed in (AccountLinkActivity passes it on)
                else if (intent.data?.scheme == "yorin") {
                    AccountLinks.handle(this, intent.data!!, navigator)
                }
                // Deep link to add extension store
                else if (intent.isAddExtensionStoreIntent()) {
                    intent.data?.getQueryParameter("url")?.let { repoUrl ->
                        navigator.popUntilRoot()
                        navigator.push(ExtensionStoresScreen(repoUrl))
                    }
                }
                null
            }
            else -> return false
        }

        if (tabToOpen != null) {
            lifecycleScope.launch { HomeScreen.openTab(tabToOpen) }
        }

        ready = true
        return true
    }

    private fun Intent.isAddExtensionStoreIntent(): Boolean {
        return (scheme == "tachiyomi" && data?.host == "add-repo") ||
            (scheme == "mihon" && data?.host == "extension-store")
    }

    companion object {
        const val INTENT_SEARCH = "eu.kanade.tachiyomi.SEARCH"
        const val INTENT_SEARCH_QUERY = "query"
        const val INTENT_SEARCH_FILTER = "filter"

        /** Opens a media title's page (the TV player's "Title page"). */
        const val INTENT_OPEN_MEDIA = "app.yorin.OPEN_MEDIA"
        const val INTENT_MEDIA_SOURCE = "sourceId"
        const val INTENT_MEDIA_URL = "url"
        const val INTENT_MEDIA_TITLE = "title"
        const val INTENT_MEDIA_COVER = "cover"
    }
}

// Splash screen
// The animated icon (Android 12+) closes its ring and lights the star by 640 ms; the still one needs less.
private val SPLASH_MIN_DURATION = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) 640 else 500 // ms
private const val SPLASH_MAX_DURATION = 5000 // ms
private const val SPLASH_EXIT_ANIM_DURATION = 300L // ms
private const val SPLASH_EXIT_FADE_DELAY = 40L // ms
private const val SPLASH_EXIT_LOGO_DURATION = 260L // ms

private val MIGRATING_SCREEN_MIN_DURATION = 1.seconds
