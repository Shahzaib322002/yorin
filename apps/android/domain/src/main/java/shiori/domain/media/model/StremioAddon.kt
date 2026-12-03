package shiori.domain.media.model

data class StremioAddon(
    val transportUrl: String,
    val manifestJson: String,
    val position: Long,
    val enabled: Boolean,
    val addedAt: Long,
)
