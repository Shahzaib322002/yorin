package shiori.domain.media.model

/**
 * @property kind `shiori` for our signed format, `zangetsu` for Zangetsu-format repos.
 */
data class MediaSourceRepo(
    val url: String,
    val name: String,
    val kind: String,
    val signingKey: String?,
)
