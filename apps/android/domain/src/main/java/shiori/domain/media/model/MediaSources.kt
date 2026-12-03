package shiori.domain.media.model

import java.security.MessageDigest

object MediaSources {
    /** Every Stremio item uses this one source id, made like an extension's from `stremio/all/1`. */
    val STREMIO_ID: Long = sourceId("stremio/all/1")

    /** Anime opened from AniList's catalog: AniList metadata, streams from add-ons and matched anime sources. */
    val ANILIST_ID: Long = sourceId("anilist/anime/1")

    fun sourceId(key: String): Long {
        val bytes = MessageDigest.getInstance("MD5").digest(key.toByteArray())
        return (0..7).map { bytes[it].toLong() and 0xff shl 8 * (7 - it) }.reduce(Long::or) and Long.MAX_VALUE
    }
}
