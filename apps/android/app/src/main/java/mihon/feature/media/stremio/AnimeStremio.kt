package mihon.feature.media.stremio

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamOffer

/**
 * Stremio add-ons for anime (`docs/stremio-anime.md`): Kitsu's mappings (AniList/MAL id → Kitsu id), which add-ons take
 * anime ids and the "Use for anime" default, and Sub/Dub read from the release text.
 */
object AnimeStremio {

    const val KITSU_MAPPINGS = "https://kitsu.io/api/edge/mappings"
    const val KITSU_ACCEPT = "application/vnd.api+json"
    const val MAPPING_MAX_AGE_MS = 30L * 24 * 3600 * 1000
    const val MISS_MAX_AGE_MS = 24L * 3600 * 1000
    const val KITSU_PAUSE_MS = 10L * 60 * 1000

    enum class Site { ANILIST, MAL }

    /** Kitsu's lookup for an AniList or MAL anime id, with only the fields used. */
    fun kitsuMappingUrl(site: Site, id: Long): String {
        val name = if (site == Site.ANILIST) "anilist%2Fanime" else "myanimelist%2Fanime"
        return "$KITSU_MAPPINGS?filter%5BexternalSite%5D=$name&filter%5BexternalId%5D=$id&include=item" +
            "&fields%5Bmappings%5D=externalSite,externalId,item&fields%5Banime%5D=subtype,episodeCount"
    }

    /** The Kitsu anime a mapping points at. [subtype] is `TV`, `movie`, `OVA`, `ONA`, `special` or `music`. */
    data class KitsuEntry(val id: Long, val subtype: String? = null, val episodeCount: Int? = null) {
        val isMovie: Boolean get() = subtype.equals("movie", ignoreCase = true)
    }

    private fun JsonElement?.long(): Long? =
        (this as? JsonPrimitive)?.let { it.longOrNull ?: it.contentOrNull?.trim()?.toLongOrNull() }

    private fun JsonElement?.obj(): JsonObject? = this as? JsonObject

    private fun JsonElement?.text(): String? = (this as? JsonPrimitive)?.contentOrNull

    /** The anime in a Kitsu mappings body; null for "no mapping" or anything else. */
    fun parseKitsuMapping(body: String): KitsuEntry? {
        val root = runCatching { Json.parseToJsonElement(body).jsonObject }.getOrNull() ?: return null
        val data = root["data"] as? JsonArray ?: return null
        val item = data.asSequence()
            .mapNotNull { it.obj()?.get("relationships").obj()?.get("item").obj()?.get("data").obj() }
            .firstOrNull { it["type"].text() == "anime" } ?: return null
        val id = item["id"].long() ?: return null
        val attributes = (root["included"] as? JsonArray)
            ?.mapNotNull { it.obj() }
            ?.firstOrNull { it["type"].text() == "anime" && it["id"].long() == id }
            ?.get("attributes").obj()
        return KitsuEntry(id, attributes?.get("subtype").text(), attributes?.get("episodeCount").long()?.toInt())
    }

    /**
     * Kitsu's mapping, else the entry's stored Kitsu id, else ani.zip's; MAL and IMDb from the entry, else ani.zip.
     * A movie when the entry says so or Kitsu's subtype is `movie`.
     */
    fun ids(
        known: AnimeStremioBridge.Ids,
        kitsu: KitsuEntry?,
        aniZip: AnimeStremioBridge.Ids?,
        movie: Boolean = false,
    ): Pair<AnimeStremioBridge.Ids, Boolean> = AnimeStremioBridge.Ids(
        kitsu = kitsu?.id ?: known.kitsu ?: aniZip?.kitsu,
        mal = known.mal ?: aniZip?.mal,
        imdb = known.imdb ?: aniZip?.imdb,
        mapper = known.mapper ?: aniZip?.mapper,
    ) to (movie || kitsu?.isMovie == true)

    // region Add-ons

    enum class Support {
        /** Answers `kitsu:` stream ids. */
        KITSU,

        /** Answers only IMDb (`tt…`) stream ids. */
        IMDB_ONLY,
        NONE,
    }

    /** Whether the manifest's `stream` resource answers anime ids (its own types and prefixes, else the manifest's). */
    fun support(manifest: StremioManifest): Support {
        fun answers(id: String) = listOf("series", "anime", "movie").any { manifest.answers("stream", it, id) }
        return when {
            answers("kitsu:1:1") -> Support.KITSU
            answers("tt0000001:1:1") -> Support.IMDB_ONLY
            else -> Support.NONE
        }
    }

    /** The user's switch when there is one ([stored]), else on for Kitsu ids and off for IMDb only. */
    fun useForAnime(manifest: StremioManifest, stored: Boolean?): Boolean {
        val support = support(manifest)
        return support != Support.NONE && (stored ?: (support == Support.KITSU))
    }

    /** The preference key of the switch, per manifest id (survives a reconfigured URL). */
    fun prefKey(manifestId: String): String = "stremio_anime_$manifestId"

    // endregion

    // region Sub / Dub

    enum class Audio {
        SUB,
        DUB,
        BOTH,
        ;

        /** The stream kind: [BOTH] is what the title asks for, a dub when it asks for nothing. */
        fun kind(asked: StreamKind?): StreamKind = when (this) {
            SUB -> StreamKind.SUB
            DUB -> StreamKind.DUB
            BOTH -> if (asked == StreamKind.SUB) StreamKind.SUB else StreamKind.DUB
        }
    }

    private val DUB_WORDS = setOf("dub", "dubs", "dubbed", "engdub", "dublado", "doblado", "doblaje")
    private val SUB_WORDS = setOf("sub", "subs", "subtitle", "subtitles", "subbed", "esub", "esubs")

    private fun words(text: String): List<String> =
        text.lowercase().split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }

    /**
     * Reads an anime stream's text (name, title, filename). The show title's words never count ("Dubai Detective");
     * flags alone never make a dub (anime releases flag their subtitle languages).
     */
    fun audio(text: String, title: String?): Audio {
        val titleWords = title?.let(::words).orEmpty().toSet()
        val all = words(text).filterNot { it in titleWords }
        all.forEachIndexed { index, word ->
            if (word in MULTI_WORDS) {
                // "Dual Audio", "MULTi"; "Multi-Subs" is subtitles.
                val next = all.getOrNull(index + 1)
                if (next == null || next !in SUB_WORDS) return Audio.BOTH
            }
        }
        val englishAudio = all.zipWithNext().any { (a, b) -> (a == "english" || a == "eng") && b == "audio" }
        return if (all.any { it in DUB_WORDS } || englishAudio) Audio.DUB else Audio.SUB
    }

    private val MULTI_WORDS = setOf("dual", "dualaudio", "multiaudio", "multi")

    /** The add-on streams of an anime episode with their Sub/Dub kind from the release text. */
    fun classified(offer: StreamOffer, title: String?, asked: StreamKind?): StreamOffer = offer.copy(
        streams = offer.streams.map { stream ->
            val text = listOfNotNull(stream.detail, stream.file?.filename).joinToString("\n")
            stream.copy(kind = audio(text, title).kind(asked))
        },
    )

    // endregion
}
