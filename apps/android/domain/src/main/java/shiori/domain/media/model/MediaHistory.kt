package shiori.domain.media.model

data class MediaHistory(
    val id: Long,
    val episodeId: Long,
    val lastSeen: Long,
    val watchDurationMs: Long,
)
