package yorin.account

import kotlinx.serialization.json.JsonObject

/** Where a row lives in this device's databases. */
sealed interface Target {
    data class Manga(val id: Long) : Target
    data class Media(val id: Long) : Target
    data class Chapter(val id: Long) : Target

    /** Every copy of one episode (sub and dub, other URLs): they share a unit key. The one watched last first. */
    data class Episodes(val ids: List<Long>) : Target
    data class MangaCategory(val id: Long) : Target
    data class MediaCategory(val id: Long) : Target
}

/** One of this device's rows in contract shape. */
data class LocalRow(
    val table: SyncTable,
    val key: String,
    val kind: String?,
    val data: JsonObject,
    /** When it last changed here, if the app records it (device ms, 0 unknown): date added, last read. */
    val hint: Long,
    val target: Target,
)

/** A cloud row to write into this device's library. Null fields stay as they are. */
sealed interface LocalChange {
    data class Library(
        val owner: Keys.Owner,
        /** Null creates the title (only for titles in the library). */
        val titleId: Long?,
        val sourceId: Long,
        val url: String,
        /** `anime`, `movie`, `tv` for media. */
        val kind: String?,
        val title: String,
        val cover: String?,
        val favorite: Boolean,
        /** Device ms. */
        val addedAt: Long,
        /** Category names to file it under; null leaves them. */
        val categories: List<String>?,
        /** Added where the title has none for that provider. */
        val externalIds: Map<String, String>,
    ) : LocalChange

    /** [readAt]: another device's last read time (ms) for the history; never moves a later local time back. */
    data class Chapter(val id: Long, val read: Boolean?, val lastPage: Long?, val readAt: Long? = null) : LocalChange

    /** [seenAt] goes to the history of the first id, the copy watched last here. */
    data class Episodes(
        val ids: List<Long>,
        val watched: Boolean?,
        val positionMs: Long?,
        val durationMs: Long,
        val seenAt: Long? = null,
    ) : LocalChange

    data class CreateCategory(val owner: Keys.Owner, val name: String, val order: Long?) : LocalChange

    data class UpdateCategory(val owner: Keys.Owner, val id: Long, val name: String, val order: Long?) : LocalChange

    data class DeleteCategory(val owner: Keys.Owner, val id: Long) : LocalChange
}

/** This device's manga and media library, as sync rows. The app implements it over its databases. */
interface LocalLibrary {
    /**
     * Every row this device has: titles in the library or with progress, their read chapters and watched episodes,
     * and the categories. Titles and units in [cloudKeys] (item keys and progress keys) are listed too when they exist
     * here, so a cloud row can be compared and applied.
     */
    suspend fun snapshot(cloudKeys: Set<String>): List<LocalRow>

    /** Writes cloud rows here: categories first, then titles, then progress. */
    suspend fun apply(changes: List<LocalChange>)
}
