package shiori.domain.media.model

data class MediaCategory(
    val id: Long,
    val name: String,
    val order: Long,
    val flags: Long,
)
