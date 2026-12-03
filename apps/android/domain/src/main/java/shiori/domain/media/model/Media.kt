package shiori.domain.media.model

data class Media(
    val id: Long,
    val kind: MediaKind,
    val sourceId: Long,
    val url: String,
    val title: String,
    val description: String?,
    val genre: List<String>,
    val status: Long,
    val thumbnailUrl: String?,
    val backgroundUrl: String?,
    val year: Int?,
    val favorite: Boolean,
    val dateAdded: Long,
    val episodeFlags: Long,
    val viewerFlags: Long,
    val updateStrategy: Long,
    val initialized: Boolean,
    val lastUpdate: Long,
    val parentId: Long?,
    val seasonNumber: Double,
    val fetchType: Long,
    val notes: String,
) {
    companion object {
        /** Aniyomi's `FetchType.Episodes`; `0` is `Seasons`. */
        const val FETCH_TYPE_EPISODES = 1L

        fun create(sourceId: Long, url: String, title: String) = Media(
            id = -1,
            kind = MediaKind.ANIME,
            sourceId = sourceId,
            url = url,
            title = title,
            description = null,
            genre = emptyList(),
            status = 0,
            thumbnailUrl = null,
            backgroundUrl = null,
            year = null,
            favorite = false,
            dateAdded = 0,
            episodeFlags = 0,
            viewerFlags = 0,
            updateStrategy = 0,
            initialized = false,
            lastUpdate = 0,
            parentId = null,
            seasonNumber = -1.0,
            fetchType = FETCH_TYPE_EPISODES,
            notes = "",
        )
    }
}
