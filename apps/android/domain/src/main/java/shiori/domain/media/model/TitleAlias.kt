package shiori.domain.media.model

/**
 * A cached English title of a library series, keyed by its normalised title and [kind] (`manga` or `anime`).
 * [english] is null when the series was looked up and has none; [source] is `anilist`, `mal`, `search` or `none`.
 */
data class TitleAlias(
    val titleKey: String,
    val kind: String,
    val english: String?,
    val source: String,
    val remoteId: Long?,
    val fetchedAt: Long,
)
