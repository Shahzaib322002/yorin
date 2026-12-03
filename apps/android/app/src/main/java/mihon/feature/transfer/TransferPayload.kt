package mihon.feature.transfer

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.util.Base64

/**
 * What the phone sends the TV, sealed with [TransferCrypto]. Shared with the iOS app (`TVTransferPayload.swift`):
 * fields only get added, never renamed.
 */
@Serializable
data class TransferPayload(
    val v: Int = 1,
    /** "android" or "ios". */
    val from: String,
    val device: String = "",
    /** The full backup (gzipped `.tachibk`), base64; null when the library wasn't picked. */
    val backup: String? = null,
    /** The backup carries the app and source settings. */
    val settings: Boolean = false,
    /** Android → Android: the trackers' private preferences as they are. */
    val trackerPrefs: List<TransferPref> = emptyList(),
    /** From other platforms: tracker logins in a neutral form, see [TrackerLogins]. */
    val trackers: List<TransferTracker> = emptyList(),
    /** Stremio add-ons with their real (configured) URLs. */
    val addons: List<TransferAddon> = emptyList(),
    /** Trackers the sender is logged in to that can't be carried over (log in on the TV). */
    val needsLogin: List<String> = emptyList(),
    /** Manga extension repos (index URLs). */
    val extensionRepos: List<String> = emptyList(),
    /** Installed manga extensions (Android APKs); the TV installs them from its repos. */
    val extensions: List<TransferExtension> = emptyList(),
    /** Manga source ids with no package (iOS JS sources): the TV looks for an extension carrying them. */
    val mangaSources: List<TransferMangaSource> = emptyList(),
    val mediaSourceRepos: List<TransferMediaRepo> = emptyList(),
    /** Installed anime / video JS sources, with their settings; the TV downloads them from their repos. */
    val mediaSources: List<TransferMediaSource> = emptyList(),
    /** What the sender has that can't move to an Android TV. */
    val skipped: List<String> = emptyList(),
) {
    fun backupBytes(): ByteArray? = backup?.let { Base64.getDecoder().decode(it) }

    companion object {
        val json = Json {
            ignoreUnknownKeys = true
            explicitNulls = false
            encodeDefaults = true
        }

        fun decode(bytes: ByteArray): TransferPayload = json.decodeFromString(serializer(), bytes.decodeToString())

        fun encodeBackup(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
    }

    fun encode(): ByteArray = json.encodeToString(serializer(), this).encodeToByteArray()
}

@Serializable
data class TransferPref(val key: String, val type: String, val value: String) {
    companion object {
        const val STRING = "string"
        const val LONG = "long"
        const val INT = "int"
        const val BOOLEAN = "boolean"
        const val FLOAT = "float"
    }
}

/** A tracker login. Times: [expiresAt] in epoch milliseconds, [createdAt] and [expiresIn] in seconds. */
@Serializable
data class TransferTracker(
    /** "anilist", "kitsu", "mangaupdates", "trakt", "simkl". */
    val id: String,
    val accessToken: String,
    val refreshToken: String? = null,
    val expiresAt: Long? = null,
    val createdAt: Long? = null,
    val expiresIn: Long? = null,
    val tokenType: String? = null,
    val userId: String? = null,
    val userName: String? = null,
    /** The OAuth redirect the login used (Trakt wants it again on refresh). */
    val redirect: String? = null,
)

/** In the user's order; [animeUse] is the "Use for anime" switch when the user set it. */
@Serializable
data class TransferAddon(
    val url: String,
    val manifest: String,
    val enabled: Boolean = true,
    val animeUse: Boolean? = null,
)

@Serializable
data class TransferExtension(val pkgName: String, val name: String, val repoUrl: String? = null)

@Serializable
data class TransferMangaSource(val id: Long, val name: String)

@Serializable
data class TransferMediaRepo(
    val url: String,
    val name: String = "",
    val kind: String = "",
    val signingKey: String? = null,
)

/** A media source setting: [value] is its JSON; [secret] ones are kept encrypted on the TV. */
@Serializable
data class TransferSetting(val key: String, val value: String, val secret: Boolean = false)

@Serializable
data class TransferMediaSource(
    val sourceId: Long,
    /** The source's id in its repo. */
    val key: String,
    val name: String,
    val repoUrl: String,
    val settings: List<TransferSetting> = emptyList(),
)

/** The tracker preferences a transfer may write, and how neutral logins map onto them. */
object TrackerLogins {
    private const val PRIVATE = "__PRIVATE_"
    private val allowed = Regex(
        "^$PRIVATE(pref_mangasync_(username|password|displayname)_\\d+|track_token_\\d+|" +
            "trakt_(access_token|refresh_token|expires_at|username|login_redirect)|simkl_(access_token|username))$",
    )
    private val trackerId = Regex("^$PRIVATE(?:pref_mangasync_username|track_token)_(\\d+)$")

    const val MAL = 1L
    const val ANILIST = 2L
    const val KITSU = 3L
    const val MANGA_UPDATES = 7L

    /** Only tracker logins: a payload can't write anything else into the preferences. */
    fun isTrackerPref(key: String): Boolean = allowed.matches(key)

    /** The manga tracker ids the preferences log in to. */
    fun trackerIds(prefs: List<TransferPref>): Set<Long> =
        prefs.mapNotNull { trackerId.find(it.key)?.groupValues?.get(1)?.toLongOrNull() }.toSet()

    fun hasTrakt(prefs: List<TransferPref>) = prefs.any { it.key == "${PRIVATE}trakt_access_token" }
    fun hasSimkl(prefs: List<TransferPref>) = prefs.any { it.key == "${PRIVATE}simkl_access_token" }

    /** The Android preferences for [login], with the tracker's name; null for a tracker this app can't take. */
    fun prefsFor(login: TransferTracker, nowMillis: Long): Pair<String, List<TransferPref>>? {
        fun s(key: String, value: String) = TransferPref("$PRIVATE$key", TransferPref.STRING, value)
        fun l(key: String, value: Long) = TransferPref("$PRIVATE$key", TransferPref.LONG, value.toString())
        if (login.accessToken.isBlank()) return null
        return when (login.id) {
            "anilist" -> {
                val userId = login.userId ?: return null
                val expires = login.expiresAt ?: jwtExpiry(login.accessToken)
                    ?: (nowMillis + 365L * 24 * 60 * 60 * 1000)
                val oauth = buildJsonObject {
                    put("access_token", login.accessToken)
                    put("expires", expires)
                }
                "AniList" to listOf(
                    s("pref_mangasync_username_$ANILIST", userId),
                    s("pref_mangasync_password_$ANILIST", login.accessToken),
                    s("track_token_$ANILIST", oauth.toString()),
                )
            }
            "kitsu" -> {
                val userId = login.userId ?: return null
                val oauth = buildJsonObject {
                    put("access_token", login.accessToken)
                    put("created_at", login.createdAt ?: (nowMillis / 1000))
                    put("expires_in", login.expiresIn ?: (30L * 24 * 60 * 60))
                    put("refresh_token", login.refreshToken)
                }
                "Kitsu" to listOf(
                    s("pref_mangasync_username_$KITSU", login.userName ?: userId),
                    s("pref_mangasync_password_$KITSU", userId),
                    s("track_token_$KITSU", oauth.toString()),
                )
            }
            "mangaupdates" -> "MangaUpdates" to listOf(
                s("pref_mangasync_username_$MANGA_UPDATES", login.userId ?: login.userName ?: "user"),
                s("pref_mangasync_password_$MANGA_UPDATES", login.accessToken),
            )
            "trakt" -> "Trakt" to listOfNotNull(
                s("trakt_access_token", login.accessToken),
                s("trakt_refresh_token", login.refreshToken.orEmpty()),
                l("trakt_expires_at", login.expiresAt ?: 0L),
                login.userName?.let { s("trakt_username", it) },
                login.redirect?.let { s("trakt_login_redirect", it) },
            )
            "simkl" -> "Simkl" to listOfNotNull(
                s("simkl_access_token", login.accessToken),
                login.userName?.let { s("simkl_username", it) },
            )
            else -> null
        }
    }

    /** The `exp` claim of a JWT, in milliseconds. */
    internal fun jwtExpiry(token: String): Long? = runCatching {
        val body = token.split('.').getOrNull(1) ?: return null
        val claims = Json.parseToJsonElement(TransferCrypto.fromBase64Url(body).decodeToString())
        val exp = (claims as kotlinx.serialization.json.JsonObject)["exp"]
            ?.let { (it as kotlinx.serialization.json.JsonPrimitive).content.toLong() }
        exp?.times(1000)
    }.getOrNull()
}
