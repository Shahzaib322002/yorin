package mihon.feature.media.torbox

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import mihon.feature.media.core.TorrentMagnet
import java.io.IOException
import java.net.URLEncoder

/** Why a TorBox call failed; [kind] is the name `contracts/fixtures/torbox/expected.json › errors` uses. */
sealed class TorBoxException(val kind: String, message: String) : IOException(message) {
    class Unauthorized : TorBoxException("unauthorized", "TorBox didn't accept your API key")
    class Plan : TorBoxException("plan", "Your TorBox plan doesn't include the API")
    class NotCached : TorBoxException("notCached", "No longer cached on TorBox")
    class RateLimited : TorBoxException("rateLimited", "TorBox is busy, try again in a minute")
    class NoVideo : TorBoxException("noVideo", "TorBox has no video file for this stream")
    class Http(val status: Int) : TorBoxException("http", "TorBox answered HTTP $status")
    class Api(detail: String) : TorBoxException("api", "TorBox: $detail")
    class TimedOut : TorBoxException("timedOut", "TorBox didn't answer in time")

    /** The transport error is not kept: its text could carry the URL (requestdl's holds the key). */
    class Network : TorBoxException("network", "Couldn't reach TorBox")
    class BadAnswer : TorBoxException("badAnswer", "TorBox answered something Yorin doesn't understand")
    class InvalidHash : TorBoxException("invalidHash", "This torrent stream has no valid info hash")
}

/** What Settings shows: the plan and until when (the e-mail address in the same answer is never kept). */
data class TorBoxAccount(val plan: Long?, val planName: String?, val premiumExpiresAt: String?)

/** A file of a torrent in the account; [name] is its path inside the torrent. */
data class TorBoxFile(val id: Long, val name: String, val size: Long) {
    val shortName: String get() = name.substringAfterLast('/').substringAfterLast('\\')
}

/** A torrent in the account; [hash] is lower-case hex. */
data class TorBoxTorrent(val id: Long, val hash: String, val files: List<TorBoxFile>)

/**
 * TorBox's v1 API as Yorin uses it (docs/TORBOX.md, API calls): URLs, bodies, answers, errors, the plan names and
 * the file a cached torrent plays. Pure, so the shared fixtures test it.
 */
object TorBoxApi {
    const val BASE = "https://api.torbox.app/v1/api"

    /** The streams' debrid code ("TB ⚡"). */
    const val DEBRID_CODE = "TB"

    /** The scheme of a TorBox stream before its link was fetched. */
    const val PLACEHOLDER_SCHEME = "yorin-torbox"

    private val json = Json { ignoreUnknownKeys = true }

    fun label(addonName: String?) = "TorBox · ${addonName ?: "Add-on"}"

    /** The add-on behind a [label]. */
    fun addonOf(label: String): String = label.removePrefix("TorBox · ")

    /** 40 hex or 32 base32 characters → lower-case hex; anything else → null. */
    fun normalizeHash(raw: String): String? = TorrentMagnet.infoHash(raw)

    fun userUrl() = "$BASE/user/me"
    fun checkCachedUrl() = "$BASE/torrents/checkcached?format=list&list_files=false"
    fun myListUrl() = "$BASE/torrents/mylist"
    fun torrentUrl(id: Long) = "$BASE/torrents/mylist?id=$id&bypass_cache=true"
    fun createUrl() = "$BASE/torrents/createtorrent"

    /** The one URL that carries the key (TorBox takes it nowhere else for this call). Never stored or logged. */
    fun requestDlUrl(key: String, torrentId: Long, fileId: Long) =
        "$BASE/torrents/requestdl?token=${encode(key)}&torrent_id=$torrentId&file_id=$fileId"

    /** The hashes asked about: normalised, each once, in the order given; invalid ones are left out. */
    fun checkCachedHashes(hashes: Iterable<String>): List<String> = hashes.mapNotNull(::normalizeHash).distinct()

    /** `{"hashes": [...]}`. */
    fun checkCachedBody(hashes: List<String>): String =
        buildJsonObject { put("hashes", buildJsonArray { hashes.forEach { add(JsonPrimitive(it)) } }) }.toString()

    /** The `createtorrent` form: the bare magnet, added only when it is cached. */
    fun createForm(hash: String): List<Pair<String, String>> =
        listOf("magnet" to "magnet:?xt=urn:btih:$hash", "add_only_if_cached" to "true")

    private fun encode(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

    private fun parse(body: String): JsonElement? = try {
        json.parseToJsonElement(body)
    } catch (_: Exception) {
        null
    }

    private fun JsonElement?.obj(): JsonObject? = this as? JsonObject
    private fun JsonObject.str(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
    private fun JsonObject.long(key: String): Long? = (this[key] as? JsonPrimitive)?.longOrNull

    /** The error an answer is, if any: a non-2xx status or `success: false`, by TorBox's `error` code first. */
    fun errorOf(status: Int, body: String): TorBoxException? {
        val v = parse(body).obj()
        val failed = (v?.get("success") as? JsonPrimitive)?.booleanOrNull == false
        if (status in 200..299 && !failed) return null
        return when (v?.str("error")) {
            "BAD_TOKEN", "NO_AUTH", "AUTH_ERROR" -> TorBoxException.Unauthorized()
            "PLAN_RESTRICTED_FEATURE" -> TorBoxException.Plan()
            "DOWNLOAD_NOT_CACHED" -> TorBoxException.NotCached()
            "RATE_LIMIT_EXCEEDED" -> TorBoxException.RateLimited()
            else -> when (status) {
                401, 403 -> TorBoxException.Unauthorized()
                429 -> TorBoxException.RateLimited()
                in 200..299 -> TorBoxException.Api(v?.str("detail") ?: v?.str("error").orEmpty())
                else -> TorBoxException.Http(status)
            }
        }
    }

    private fun data(body: String): JsonElement =
        (parse(body) ?: throw TorBoxException.BadAnswer()).obj()?.get("data") ?: JsonNull

    /** `0` Free, `1` Essential, `2` Pro, `3` Standard. */
    fun planName(plan: Long): String? = when (plan) {
        0L -> "Free"
        1L -> "Essential"
        2L -> "Pro"
        3L -> "Standard"
        else -> null
    }

    fun account(body: String): TorBoxAccount {
        val d = data(body).obj() ?: throw TorBoxException.BadAnswer()
        val plan = d.long("plan")
        return TorBoxAccount(plan, plan?.let(::planName), d.str("premium_expires_at")?.ifBlank { null })
    }

    /** The cached hashes in a `checkcached` answer (`format=list` or `object`), normalised. */
    fun cachedHashes(body: String): Set<String> = when (val d = data(body)) {
        is JsonArray -> d.mapNotNull { e -> e.obj()?.str("hash")?.let(::normalizeHash) }
        is JsonObject -> d.mapNotNull { (key, e) -> (e.obj()?.str("hash") ?: key).let(::normalizeHash) }
        else -> emptyList()
    }.toSortedSet()

    private fun torrentOf(v: JsonElement): TorBoxTorrent? {
        val o = v.obj() ?: return null
        val id = o.long("id") ?: return null
        val hash = o.str("hash")?.let(::normalizeHash) ?: return null
        val files = (o["files"] as? JsonArray).orEmpty().mapNotNull { f ->
            val file = f.obj() ?: return@mapNotNull null
            TorBoxFile(
                id = file.long("id") ?: return@mapNotNull null,
                name = file.str("name") ?: file.str("short_name") ?: return@mapNotNull null,
                size = file.long("size") ?: 0,
            )
        }
        return TorBoxTorrent(id, hash, files)
    }

    /** `mylist`: the torrents in the account (one object with `?id=`, else a list). */
    fun torrents(body: String): List<TorBoxTorrent> = when (val d = data(body)) {
        is JsonArray -> d.mapNotNull(::torrentOf)
        is JsonObject -> listOfNotNull(torrentOf(d))
        else -> emptyList()
    }

    /** The account's torrent with this hash (any case, hex or base32). */
    fun find(list: List<TorBoxTorrent>, hash: String): TorBoxTorrent? {
        val wanted = normalizeHash(hash) ?: return null
        return list.firstOrNull { it.hash == wanted }
    }

    /** `createtorrent`: the new (or existing cached) torrent's id. */
    fun createdId(body: String): Long = data(body).obj()?.long("torrent_id") ?: throw TorBoxException.BadAnswer()

    /** `requestdl`: the CDN link. */
    fun downloadUrl(body: String): String =
        (data(body) as? JsonPrimitive)?.contentOrNull?.takeIf { it.startsWith("https://") || it.startsWith("http://") }
            ?: throw TorBoxException.BadAnswer()

    // MARK: the file to play

    /** Extensions the players open (desktop `yorin_torrent::select::VIDEO_EXTENSIONS`). */
    private val VIDEO_EXTENSIONS =
        setOf("mkv", "mp4", "m4v", "webm", "avi", "mov", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg")

    fun isVideo(path: String): Boolean {
        val lower = path.lowercase()
        val dot = lower.lastIndexOf('.')
        if (dot < 0) return false
        val ext = lower.substring(dot + 1)
        val name = lower.substring(0, dot).substringAfterLast('/').substringAfterLast('\\')
        return ext in VIDEO_EXTENSIONS && "sample" !in name && !name.startsWith("_____padding")
    }

    /** `S01E05`, `s1e5`, `S01.E05`, `1x05` in a file name → (1, 5). */
    fun episodeOf(path: String): Pair<Int, Int>? {
        val name = path.substringAfterLast('/').substringAfterLast('\\').lowercase()
        fun digits(from: Int): Pair<Int?, Int> {
            var end = from
            while (end < name.length && name[end].isDigit()) end++
            if (end == from || end - from > 4) return null to end
            return name.substring(from, end).toIntOrNull() to end
        }
        for (i in name.indices) {
            val boundary = i == 0 || !name[i - 1].isLetterOrDigit()
            if (!boundary) continue
            if (name[i] == 's') {
                val (season, end) = digits(i + 1)
                if (season != null) {
                    var j = end
                    if (j < name.length && name[j] in ". _-") j++
                    if (j < name.length && name[j] == 'e') {
                        val (ep, _) = digits(j + 1)
                        if (ep != null) return season to ep
                    }
                }
            }
            if (name[i].isDigit()) {
                val (season, end) = digits(i)
                if (season != null && end - i <= 2 && end < name.length && name[end] == 'x') {
                    val (ep, after) = digits(end + 1)
                    if (ep != null && after - (end + 1) <= 3 &&
                        (after == name.length || !name[after].isLetterOrDigit())
                    ) {
                        return season to ep
                    }
                }
            }
        }
        return null
    }

    /**
     * The TorBox file id to play: the add-on's file name, else its `fileIdx` (TorBox numbers files in the torrent's
     * order), else the episode in a season pack, else the largest video; null when the torrent has no video.
     */
    fun pickFile(files: List<TorBoxFile>, fileIdx: Int?, filename: String?, episode: Pair<Int, Int>?): Long? {
        val videos = files.filter { isVideo(it.name) }
        filename?.trim()?.takeIf { it.isNotEmpty() }?.let { raw ->
            val name = raw.substringAfterLast('/').substringAfterLast('\\')
            videos.firstOrNull { it.shortName.equals(name, ignoreCase = true) }?.let { return it.id }
        }
        fileIdx?.takeIf { it >= 0 }?.let { idx -> videos.firstOrNull { it.id == idx.toLong() }?.let { return it.id } }
        // Largest; ties keep the first.
        fun largest(list: List<TorBoxFile>) = list.fold(null as TorBoxFile?) { best, f ->
            if (best != null && best.size >= f.size) best else f
        }?.id
        episode?.let { ep -> largest(videos.filter { episodeOf(it.name) == ep })?.let { return it } }
        return largest(videos)
    }
}
