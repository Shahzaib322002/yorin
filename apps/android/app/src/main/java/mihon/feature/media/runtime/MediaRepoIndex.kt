package mihon.feature.media.runtime

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import shiori.domain.media.model.MediaSources

/** The two repository formats a media repo URL can serve. [kind] is what `media_source_repo.kind` stores. */
enum class MediaRepoFormat(val kind: String) {
    /** Our `media.json`: an array of `kind: "media"` entries, each script pinned by SHA-256. */
    SHIORI("shiori"),

    /** Zangetsu's `{name, sources: [...]}` with relative `file` paths; scripts are trusted on first use. */
    ZANGETSU("zangetsu"),

    /** An Aniyomi extension repository: apks signed with the key its index names, installed through the system. */
    ANIYOMI("aniyomi"),
    ;

    companion object {
        fun fromKind(kind: String?) = entries.firstOrNull { it.kind == kind }
    }
}

/** One source a repository offers, with URLs resolved against the repository. */
@Serializable
data class MediaRepoEntry(
    val repoUrl: String,
    /** The source's own id: `id` in either format; `__SOURCE_ID` in its context. */
    val key: String,
    val name: String,
    val lang: String,
    val type: List<String>,
    /** `versionName` (ours) or `version` (Zangetsu), compared as semver. */
    val version: String,
    /** Ours only. */
    val versionCode: Int? = null,
    val scriptUrl: String,
    /** Required in our format; Zangetsu repos have none. */
    val sha256: String? = null,
    val iconUrl: String? = null,
    val baseUrl: String? = null,
    val nsfw: Boolean = false,
    val hasSettings: Boolean = false,
    val mediaApi: Int = MEDIA_API_LEVEL,
    val pkg: String? = null,
    val format: MediaRepoFormat,
    /** An Aniyomi source's own id, which its titles (and Aniyomi backups) are keyed by. */
    val id: Long? = null,
) {
    /** The stable app-wide id: `md5(repoURL|id)`, as the iOS app computes it. */
    val sourceId: Long get() = id ?: mediaSourceId(repoUrl, key)

    /** Our format pins scripts and Aniyomi apks are signature-checked; Zangetsu sources are shown as unverified. */
    val verified: Boolean get() = format != MediaRepoFormat.ZANGETSU

    /** True when this entry is newer than [installed] (same source). */
    fun isNewerThan(installed: MediaRepoEntry): Boolean {
        if (versionCode != null && installed.versionCode != null && versionCode != installed.versionCode) {
            return versionCode > installed.versionCode
        }
        return MediaVersion.compare(version, installed.version) > 0
    }
}

data class MediaRepoIndex(
    val url: String,
    val format: MediaRepoFormat,
    val name: String,
    val entries: List<MediaRepoEntry>,
    /** What the repository offers: [entries], or the extensions of an Aniyomi repository (which has no entries). */
    val count: Int = entries.size,
)

class MediaRepoFormatException(message: String) : Exception(message)

fun mediaSourceId(repoUrl: String, key: String): Long = MediaSources.sourceId("$repoUrl|$key")

/** Reads a repository index and tells the two formats apart. */
object MediaRepoParser {

    fun parse(repoUrl: String, json: String): MediaRepoIndex {
        val root = try {
            mediaJson.parseToJsonElement(json)
        } catch (e: Exception) {
            throw MediaRepoFormatException("Not a media repository: the index is not JSON")
        }
        return when {
            root is JsonArray -> parseShiori(repoUrl, root)
            root is JsonObject && root["sources"] is JsonArray -> parseZangetsu(repoUrl, root)
            else -> throw MediaRepoFormatException("Not a media repository: expected media.json or {sources: [...]}")
        }
    }

    fun detect(json: String): MediaRepoFormat? = runCatching {
        parse("https://example.invalid/", json).format
    }.getOrNull()

    private fun parseShiori(repoUrl: String, root: JsonArray): MediaRepoIndex {
        val objects = root.mapNotNull { it as? JsonObject }
        val media = objects.filter { it.string("kind") == "media" }
        if (media.isEmpty() && objects.isNotEmpty()) {
            throw MediaRepoFormatException("This is a manga extension index, not a media repository")
        }
        val entries = media.map { entry ->
            val key = entry.string("id") ?: throw MediaRepoFormatException("An entry has no id")
            val file = entry.string("file") ?: throw MediaRepoFormatException("$key has no file")
            val sha = entry.string("sha256")?.lowercase()
                ?: throw MediaRepoFormatException("$key has no sha256 (required in media.json)")
            if (!sha.matches(Regex("[0-9a-f]{64}"))) throw MediaRepoFormatException("$key has an invalid sha256")
            MediaRepoEntry(
                repoUrl = repoUrl,
                key = key,
                name = entry.string("name") ?: key,
                lang = entry.string("lang").orEmpty(),
                type = entry.strings("type"),
                version = entry.string("versionName") ?: entry.string("version") ?: "0",
                versionCode = entry.long("versionCode")?.toInt(),
                scriptUrl = resolve(repoUrl, file),
                sha256 = sha,
                iconUrl = entry.string("icon")?.let { resolve(repoUrl, it) },
                baseUrl = entry.string("baseUrl"),
                nsfw = entry.bool("nsfw"),
                hasSettings = entry.bool("hasSettings"),
                mediaApi = entry.long("mediaApi")?.toInt() ?: MEDIA_API_LEVEL,
                pkg = entry.string("pkg"),
                format = MediaRepoFormat.SHIORI,
            )
        }
        return MediaRepoIndex(repoUrl, MediaRepoFormat.SHIORI, nameFromUrl(repoUrl), entries)
    }

    private fun parseZangetsu(repoUrl: String, root: JsonObject): MediaRepoIndex {
        val entries = (root["sources"] as JsonArray).mapNotNull { it as? JsonObject }.map { entry ->
            val key = entry.string("id") ?: throw MediaRepoFormatException("A source has no id")
            val file = entry.string("file") ?: entry.string("url") ?: entry.string("script")
                ?: throw MediaRepoFormatException("$key has no file")
            MediaRepoEntry(
                repoUrl = repoUrl,
                key = key,
                name = entry.string("name") ?: key,
                lang = entry.string("lang").orEmpty(),
                type = entry.strings("type"),
                version = entry.string("version") ?: "0",
                scriptUrl = resolve(repoUrl, file),
                sha256 = entry.string("sha256")?.lowercase(),
                iconUrl = (entry.string("logo") ?: entry.string("icon"))?.let { resolve(repoUrl, it) },
                baseUrl = entry.string("baseUrl"),
                nsfw = entry.bool("nsfw"),
                hasSettings = entry.bool("hasSettings"),
                format = MediaRepoFormat.ZANGETSU,
            )
        }
        return MediaRepoIndex(repoUrl, MediaRepoFormat.ZANGETSU, root.string("name") ?: nameFromUrl(repoUrl), entries)
    }

    private fun resolve(repoUrl: String, path: String): String {
        val base = repoUrl.toHttpUrlOrNull() ?: throw MediaRepoFormatException("Invalid repository URL $repoUrl")
        return base.resolve(path)?.toString() ?: throw MediaRepoFormatException("Invalid path $path")
    }

    private fun nameFromUrl(repoUrl: String): String {
        val url = repoUrl.toHttpUrlOrNull() ?: return repoUrl
        val segments = url.pathSegments.filter(String::isNotEmpty)
        // raw.githubusercontent.com/<owner>/<repo>/...
        return if (url.host == "raw.githubusercontent.com" &&
            segments.size >= 2
        ) {
            "${segments[0]}/${segments[1]}"
        } else {
            url.host
        }
    }

    private fun JsonObject.bool(key: String): Boolean = (this[key] as? JsonPrimitive)?.booleanOrNull ?: false
}

/** Semantic versions as both formats use them: numeric parts compared in order, a pre-release before its release. */
object MediaVersion {
    fun compare(a: String, b: String): Int {
        val (coreA, preA) = split(a)
        val (coreB, preB) = split(b)
        for (i in 0 until maxOf(coreA.size, coreB.size)) {
            val diff = (coreA.getOrElse(i) { 0 }).compareTo(coreB.getOrElse(i) { 0 })
            if (diff != 0) return diff
        }
        return when {
            preA == null && preB == null -> 0
            preA == null -> 1
            preB == null -> -1
            else -> comparePre(preA, preB)
        }
    }

    private fun split(version: String): Pair<List<Long>, String?> {
        val clean = version.trim().removePrefix("v").substringBefore('+')
        val core = clean.substringBefore('-')
        val pre = clean.substringAfter('-', "").ifEmpty { null }
        return core.split('.').map { part -> part.takeWhile(Char::isDigit).toLongOrNull() ?: 0 } to pre
    }

    private fun comparePre(a: String, b: String): Int {
        val partsA = a.split('.')
        val partsB = b.split('.')
        for (i in 0 until maxOf(partsA.size, partsB.size)) {
            val x = partsA.getOrNull(i) ?: return -1
            val y = partsB.getOrNull(i) ?: return 1
            val nx = x.toLongOrNull()
            val ny = y.toLongOrNull()
            val diff = when {
                nx != null && ny != null -> nx.compareTo(ny)
                nx != null -> -1
                ny != null -> 1
                else -> x.compareTo(y)
            }
            if (diff != 0) return diff
        }
        return 0
    }
}
