package mihon.feature.transfer

import android.content.Context
import android.net.Uri
import android.os.Build
import androidx.core.content.edit
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesTo
import eu.kanade.tachiyomi.data.backup.BackupDecoder
import eu.kanade.tachiyomi.data.backup.BackupNotifier
import eu.kanade.tachiyomi.data.backup.create.BackupCreator
import eu.kanade.tachiyomi.data.backup.create.BackupOptions
import eu.kanade.tachiyomi.data.backup.restore.BackupRestorer
import eu.kanade.tachiyomi.data.backup.restore.RestoreOptions
import eu.kanade.tachiyomi.data.track.TrackerManager
import eu.kanade.tachiyomi.extension.ExtensionManager
import eu.kanade.tachiyomi.extension.model.Extension
import eu.kanade.tachiyomi.extension.model.InstallStep
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.dropWhile
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import mihon.core.metro.metroGraph
import mihon.domain.extension.repository.ExtensionStoreRepository
import mihon.feature.jssources.JsExtensionManager
import mihon.feature.media.runtime.AndroidKeystoreSecretCipher
import mihon.feature.media.runtime.MediaRepoFormat
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.stremio.AddonPreview
import mihon.feature.media.stremio.StremioAddonManager
import mihon.feature.media.stremio.StremioManifest
import mihon.feature.media.stremio.StremioPreferences
import mihon.feature.media.tracking.tv.TvTrackers
import shiori.domain.media.repository.MediaRepository
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.domain.manga.interactor.GetFavorites
import java.io.File
import kotlin.coroutines.cancellation.CancellationException

/** What the transfer needs from the app graph (merged into it, so the graph itself stays untouched). */
@ContributesTo(AppScope::class)
interface TransferGraph {
    val transferBackupCreatorFactory: BackupCreator.Factory
    val transferBackupRestorerFactory: BackupRestorer.Factory
    val transferBackupNotifier: BackupNotifier
    val transferBackupDecoder: BackupDecoder
    val transferPreferenceStore: PreferenceStore
    val transferTrackerManager: TrackerManager
    val transferTvTrackers: TvTrackers
    val transferStremioAddons: StremioAddonManager
    val transferGetFavorites: GetFavorites
    val transferMediaRepository: MediaRepository
    val transferExtensionManager: ExtensionManager
    val transferExtensionStores: ExtensionStoreRepository
    val transferMediaSources: MediaSourceManager
    val transferStremioPreferences: StremioPreferences
    val transferJsExtensions: JsExtensionManager
}

internal val Context.transferGraph: TransferGraph get() = metroGraph()

/** What the phone sends. */
data class TransferChoices(
    val library: Boolean = true,
    val trackers: Boolean = true,
    val addons: Boolean = true,
    val mediaSources: Boolean = true,
    val extensions: Boolean = true,
    val settings: Boolean = true,
) {
    val any: Boolean get() = library || trackers || addons || mediaSources || extensions || settings
}

/** The phone's side: builds the payload from the full backup, the tracker logins and the add-ons. */
class TransferSender(private val context: Context) {
    private val graph = context.transferGraph

    suspend fun build(choices: TransferChoices): TransferPayload = withContext(Dispatchers.IO) {
        val options = BackupOptions(
            libraryEntries = choices.library,
            categories = choices.library,
            chapters = choices.library,
            tracking = choices.library,
            history = choices.library,
            readEntries = choices.library,
            appSettings = choices.settings,
            extensionStores = false,
            sourceSettings = choices.settings,
            privateSettings = false,
            media = choices.library,
        )
        val backup = if (options.canCreate()) createBackup(options) else null
        val trackerPrefs = if (choices.trackers) trackerPrefs() else emptyList()
        val addons = if (choices.addons) {
            graph.transferStremioAddons.start()
            graph.transferStremioAddons.addons.value.orEmpty()
                .filterNot { it.needsSetup }
                .sortedBy { it.position }
                // `animeUse` stays in the format for older apps; every anime add-on is used now.
                .map { addon -> TransferAddon(addon.url, addon.manifest.raw, addon.enabled, null) }
        } else {
            emptyList()
        }
        val media = graph.transferMediaSources
        if (choices.mediaSources) media.start()
        val extensions = graph.transferExtensionManager
        TransferPayload(
            from = "android",
            device = Build.MODEL.orEmpty(),
            backup = backup?.let(TransferPayload::encodeBackup),
            settings = choices.settings,
            trackerPrefs = trackerPrefs,
            addons = addons,
            extensionRepos = if (choices.extensions) {
                graph.transferExtensionStores.getAll().map {
                    it.indexUrl
                }
            } else {
                emptyList()
            },
            extensions = if (choices.extensions) {
                (extensions.getLoadedExtensions() + extensions.getNotLoadedExtensions())
                    .map { TransferExtension(it.pkgName, it.name, it.store?.indexUrl) }
            } else {
                emptyList()
            },
            // Our JavaScript manga sources (the iOS kind): the TV installs the same ones from the repo.
            mangaSources = if (choices.extensions) {
                jsInstalled(graph.transferJsExtensions).values.flatMap { it.sources }
                    .map { TransferMangaSource(it.id, it.name) }
            } else {
                emptyList()
            },
            mediaSourceRepos = if (choices.mediaSources) {
                media.repositories.value.map { TransferMediaRepo(it.url, it.name, it.kind, it.signingKey) }
            } else {
                emptyList()
            },
            mediaSources = if (choices.mediaSources) {
                // Aniyomi extensions are apks the other device installs itself
                media.installed.value.orEmpty().values.filter { it.entry.format != MediaRepoFormat.ANIYOMI }.map {
                    TransferMediaSource(
                        it.id,
                        it.entry.key,
                        it.entry.name,
                        it.entry.repoUrl,
                        MediaSettingsFiles.read(context, it.id),
                    )
                }
            } else {
                emptyList()
            },
        )
    }

    private suspend fun createBackup(options: BackupOptions): ByteArray {
        val file = File(context.cacheDir, "transfer/outgoing.tachibk")
        file.parentFile?.mkdirs()
        file.delete()
        file.createNewFile()
        try {
            graph.transferBackupCreatorFactory.create(isAutoBackup = false).backup(Uri.fromFile(file), options)
            return file.readBytes()
        } finally {
            file.delete()
        }
    }

    private fun trackerPrefs(): List<TransferPref> =
        graph.transferPreferenceStore.getAll().mapNotNull { (key, value) ->
            if (!TrackerLogins.isTrackerPref(key)) return@mapNotNull null
            when (value) {
                is String -> TransferPref(key, TransferPref.STRING, value).takeIf { value.isNotEmpty() }
                is Long -> TransferPref(key, TransferPref.LONG, value.toString())
                is Int -> TransferPref(key, TransferPref.INT, value.toString())
                is Boolean -> TransferPref(key, TransferPref.BOOLEAN, value.toString())
                is Float -> TransferPref(key, TransferPref.FLOAT, value.toString())
                else -> null
            }
        }
}

/** What the TV shows when it's done. */
data class TransferSummary(
    val titles: Int,
    val trackers: List<String>,
    val addons: Int,
    val mediaSources: Int,
    /** Manga sources set up from our JavaScript extensions. */
    val mangaSources: Int = 0,
    val extensionRepos: Int,
    /** Extensions found in the repos and not installed yet: installed one by one with the system's confirmation. */
    val extensionsToInstall: List<String>,
    val extensionsInstalled: Int = 0,
    val needsLogin: List<String>,
    /** What couldn't be set up on the TV: not found in a repo, or no Android counterpart. */
    val skipped: List<String>,
)

/**
 * The TV's side. Applying outlives the screen (a restore shouldn't stop halfway because the user pressed Back), so
 * its state lives here.
 */
object TransferReceiver {
    sealed interface State {
        data object Idle : State
        data object Applying : State
        data class Installing(val done: Int, val total: Int) : State
        data class Done(val summary: TransferSummary) : State
        data class Failed(val message: String) : State
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mutableState = MutableStateFlow<State>(State.Idle)
    val state: StateFlow<State> = mutableState.asStateFlow()
    private var pending: List<Extension.Available> = emptyList()

    fun reset() {
        if (mutableState.value is State.Done || mutableState.value is State.Failed) mutableState.value = State.Idle
    }

    fun apply(context: Context, plain: ByteArray) {
        mutableState.value = State.Applying
        scope.launch {
            mutableState.value = try {
                State.Done(applyPayload(context.applicationContext, TransferPayload.decode(plain)))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // The message only: never the payload
                State.Failed(e.message ?: e::class.java.simpleName)
            }
        }
    }

    /** Installs the transferred extensions one after another, each with the system installer's confirmation. */
    fun installExtensions(context: Context) {
        val done = mutableState.value as? State.Done ?: return
        val queue = pending
        val manager = context.transferGraph.transferExtensionManager
        scope.launch {
            var installed = 0
            val failed = mutableListOf<String>()
            queue.forEachIndexed { index, extension ->
                mutableState.value = State.Installing(index, queue.size)
                val step = withTimeoutOrNull(INSTALL_TIMEOUT_MS) {
                    manager.installExtension(extension).dropWhile { it == InstallStep.Idle }.first { it.isCompleted() }
                }
                if (step == InstallStep.Installed) installed++ else failed += extension.name
            }
            pending = queue.filter { it.name in failed }
            mutableState.value = State.Done(
                done.summary.copy(
                    extensionsToInstall = failed,
                    extensionsInstalled = done.summary.extensionsInstalled + installed,
                ),
            )
        }
    }

    private suspend fun applyPayload(context: Context, payload: TransferPayload): TransferSummary {
        val graph = context.transferGraph
        val skipped = payload.skipped.toMutableList()
        var titles = 0
        payload.backupBytes()?.let { bytes ->
            val file = File(context.cacheDir, "transfer/incoming.tachibk")
            file.parentFile?.mkdirs()
            try {
                file.writeBytes(bytes)
                val uri = Uri.fromFile(file)
                val metadata = graph.transferBackupDecoder.decodeMetadata(uri)
                titles = metadata.entryCount + metadata.animeEntryCount
                graph.transferBackupRestorerFactory.create(graph.transferBackupNotifier, isSync = false).restore(
                    uri,
                    RestoreOptions(appSettings = payload.settings, sourceSettings = payload.settings),
                )
            } finally {
                file.delete()
            }
        }

        val trackers = applyTrackers(graph, payload)
        val addons = applyAddons(graph, payload)
        val mediaSources = applyMediaSources(context, graph, payload, skipped)

        val stores = graph.transferExtensionStores
        val known = stores.getAll().map { it.indexUrl }.toSet()
        val newRepos = payload.extensionRepos.filter { it !in known }
        var extensionRepos = 0
        newRepos.forEach { url ->
            if (stores.insert(url).isSuccess) extensionRepos++ else skipped += url
        }

        val (mangaSources, apkSources) = installJsSources(graph, payload.mangaSources, skipped)

        val extensions = graph.transferExtensionManager
        pending = emptyList()
        if (payload.extensions.isNotEmpty() || apkSources.isNotEmpty()) {
            extensions.findAvailableExtensions()
            val available = withTimeoutOrNull(AVAILABLE_TIMEOUT_MS) {
                extensions.availableExtensionsFlow.first { it.isNotEmpty() }
            }.orEmpty()
            val loaded = extensions.getLoadedExtensions()
            val plan = ExtensionPlan.resolve(
                wanted = payload.extensions,
                wantedSources = apkSources,
                available = available.map {
                    ExtensionPlan.Candidate(it.pkgName, it.name, it.sources.map { s -> s.id }.toSet())
                },
                installedPkgs = (loaded + extensions.getNotLoadedExtensions()).map { it.pkgName }.toSet(),
                installedSourceIds = loaded.flatMap { it.sources.map { source -> source.id } }.toSet(),
            )
            pending = plan.install.mapNotNull { pkg -> available.firstOrNull { it.pkgName == pkg } }
            skipped += plan.missing
        }

        return TransferSummary(
            titles = titles,
            trackers = trackers.first,
            addons = addons,
            mediaSources = mediaSources,
            mangaSources = mangaSources,
            extensionRepos = extensionRepos,
            extensionsToInstall = pending.map { it.name },
            needsLogin = trackers.second,
            skipped = skipped.distinct(),
        )
    }

    private fun applyTrackers(graph: TransferGraph, payload: TransferPayload): Pair<List<String>, List<String>> {
        val now = System.currentTimeMillis()
        val names = mutableListOf<String>()
        val prefs = payload.trackerPrefs.filter { TrackerLogins.isTrackerPref(it.key) }.toMutableList()
        TrackerLogins.trackerIds(prefs).forEach { id -> graph.transferTrackerManager.get(id)?.name?.let(names::add) }
        if (TrackerLogins.hasTrakt(prefs)) names += "Trakt"
        if (TrackerLogins.hasSimkl(prefs)) names += "Simkl"
        val needsLogin = payload.needsLogin.toMutableList()
        payload.trackers.forEach { login ->
            val mapped = TrackerLogins.prefsFor(login, now)
            if (mapped == null) {
                needsLogin += login.id
            } else {
                names += mapped.first
                prefs += mapped.second
            }
        }
        val store = graph.transferPreferenceStore
        prefs.forEach { pref ->
            when (pref.type) {
                TransferPref.STRING -> store.getString(pref.key, "").set(pref.value)
                TransferPref.LONG -> pref.value.toLongOrNull()?.let { store.getLong(pref.key, 0).set(it) }
                TransferPref.INT -> pref.value.toIntOrNull()?.let { store.getInt(pref.key, 0).set(it) }
                TransferPref.BOOLEAN -> store.getBoolean(pref.key, false).set(pref.value.toBoolean())
                TransferPref.FLOAT -> pref.value.toFloatOrNull()?.let { store.getFloat(pref.key, 0f).set(it) }
            }
        }
        // A fresh login isn't an expired one
        TrackerLogins.trackerIds(prefs).forEach { id ->
            store.getBoolean(Preference.privateKey("pref_tracker_auth_expired_$id"), false).set(false)
        }
        return names.distinct() to needsLogin.distinct()
    }

    private suspend fun applyAddons(graph: TransferGraph, payload: TransferPayload): Int {
        if (payload.addons.isEmpty()) return 0
        val manager = graph.transferStremioAddons
        var count = 0
        payload.addons.forEach { addon ->
            runCatching {
                val manifest = StremioManifest.parse(addon.manifest)
                manager.install(AddonPreview(addon.url, manifest))
                manager.addons.value?.firstOrNull { it.manifest.id == manifest.id }
                    ?.takeIf { it.enabled != addon.enabled }
                    ?.let { manager.setEnabled(it, addon.enabled) }
                count++
            }
        }
        // The phone's order first, then add-ons only the TV had
        val ids = payload.addons.mapNotNull { runCatching { StremioManifest.parse(it.manifest).id }.getOrNull() }
        val installed = manager.addons.value.orEmpty()
        val ordered = ids.mapNotNull { id -> installed.firstOrNull { it.manifest.id == id }?.key }
        manager.reorder(ordered + installed.map { it.key }.filterNot { it in ordered })
        return count
    }

    private suspend fun applyMediaSources(
        context: Context,
        graph: TransferGraph,
        payload: TransferPayload,
        skipped: MutableList<String>,
    ): Int {
        if (payload.mediaSources.isEmpty() && payload.mediaSourceRepos.isEmpty()) return 0
        val manager = graph.transferMediaSources
        manager.start()
        val repoUrls = (payload.mediaSourceRepos.map { it.url } + payload.mediaSources.map { it.repoUrl }).distinct()
        val entries = repoUrls.flatMap { url ->
            runCatching { manager.addRepository(url).entries }.getOrElse {
                skipped += url
                emptyList()
            }
        }
        val installed = manager.installed.value.orEmpty()
        var count = 0
        payload.mediaSources.forEach { source ->
            val entry = entries.firstOrNull { it.sourceId == source.sourceId }
                ?: entries.firstOrNull { it.key == source.key }
            if (entry == null) {
                skipped += source.name
                return@forEach
            }
            // Settings first, so the source loads with them
            MediaSettingsFiles.write(context, entry.sourceId, source.settings)
            if (entry.sourceId in installed) {
                count++
                return@forEach
            }
            runCatching { manager.install(entry) }
                .onSuccess { count++ }
                .onFailure { skipped += source.name }
        }
        return count
    }

    /**
     * Installs the JavaScript extensions carrying [wanted] sources (no confirmation needed, unlike APKs). Returns how
     * many sources are set up and the ones no JavaScript extension has, left for the APK extensions.
     */
    private suspend fun installJsSources(
        graph: TransferGraph,
        wanted: List<TransferMangaSource>,
        skipped: MutableList<String>,
    ): Pair<Int, List<TransferMangaSource>> {
        if (wanted.isEmpty()) return 0 to emptyList()
        val js = graph.transferJsExtensions
        val have = jsInstalled(js).values.flatMap { it.sources.map { source -> source.id } }.toSet()
        val missing = wanted.filterNot { it.id in have }
        if (missing.isEmpty()) return wanted.size to emptyList()
        runCatching { js.refresh() }
        val index = js.available.value
        var count = wanted.size - missing.size
        val rest = mutableListOf<TransferMangaSource>()
        val done = mutableSetOf<String>()
        missing.forEach { source ->
            val info = index.firstOrNull { info -> info.sources.any { it.id.toLongOrNull() == source.id } }
            when {
                info == null -> rest += source
                info.pkg in done -> count++
                else -> runCatching { js.install(info) }
                    .onSuccess {
                        done += info.pkg
                        count++
                    }
                    .onFailure { skipped += source.name }
            }
        }
        return count to rest
    }

    private const val INSTALL_TIMEOUT_MS = 5 * 60_000L
    private const val AVAILABLE_TIMEOUT_MS = 20_000L
}

/** The installed JavaScript extensions, once they've loaded (empty if they don't within 10 s). */
internal suspend fun jsInstalled(js: JsExtensionManager) =
    withTimeoutOrNull(10_000L) { js.installed.filterNotNull().first() }.orEmpty()

/** A media source's settings file, as `SharedPreferencesMediaSettingsStore` keeps it (secrets Keystore-encrypted). */
internal object MediaSettingsFiles {
    private const val VALUE = "value."
    private const val SECRET = "secret."

    private fun prefs(context: Context, sourceId: Long) =
        context.getSharedPreferences("media_source_$sourceId", Context.MODE_PRIVATE)

    fun read(context: Context, sourceId: Long): List<TransferSetting> = prefs(
        context,
        sourceId,
    ).all.mapNotNull { (name, raw) ->
        val text = raw as? String ?: return@mapNotNull null
        when {
            name.startsWith(VALUE) -> TransferSetting(name.removePrefix(VALUE), text)
            name.startsWith(SECRET) -> runCatching { AndroidKeystoreSecretCipher.decrypt(text) }.getOrNull()
                ?.let { TransferSetting(name.removePrefix(SECRET), it, secret = true) }
            else -> null
        }
    }

    fun write(context: Context, sourceId: Long, settings: List<TransferSetting>) {
        if (settings.isEmpty()) return
        prefs(context, sourceId).edit {
            settings.forEach { setting ->
                remove(VALUE + setting.key)
                remove(SECRET + setting.key)
                if (setting.secret) {
                    putString(SECRET + setting.key, AndroidKeystoreSecretCipher.encrypt(setting.value))
                } else {
                    putString(VALUE + setting.key, setting.value)
                }
            }
        }
    }
}

/** Which extensions the TV installs for the transferred ones. */
object ExtensionPlan {
    data class Candidate(val pkgName: String, val name: String, val sourceIds: Set<Long>)
    data class Result(val install: List<String>, val missing: List<String>)

    fun resolve(
        wanted: List<TransferExtension>,
        wantedSources: List<TransferMangaSource>,
        available: List<Candidate>,
        installedPkgs: Set<String>,
        installedSourceIds: Set<Long>,
    ): Result {
        val install = LinkedHashSet<String>()
        val missing = mutableListOf<String>()
        wanted.filterNot { it.pkgName in installedPkgs }.forEach { extension ->
            if (available.any { it.pkgName == extension.pkgName }) {
                install += extension.pkgName
            } else {
                missing +=
                    extension.name
            }
        }
        wantedSources.filterNot { it.id in installedSourceIds }.forEach { source ->
            val match = available.firstOrNull { source.id in it.sourceIds }
            when {
                match == null -> missing += source.name
                match.pkgName !in installedPkgs -> install += match.pkgName
            }
        }
        return Result(install.toList(), missing)
    }
}
