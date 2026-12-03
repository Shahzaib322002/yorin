package shiori.domain.media.model

data class MediaMapping(
    val provider: String,
    val catalogId: String,
    val sourceId: Long,
    val url: String,
    val updatedAt: Long,
)
