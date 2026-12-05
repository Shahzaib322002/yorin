package mihon.feature.media.ui.library

/**
 * Titles removed from Continue watching, stored as `mediaId:removedAt` (ms). Removing hides only the card: history,
 * progress and the library stay, and watching the title again after [removedAt] brings it back.
 */
object ContinueWatchingHides {

    fun decode(stored: Set<String>): Map<Long, Long> = stored.mapNotNull { value ->
        val id = value.substringBefore(':').toLongOrNull() ?: return@mapNotNull null
        val at = value.substringAfter(':', "").toLongOrNull() ?: return@mapNotNull null
        id to at
    }.toMap()

    fun hide(stored: Set<String>, mediaId: Long, at: Long): Set<String> = unhide(stored, mediaId) + "$mediaId:$at"

    fun unhide(stored: Set<String>, mediaId: Long): Set<String> =
        stored.filterNot { it.substringBefore(':') == mediaId.toString() }.toSet()

    /** [entries] without the hidden ones that weren't watched since they were removed. */
    fun visible(entries: List<MediaLibraryEntry>, hidden: Map<Long, Long>): List<MediaLibraryEntry> =
        if (hidden.isEmpty()) {
            entries
        } else {
            entries.filter { entry -> hidden[entry.media.id]?.let { entry.lastWatched > it } ?: true }
        }
}
