package shiori.domain.media.model

/** Stored and backed up as [value], shared with the iOS app. */
enum class MediaKind(val value: Long) {
    ANIME(0),
    TV(1),
    MOVIE(2),
    OTHER(3),
    ;

    companion object {
        fun from(value: Long): MediaKind = entries.firstOrNull { it.value == value } ?: OTHER
    }
}
