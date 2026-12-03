package shiori.domain.media.model

data class MediaEpisode(
    val id: Long,
    val mediaId: Long,
    val url: String,
    val name: String,
    val scanlator: String?,
    val episodeNumber: Double,
    val seasonNumber: Double,
    val sourceOrder: Long,
    val dateUpload: Long,
    val dateFetch: Long,
    val seen: Boolean,
    val bookmark: Boolean,
    val filler: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val summary: String?,
    val previewUrl: String?,
) {
    /** Whether the user did anything with it, which is what a backup keeps by default. */
    val hasState: Boolean
        get() = seen || bookmark || filler || positionMs > 0

    companion object {
        fun create(url: String, name: String) = MediaEpisode(
            id = -1,
            mediaId = -1,
            url = url,
            name = name,
            scanlator = null,
            episodeNumber = -1.0,
            seasonNumber = -1.0,
            sourceOrder = 0,
            dateUpload = 0,
            dateFetch = 0,
            seen = false,
            bookmark = false,
            filler = false,
            positionMs = 0,
            durationMs = 0,
            summary = null,
            previewUrl = null,
        )
    }
}
