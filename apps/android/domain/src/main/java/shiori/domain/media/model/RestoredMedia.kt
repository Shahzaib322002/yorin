package shiori.domain.media.model

/**
 * One backup entry, ready to merge into the library. Ids inside are ignored; entries match on source and url.
 */
data class RestoredMedia(
    val media: Media,
    val externalIds: List<MediaExternalId>,
    val episodes: List<MediaEpisode>,
    val categoryIds: List<Long>,
    val history: List<RestoredMediaHistory>,
    val tracks: List<MediaTrack>,
)

data class RestoredMediaHistory(
    val episodeUrl: String,
    val lastSeen: Long,
    val watchDurationMs: Long,
)
