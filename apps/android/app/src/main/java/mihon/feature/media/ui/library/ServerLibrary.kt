package mihon.feature.media.ui.library

import mihon.feature.media.jellyfin.JellyfinLibrary
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.TvFilter

/** One title of a server's own library, as Library's server filter shows it. */
data class ServerTitle(
    /** The item's url for the show page, or a share's folder path. */
    val url: String,
    val title: String,
    val posterUrl: String?,
    val caption: String?,
    val folder: Boolean = false,
)

/** Where paging a server's libraries stands: which of its libraries, and how many of it were loaded. */
data class ServerCursor(val library: Int = 0, val start: Int = 0)

/**
 * Library › a server chip: the server's whole library for the section (not only titles saved to Yorin), library by
 * library and page by page, with saved titles marked.
 */
object ServerLibrary {

    /** The Jellyfin/Emby item types for the section and its Shows · Movies filter. */
    fun types(mode: MediaMode, filter: TvFilter): String = when {
        mode == MediaMode.ANIME -> "Series,Movie"
        filter == TvFilter.SHOWS -> "Series"
        filter == TvFilter.MOVIES -> "Movie,Video"
        else -> "Movie,Series,Video"
    }

    /**
     * The libraries the section reads: Anime those named like anime, Movies & TV the others. When no library tells
     * them apart, all of them.
     */
    fun libraries(mode: MediaMode, libraries: List<JellyfinLibrary>): List<JellyfinLibrary> {
        val (anime, other) = libraries.partition { it.name.contains("anime", ignoreCase = true) }
        val picked = if (mode == MediaMode.ANIME) anime else other
        return picked.ifEmpty { libraries }
    }

    /** The cursor after a page of [received] items out of [total]; the next library once this one is done. */
    fun advance(cursor: ServerCursor, received: Int, total: Int): ServerCursor {
        val start = cursor.start + received
        return if (received == 0 || start >= total) ServerCursor(cursor.library + 1, 0) else cursor.copy(start = start)
    }

    fun ended(cursor: ServerCursor, libraryCount: Int): Boolean = cursor.library >= libraryCount

    /** The urls of [sourceId]'s titles already saved to the Yorin library. */
    fun saved(entries: List<MediaLibraryEntry>, sourceId: Long): Set<String> =
        entries.asSequence().filter { it.media.sourceId == sourceId }.map { it.media.url }.toSet()
}
