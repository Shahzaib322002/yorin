package mihon.feature.media.stremio

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.EpisodeMapper

/**
 * Lets an anime episode ask Stremio add-ons for streams. ani.zip maps the AniList entry to Kitsu, MAL and IMDb ids
 * plus TVDB season numbering, which gives the ids anime add-ons use: `kitsu:ID:EP`, `mal:ID:EP` and `tt…:S:E`.
 */
object AnimeStremioBridge {

    data class Ids(
        val kitsu: Long? = null,
        val mal: Long? = null,
        val imdb: String? = null,
        val mapper: EpisodeMapper? = null,
        /** ani.zip's `themoviedb_id`: what plugins are asked by. */
        val tmdb: String? = null,
    ) {
        val isEmpty: Boolean get() = kitsu == null && mal == null && imdb == null
    }

    fun parse(aniZipJson: String): Ids? {
        val root = runCatching { Json.parseToJsonElement(aniZipJson).jsonObject }.getOrNull() ?: return null
        val mappings = root["mappings"] as? JsonObject ?: return null
        fun long(key: String) = (mappings[key] as? JsonPrimitive)?.let {
            it.longOrNull
                ?: it.contentOrNull?.toLongOrNull()
        }
        val imdb = (mappings["imdb_id"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.startsWith("tt") }
        return Ids(
            kitsu = long("kitsu_id"),
            mal = long("mal_id"),
            imdb = imdb,
            tmdb = long("themoviedb_id")?.toString(),
            mapper = runCatching { EpisodeMapper.fromAniZip(aniZipJson) }.getOrNull(),
        )
    }

    /**
     * The video ids to ask for [entryEpisode] of the entry, most specific first. Each comes as `series` and `anime`
     * (add-ons differ); the caller asks each add-on only for the first one it answers.
     */
    fun videoRefs(ids: Ids, entryEpisode: Int, movie: Boolean): List<StremioRef> {
        val refs = mutableListOf<StremioRef>()
        fun add(type: String, id: String) {
            refs += StremioRef(type, id)
            if (type == "series") refs += StremioRef("anime", id)
        }
        if (movie) {
            ids.kitsu?.let { add("movie", "kitsu:$it") }
            ids.mal?.let { add("movie", "mal:$it") }
            ids.imdb?.let { add("movie", it) }
            return refs
        }
        ids.kitsu?.let { add("series", "kitsu:$it:$entryEpisode") }
        ids.mal?.let { add("series", "mal:$it:$entryEpisode") }
        val tvdb = ids.mapper?.forEntry(entryEpisode)
        val season = tvdb?.tvdbSeason
        val episode = tvdb?.tvdbEpisode
        if (ids.imdb != null && season != null && season > 0 &&
            episode != null
        ) {
            add("series", "${ids.imdb}:$season:$episode")
        }
        return refs
    }
}
