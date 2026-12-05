package mihon.feature.account

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.edit
import androidx.core.net.toUri
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.network.dohCloudflare
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.runtime.AndroidKeystoreSecretCipher
import okhttp3.Dns
import okhttp3.OkHttpClient
import shiori.data.media.AccountMediaSource
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.core.common.util.system.logcat
import tachiyomi.data.account.AccountMangaSource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.util.isTelevision
import yorin.account.AccountApi
import yorin.account.AccountConfig
import yorin.account.AccountError
import yorin.account.AccountStorage
import yorin.account.Activity
import yorin.account.Approved
import yorin.account.AuthLinks
import yorin.account.BetaStatus
import yorin.account.Counts
import yorin.account.Device
import yorin.account.Friend
import yorin.account.FriendRequest
import yorin.account.Keys
import yorin.account.Pkce
import yorin.account.Profile
import yorin.account.Provider
import yorin.account.QrStart
import yorin.account.Recommendation
import yorin.account.Redeem
import yorin.account.Session
import yorin.account.SharedItem
import yorin.account.SyncEngine
import yorin.account.SyncReport
import yorin.account.SyncStore
import yorin.account.ThisDevice
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.UUID
import java.util.concurrent.TimeUnit

/**
 * The optional Yorin account (contracts/fixtures/sync/README.md): sign-in, the session, this device, cloud sync of the
 * manga and media library, and friends. Every part of the app works without it.
 */
@Inject
@SingleIn(AppScope::class)
class YorinAccount(
    private val context: Context,
    val preferences: AccountPreferences,
    internal val mangaSource: AccountMangaSource,
    private val mediaSource: AccountMediaSource,
    @AppCoroutineScope private val scope: CoroutineScope,
) {
    data class State(
        val session: Session? = null,
        val profile: Profile? = null,
        val syncing: Boolean = false,
        /** Unix ms of the last finished sync, 0 never. */
        val lastSync: Long = 0,
        val counts: Counts? = null,
        /** Why the last sync failed. */
        val syncError: String? = null,
        /** The closed beta as the last sync found it; null before the first one. */
        val beta: BetaStatus? = null,
    ) {
        /** Waitlisted or refused: no syncing, the account screen shows the waitlist instead. */
        val held: Boolean get() = beta == BetaStatus.WAITLIST || beta == BetaStatus.BLOCKED

        val signedIn: Boolean get() = session != null
        val userId: String? get() = session?.userId
        val displayName: String get() = profile?.displayName?.ifBlank { null } ?: session?.name
            ?: session?.email.orEmpty()
        val avatarUrl: String? get() = profile?.avatarUrl ?: session?.avatarUrl
    }

    private val secure = context.getSharedPreferences("yorin_account", Context.MODE_PRIVATE)
    private val http = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .dns(SystemThenDoh(OkHttpClient.Builder().dohCloudflare().build().dns))
        .build()
    val api = AccountApi(http)
    private val store: SyncStore by lazy { AccountStorage.open(context) }
    private val engine by lazy { SyncEngine(api, store, AndroidLocalLibrary(mangaSource, mediaSource)) }

    private val _state = MutableStateFlow(State(session = loadSession()))
    val state: StateFlow<State> = _state.asStateFlow()

    /** Friends and recommendations to this account, for the Settings badge and Library's "From friends". */
    data class Social(
        val friends: List<Friend> = emptyList(),
        val inbox: List<Recommendation> = emptyList(),
        /** Unix ms of the last refresh, 0 never. */
        val loadedAt: Long = 0,
    ) {
        val unseen: List<Recommendation> get() = inbox.filter { !it.seen }
        val incoming: List<Friend> get() = friends.filter { it.incoming && !it.accepted }

        /** Unseen recommendations plus friend requests waiting for an answer. */
        val pending: Int get() = unseen.size + incoming.size

        fun name(userId: String): String? = friends.firstOrNull { it.userId == userId }?.displayName
    }

    private val _social = MutableStateFlow(Social())
    val social: StateFlow<Social> = _social.asStateFlow()
    private var socialJob: Job? = null

    private val sessionLock = Mutex()
    private var syncJob: Job? = null

    val isTv: Boolean get() = context.isTelevision()

    /** This install as the account's device list shows it. */
    val device: ThisDevice
        get() = ThisDevice(
            id = installId(),
            name = Settings.Global.getString(context.contentResolver, "device_name")?.takeIf(String::isNotBlank)
                ?: Build.MODEL,
            platform = if (isTv) "tv" else "android",
            appVersion = BuildConfig.VERSION_NAME,
        )

    /** This build has an account backend (`AccountConfig`); without one the feature is hidden and never signed in. */
    val available: Boolean get() = AccountConfig.isConfigured

    private val active: Boolean get() = available && preferences.enabled.get() && _state.value.signedIn

    init {
        scope.launch {
            val stats = runCatching { store.metaLong(SyncStore.META_LAST_SYNC) to store.counts() }.getOrNull()
            if (stats != null) _state.update { it.copy(lastSync = stats.first, counts = stats.second) }
        }
        watchChanges()
        scope.launch {
            combine(preferences.enabled.changes(), state.map { it.userId }) { on, user -> on && user != null }
                .distinctUntilChanged()
                .collectLatest { on -> if (on) refreshSocial() else _social.value = Social() }
        }
    }

    // Session

    private fun loadSession(): Session? = if (!AccountConfig.isConfigured) {
        null
    } else {
        runCatching {
            secure.getString(KEY_SESSION, null)?.let {
                Json.decodeFromString<Session>(AndroidKeystoreSecretCipher.decrypt(it))
            }
        }.getOrNull()
    }

    private fun saveSession(session: Session?) {
        secure.edit {
            if (session == null) {
                remove(KEY_SESSION)
            } else {
                putString(
                    KEY_SESSION,
                    AndroidKeystoreSecretCipher.encrypt(Json.encodeToString(Session.serializer(), session)),
                )
            }
        }
        _state.update { it.copy(session = session, profile = if (session == null) null else it.profile) }
    }

    private fun installId(): String = secure.getString(KEY_INSTALL_ID, null) ?: UUID.randomUUID().toString().also {
        secure.edit { putString(KEY_INSTALL_ID, it) }
    }

    /** A fresh access token: refreshed a minute before it expires; a refused refresh signs this device out. */
    suspend fun token(): String = sessionLock.withLock {
        val session = _state.value.session ?: throw AccountError.SignedOut()
        if (!session.needsRefresh(System.currentTimeMillis())) return session.accessToken
        try {
            val fresh = api.refresh(session.refreshToken)
            saveSession(fresh)
            fresh.accessToken
        } catch (e: AccountError.SignedOut) {
            signOutLocally()
            throw e
        }
    }

    /** Runs [block] with a token; a 401 signs this device out. */
    private suspend fun <T> authed(block: suspend (token: String, userId: String) -> T): T {
        val token = token()
        val userId = _state.value.userId ?: throw AccountError.SignedOut()
        return try {
            block(token, userId)
        } catch (e: AccountError.SignedOut) {
            signOutLocally()
            throw e
        }
    }

    // Sign-in

    /** Opens the provider's page in a Custom Tab; it comes back as `yorin://auth-callback` to [handleLink]. */
    fun signIn(activity: Context, provider: Provider) {
        val pkce = Pkce.create()
        secure.edit { putString(KEY_VERIFIER, pkce.verifier) }
        val intent = Intent(
            Intent.ACTION_VIEW,
            AuthLinks.authorizeUrl(AccountConfig.URL, provider, pkce.challenge).toUri(),
        )
            // A Custom Tab when the browser has them (the support library's session extra), else the browser itself.
            .putExtras(Bundle().apply { putBinder("android.support.customtabs.extra.SESSION", null) })
        if (activity !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        activity.startActivity(intent)
    }

    /** Finishes the browser sign-in from the redirect. */
    suspend fun completeSignIn(link: String) {
        val code = AuthLinks.parseCallback(link)
        val verifier = secure.getString(KEY_VERIFIER, null)
            ?: throw AccountError.Invalid("This sign-in was started elsewhere. Try again from Settings.")
        val session = api.exchangeCode(code, verifier)
        secure.edit { remove(KEY_VERIFIER) }
        onSignedIn(session)
    }

    /** [completeSignIn] in the background, with a toast either way (the redirect's activity is already gone). */
    fun finishSignIn(link: String) {
        scope.launch {
            val result = runCatching { completeSignIn(link) }
            withContext(Dispatchers.Main) {
                result
                    .onSuccess {
                        context.toast(context.stringResource(MR.strings.account_signed_in_as, _state.value.displayName))
                    }
                    .onFailure {
                        context.toast(context.stringResource(MR.strings.account_sign_in_failed, it.message.orEmpty()))
                    }
            }
        }
    }

    /** New device side of the QR login. */
    suspend fun qrStart(): QrStart = api.qrStart(device.name, device.platform)

    /** One poll; true once this device is signed in. */
    suspend fun qrStep(code: String): Boolean {
        val session = api.qrStep(code) ?: return false
        onSignedIn(session)
        return true
    }

    /** Phone side: signs the device that shows [code] in to this account. */
    suspend fun approve(code: String): Approved = authed { token, _ -> api.qrApprove(code, token) }

    private suspend fun onSignedIn(session: Session) {
        saveSession(session)
        _state.update { it.copy(beta = null) }
        withContext(Dispatchers.IO) { store.bindUser(session.userId) }
        runCatching { api.registerDevice(session.accessToken, device) }
            .onFailure { logcat(LogPriority.WARN, it) { "Yorin account: device registration failed" } }
        runCatching {
            val profile = api.profile(session.accessToken, session.userId)
            // The name starts as the Google or Discord one.
            if (profile.displayName.isBlank() && !session.name.isNullOrBlank()) {
                api.updateProfile(session.accessToken, session.userId, displayName = session.name)
                profile.copy(displayName = Profile.cleanName(session.name!!))
            } else {
                profile
            }
        }.onSuccess { p -> _state.update { it.copy(profile = p) } }
        requestSync()
    }

    /** The code of a `yorin://login?code=` link. */
    fun loginCode(uri: Uri): String? = AuthLinks.parseLoginLink(uri.toString())

    fun isAuthCallback(uri: Uri): Boolean = AuthLinks.isCallback(uri.toString())

    // Profile and devices

    suspend fun refreshProfile() {
        val profile = authed { token, userId -> api.profile(token, userId) }
        _state.update { it.copy(profile = profile) }
    }

    suspend fun rename(name: String) {
        authed { token, userId -> api.updateProfile(token, userId, displayName = name) }
        _state.update { it.copy(profile = it.profile?.copy(displayName = Profile.cleanName(name))) }
    }

    suspend fun setShareActivity(share: Boolean) {
        authed { token, userId -> api.updateProfile(token, userId, shareActivity = share) }
        _state.update { it.copy(profile = it.profile?.copy(shareActivity = share)) }
    }

    suspend fun devices(): List<Device> = authed { token, _ -> api.devices(token) }

    suspend fun removeDevice(id: String) = authed { token, _ -> api.removeDevice(token, id) }

    suspend fun exportTo(uri: Uri) {
        val text = authed { token, _ -> api.exportAccount(token) }
        withContext(Dispatchers.IO) {
            context.contentResolver.openOutputStream(uri, "wt")?.use { it.write(text.toByteArray()) }
                ?: throw AccountError.Invalid("Couldn't write the file")
        }
    }

    /** Signs out here; the library stays. */
    suspend fun signOut() {
        val token = _state.value.session?.accessToken
        if (token != null) runCatching { api.logout(token) }
        signOutLocally()
    }

    suspend fun deleteAccount() {
        authed { token, _ -> api.deleteAccount(token) }
        signOutLocally()
    }

    private suspend fun signOutLocally() {
        syncJob?.cancel()
        saveSession(null)
        withContext(Dispatchers.IO) { runCatching { store.forget() } }
        _state.update { State() }
    }

    // Sync

    /** Syncs after [delayMs]; a newer request replaces a waiting one. */
    fun requestSync(delayMs: Long = 0) {
        if (!active) return
        // On the waitlist only app start, the foreground and Sync now check again, not every change.
        if (delayMs > 0 && _state.value.held) return
        syncJob?.cancel()
        syncJob = scope.launch {
            delay(delayMs)
            runCatching { syncNow() }
        }
    }

    /** App start and every return to the foreground, at most once a minute. */
    fun onForeground() {
        if (System.currentTimeMillis() - _state.value.lastSync > FOREGROUND_GAP_MS) requestSync()
        if (System.currentTimeMillis() - _social.value.loadedAt > SOCIAL_GAP_MS) refreshSocial()
    }

    suspend fun syncNow(): SyncReport {
        _state.update { it.copy(syncing = true, syncError = null) }
        return try {
            val report = authed { token, userId ->
                val report = withContext(Dispatchers.IO) { engine.run(token, userId) }
                runCatching { api.touchDevice(token, device.id, device.appVersion) }
                if (_state.value.profile?.shareActivity == true) {
                    report.added.take(MAX_POSTS).forEach { row ->
                        runCatching { api.postActivity(token, "added", row.kind ?: "manga", sharedItem(row)) }
                    }
                }
                report
            }
            _state.update {
                it.copy(
                    syncing = false,
                    lastSync = System.currentTimeMillis(),
                    counts = report.counts,
                    syncError = null,
                    beta = BetaStatus.APPROVED,
                )
            }
            report
        } catch (e: AccountError.Waitlist) {
            _state.update { it.copy(syncing = false, syncError = null, beta = BetaStatus.WAITLIST) }
            SyncReport()
        } catch (e: AccountError.Blocked) {
            _state.update { it.copy(syncing = false, syncError = null, beta = BetaStatus.BLOCKED) }
            SyncReport()
        } catch (e: Exception) {
            logcat(LogPriority.WARN, e) { "Yorin account: sync failed" }
            _state.update { it.copy(syncing = false, syncError = e.message) }
            throw e
        }
    }

    /** Local changes are noted at once and synced 10 s after the last one. */
    @OptIn(FlowPreview::class, kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    private fun watchChanges() {
        scope.launch {
            combine(preferences.enabled.changes(), state.map { it.signedIn }) { on, signedIn -> on && signedIn }
                .distinctUntilChanged()
                .flatMapLatest { on -> if (on) merge(mangaSource.changes(), mediaSource.changes()) else emptyFlow() }
                .debounce(CHANGE_DEBOUNCE_MS)
                .collectLatest {
                    val changed = runCatching { withContext(Dispatchers.IO) { engine.scan() } }.getOrDefault(false)
                    if (changed && !_state.value.held) requestSync()
                }
        }
    }

    private fun sharedItem(row: yorin.account.SyncRow): SharedItem {
        val d = row.data
        fun s(k: String) = (d[k] as? kotlinx.serialization.json.JsonPrimitive)?.takeIf { it.isString }?.content
        val ids = (d["external_ids"] as? kotlinx.serialization.json.JsonObject)
            ?.mapValues { (_, v) -> (v as? kotlinx.serialization.json.JsonPrimitive)?.content.orEmpty() }
            .orEmpty()
        return SharedItem(
            title = s("title").orEmpty(),
            cover = s("cover")?.takeIf { it.startsWith("http") },
            itemKey = row.key,
            externalIds = ids.filterValues(String::isNotEmpty),
            sourceId = s("source_id") ?: Keys.parseItem(row.key)?.sourceId?.toString().orEmpty(),
            url = s("url") ?: Keys.parseItem(row.key)?.url.orEmpty(),
        )
    }

    /** Redeems a closed-beta invite code; once approved, syncs and loads friends at once. */
    suspend fun redeemInvite(code: String): Redeem {
        val result = authed { token, _ -> api.redeemInvite(token, code) }
        when (result) {
            Redeem.APPROVED -> {
                _state.update { it.copy(beta = BetaStatus.APPROVED) }
                requestSync()
                refreshSocial()
            }
            Redeem.BLOCKED -> _state.update { it.copy(beta = BetaStatus.BLOCKED) }
            else -> Unit
        }
        return result
    }

    // Friends

    suspend fun friends(): List<Friend> = authed { token, _ -> api.friends(token) }

    /** What the Friends screen just loaded, so badges match it without another request. */
    fun publishSocial(friends: List<Friend>, inbox: List<Recommendation>) {
        _social.value = Social(friends, inbox, System.currentTimeMillis())
    }

    /** Reloads [social] in the background; a failure keeps what was there. */
    fun refreshSocial() {
        if (!active || _state.value.held) {
            _social.value = Social()
            return
        }
        socialJob?.cancel()
        socialJob = scope.launch {
            runCatching { Social(friends(), inbox(), System.currentTimeMillis()) }
                .onSuccess { _social.value = it }
                .onFailure { logcat(LogPriority.WARN, it) { "Yorin account: friends refresh failed" } }
        }
    }

    suspend fun requestFriend(code: String): FriendRequest = authed { token, _ -> api.requestFriend(token, code) }

    suspend fun acceptFriend(user: String) = authed { token, _ -> api.acceptFriend(token, user) }

    suspend fun removeFriend(user: String) = authed { token, me -> api.removeFriend(token, me, user) }

    suspend fun inbox(): List<Recommendation> = authed { token, me -> api.inbox(token, me) }

    /** Marks a recommendation seen, here at once and then on the server. */
    suspend fun markSeen(id: String) {
        _social.update { s -> s.copy(inbox = s.inbox.map { if (it.id == id) it.copy(seen = true) else it }) }
        authed { token, _ -> api.markSeen(token, id) }
    }

    /** Library's "From friends" dismissed: every unseen recommendation becomes seen. */
    suspend fun markAllSeen() {
        val ids = _social.value.unseen.map { it.id }
        ids.forEach { runCatching { markSeen(it) } }
    }

    suspend fun feed(): List<Activity> = authed { token, _ -> api.feed(token) }

    suspend fun recommend(recipients: Collection<String>, kind: String, item: SharedItem, note: String) =
        authed { token, _ -> recipients.forEach { api.recommend(token, it, kind, item, note) } }

    /** A manga as recommendations carry it. */
    suspend fun mangaItem(id: Long, sourceId: Long, url: String, title: String, cover: String?): SharedItem =
        SharedItem(
            title = title,
            cover = cover?.takeIf { it.startsWith("http") },
            itemKey = Keys.manga(sourceId, url),
            externalIds = runCatching { mangaSource.trackerIds()[id].orEmpty() }.getOrDefault(emptyMap()),
            sourceId = sourceId.toString(),
            url = url,
        )

    /** A media title as recommendations carry it. */
    suspend fun mediaItem(id: Long?, sourceId: Long, url: String, title: String, cover: String?): SharedItem =
        SharedItem(
            title = title,
            cover = cover?.takeIf { it.startsWith("http") },
            itemKey = Keys.media(sourceId, url),
            externalIds = id?.let { runCatching { mediaSource.externalIds()[it].orEmpty() }.getOrNull() }.orEmpty()
                .filterKeys { it in setOf("anilist", "mal", "tmdb", "imdb") },
            sourceId = sourceId.toString(),
            url = url,
        )

    companion object {
        private const val KEY_SESSION = "session"
        private const val KEY_INSTALL_ID = "install_id"
        private const val KEY_VERIFIER = "pkce_verifier"
        private const val CHANGE_DEBOUNCE_MS = 10_000L
        private const val FOREGROUND_GAP_MS = 60_000L
        private const val SOCIAL_GAP_MS = 60_000L

        /** Feed posts per sync, so a big import doesn't flood friends' feeds. */
        private const val MAX_POSTS = 3
    }
}

/**
 * The device's DNS first, Cloudflare's DNS over HTTPS when it can't find the account server: some networks' DNS
 * doesn't resolve it (a user's TV did, while their projector on another network did).
 */
private class SystemThenDoh(private val doh: Dns) : Dns {
    override fun lookup(hostname: String): List<InetAddress> = try {
        Dns.SYSTEM.lookup(hostname)
    } catch (e: UnknownHostException) {
        doh.lookup(hostname)
    }
}
