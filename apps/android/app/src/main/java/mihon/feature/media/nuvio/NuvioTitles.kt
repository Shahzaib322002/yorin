package mihon.feature.media.nuvio

import mihon.feature.media.stremio.StremioRef
import shiori.domain.media.model.MediaKind

/** Which titles run plugins and what they are asked (docs/NUVIO_PLUGINS.md, "Which titles run plugins"). */
object NuvioTitles {

    /** Movies and shows; anime is asked by ani.zip's ids ([animeRequest]). */
    fun type(kind: MediaKind): NuvioMediaType? = when (kind) {
        MediaKind.MOVIE -> NuvioMediaType.MOVIE
        MediaKind.TV -> NuvioMediaType.TV
        else -> null
    }

    /**
     * The request for one episode: the title's `tmdb` id, else its IMDb id (`imdb`, or the `tt…` Stremio id of
     * [episodeUrl]) looked up with [lookup]. Season and episode come from the Stremio video id (`tt…:S:E`), else the
     * episode row (season 1 when it has none). Null when there is no TMDB id.
     */
    suspend fun request(
        type: NuvioMediaType,
        externalIds: Map<String, String>,
        episodeUrl: String,
        season: Double,
        number: Double,
        lookup: suspend (imdbId: String) -> String?,
    ): NuvioRequest? {
        val parts = StremioRef.parse(episodeUrl)?.id?.split(':').orEmpty()
        val tmdb = externalIds["tmdb"]?.trim()?.takeIf { id -> id.isNotEmpty() && id.all(Char::isDigit) }
            ?: (externalIds["imdb"] ?: parts.firstOrNull())
                ?.takeIf { it.startsWith("tt") && it.length > 2 && it.drop(2).all(Char::isDigit) }
                ?.let { lookup(it) }
            ?: return null
        return when (type) {
            NuvioMediaType.MOVIE -> NuvioRequest(tmdb, type)
            NuvioMediaType.TV -> NuvioRequest(
                tmdbId = tmdb,
                mediaType = type,
                season = parts.getOrNull(1)?.toIntOrNull() ?: season.toInt().takeIf { it > 0 } ?: 1,
                episode = parts.getOrNull(2)?.toIntOrNull() ?: number.toInt().coerceAtLeast(1),
            )
        }
    }

    /**
     * An anime episode's request: ani.zip's TMDB id, with its TVDB season and episode (TMDB mostly numbers anime
     * seasons the same way), else season 1 and the episode within the entry. Null without a TMDB id.
     */
    fun animeRequest(
        tmdb: String?,
        movie: Boolean,
        tvdbSeason: Int?,
        tvdbEpisode: Int?,
        entryEpisode: Int,
    ): NuvioRequest? {
        val id = tmdb?.trim()?.takeIf { it.isNotEmpty() && it.all(Char::isDigit) } ?: return null
        if (movie) return NuvioRequest(id, NuvioMediaType.MOVIE)
        val numbered = tvdbSeason != null && tvdbSeason > 0 && tvdbEpisode != null && tvdbEpisode > 0
        return NuvioRequest(
            tmdbId = id,
            mediaType = NuvioMediaType.TV,
            season = if (numbered) tvdbSeason else 1,
            episode = if (numbered) tvdbEpisode else entryEpisode.coerceAtLeast(1),
        )
    }
}
