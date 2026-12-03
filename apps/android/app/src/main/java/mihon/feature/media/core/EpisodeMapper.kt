package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject

/**
 * One episode in ani.zip's `episodes` map, seen from the AniList/MAL entry, absolute numbering and TVDB.
 * [key] is the map key ("1", "S1"); [entryEpisode] is the number within the AniList/MAL entry, null for specials.
 */
data class EpisodeMapping(
    val key: String,
    val entryEpisode: Int?,
    val absolute: Int?,
    val tvdbSeason: Int?,
    val tvdbEpisode: Int?,
    val isSpecial: Boolean,
) {
    /** What trackers and AniSkip get: the entry-relative number. Specials are never sent. */
    val trackerEpisode: Int?
        get() = if (isSpecial) null else entryEpisode
}

/**
 * Converts between entry-relative, absolute and TVDB season numbering using ani.zip
 * (`https://api.ani.zip/mappings?anilist_id=…`), with a prequel-chain fallback when ani.zip has nothing.
 */
class EpisodeMapper(
    val mappings: List<EpisodeMapping>,
    val episodeCount: Int?,
) {
    fun forEntry(episode: Int): EpisodeMapping? = mappings.firstOrNull { !it.isSpecial && it.entryEpisode == episode }

    fun forAbsolute(absolute: Int): EpisodeMapping? = mappings.firstOrNull { !it.isSpecial && it.absolute == absolute }

    fun forTvdb(season: Int, episode: Int): EpisodeMapping? =
        mappings.firstOrNull { it.tvdbSeason == season && it.tvdbEpisode == episode }

    val specials: List<EpisodeMapping>
        get() = mappings.filter { it.isSpecial }

    /** The entry episode for a number a source shows: kept when it is within the entry, else read as absolute. */
    fun resolveSourceNumber(number: Int): Int? {
        if (number < 1) return null
        if (number <= (episodeCount ?: Int.MAX_VALUE) && forEntry(number) != null) return number
        return forAbsolute(number)?.entryEpisode
    }

    companion object {
        /** Parses an ani.zip response. Keys that are not plain numbers, or entries in TVDB season 0, are specials. */
        fun fromAniZip(json: String): EpisodeMapper {
            val root = Json.parseToJsonElement(json).jsonObject
            val episodes = root["episodes"] as? JsonObject ?: JsonObject(emptyMap())
            val mappings = episodes.mapNotNull { (key, value) ->
                val item = value as? JsonObject ?: return@mapNotNull null
                val season = item.int("seasonNumber")
                val entry = if (key.isNotEmpty() && key.all { it in '0'..'9' }) key.toIntOrNull() else null
                val special = entry == null || season == 0
                EpisodeMapping(
                    key = key,
                    entryEpisode = if (special) null else entry,
                    absolute = item.int("absoluteEpisodeNumber"),
                    tvdbSeason = season,
                    tvdbEpisode = item.int("episodeNumber"),
                    isSpecial = special,
                )
            }
            val sorted = mappings.sortedWith(
                compareBy<EpisodeMapping> { it.isSpecial }
                    .thenBy { it.entryEpisode ?: Int.MAX_VALUE }
                    .thenBy { it.key },
            )
            return EpisodeMapper(sorted, root.int("episodeCount"))
        }

        /**
         * Without ani.zip: a number within the entry's own count is already relative; otherwise subtract the episode
         * counts of the prequel chain (oldest first). Null when the result falls outside the entry.
         */
        fun entryFromAbsolute(number: Int, prequelCounts: List<Int>, entryCount: Int?): Int? {
            if (entryCount != null && number in 1..entryCount) return number
            val relative = number - prequelCounts.sum()
            if (relative < 1 || relative > (entryCount ?: Int.MAX_VALUE)) return null
            return relative
        }

        private fun JsonObject.int(name: String): Int? =
            (this[name] as? JsonPrimitive)?.let { it.intOrNull ?: it.content.toIntOrNull() }
    }
}
