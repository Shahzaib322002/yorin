package yorin.account

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

data class Profile(
    val userId: String,
    val displayName: String,
    val avatarUrl: String?,
    /** 8 letters and digits friends type to add you. */
    val friendCode: String,
    /** Post "added" and "finished" to friends' feeds. */
    val shareActivity: Boolean,
) {
    companion object {
        /** The longest display name the server takes. */
        const val NAME_MAX = 40

        /** A name the server accepts: trimmed, 1–40 characters. */
        fun cleanName(name: String): String {
            val trimmed = name.trim()
            if (trimmed.isEmpty()) throw AccountError.Invalid("Enter a name")
            return trimmed.take(NAME_MAX)
        }
    }
}

data class Device(
    val id: String,
    val name: String,
    /** `ios`, `android`, `tv` or `desktop`. */
    val platform: String,
    val appVersion: String,
    /** Unix ms. */
    val lastSeen: Long,
)

/** This install, as `devices` stores it. */
data class ThisDevice(
    /** The stable install id (a UUID). */
    val id: String,
    val name: String,
    /** `android` or `tv`. */
    val platform: String,
    val appVersion: String,
)

data class QrStart(val code: String, val pairCode: String, val expiresAt: Long) {
    /** What the QR code holds. */
    val link: String get() = AuthLinks.loginLink(code)
}

sealed interface PollStatus {
    data object Pending : PollStatus
    data object Expired : PollStatus
    data class Approved(val tokenHash: String) : PollStatus
}

/** The device a phone just signed in, as the server reports it. */
data class Approved(val deviceName: String, val platform: String, val pairCode: String)

data class Friend(
    val userId: String,
    val displayName: String,
    val avatarUrl: String?,
    /** `pending` or `accepted`. */
    val status: String,
    /** A request they sent. */
    val incoming: Boolean,
    val createdAt: Long,
) {
    val accepted: Boolean get() = status == "accepted"
}

enum class FriendRequest { REQUESTED, ACCEPTED, NOT_FOUND, SELF }

/** The closed beta (contract § Closed beta): only approved accounts sync or use friends. */
enum class BetaStatus { APPROVED, WAITLIST, BLOCKED }

/** What `redeem_invite` answered. */
enum class Redeem { APPROVED, INVALID, EXPIRED, USED_UP, BLOCKED }

/** A title as recommendations and the feed carry it. */
data class SharedItem(
    val title: String,
    val cover: String? = null,
    val itemKey: String = "",
    val externalIds: Map<String, String> = emptyMap(),
    /** The decimal source id. */
    val sourceId: String = "",
    val url: String = "",
) {
    fun toJson(kind: String? = null): JsonObject = buildJsonObject {
        put("title", title)
        put("cover", cover)
        put("item_key", itemKey)
        put("external_ids", JsonObject(externalIds.mapValues { kotlinx.serialization.json.JsonPrimitive(it.value) }))
        put("source_id", sourceId)
        put("url", url)
        if (kind != null) put("kind", kind)
    }

    companion object {
        /** Read leniently: other apps may send numbers for ids. */
        fun from(json: JsonObject?): SharedItem {
            if (json == null) return SharedItem("")
            return SharedItem(
                title = json.string("title").orEmpty(),
                cover = json.string("cover")?.takeIf(String::isNotEmpty),
                itemKey = json.string("item_key").orEmpty(),
                externalIds = json.obj("external_ids")?.mapNotNull { (k, v) -> v.text()?.let { k to it } }?.toMap()
                    .orEmpty(),
                sourceId = json["source_id"].text().orEmpty(),
                url = json.string("url").orEmpty(),
            )
        }
    }
}

data class Recommendation(
    val id: String,
    val sender: String,
    /** `manga`, `anime`, `movie` or `tv`. */
    val kind: String,
    val item: SharedItem,
    val note: String,
    val seen: Boolean,
    val createdAt: Long,
)

data class Activity(
    val id: String,
    val userId: String,
    /** `added`, `finished`, `started` or `rated`. */
    val kind: String,
    val item: SharedItem,
    val itemKind: String?,
    val createdAt: Long,
)

/** One `sync_pull` page. */
data class Pulled(val rows: List<SyncRow>, val cursor: Long, val more: Boolean, val serverTime: Long?)
