package shiori.domain.media.model

/**
 * An id of the entry on another service, e.g. provider `mal`, `anilist`, `kitsu`, `simkl`, `trakt`, `tmdb`, `imdb`,
 * `tvdb`, `anidb`, or `stremio:<type>` for the Stremio meta id (backed up as its own field).
 */
data class MediaExternalId(
    val mediaId: Long,
    val provider: String,
    val externalId: String,
) {
    companion object {
        const val STREMIO_PREFIX = "stremio:"
    }
}
