package shiori.domain.media.repository

import kotlinx.coroutines.flow.Flow
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaMapping

interface MediaRepository {

    suspend fun getById(id: Long): Media?

    suspend fun getByUrlAndSourceId(url: String, sourceId: Long): Media?

    suspend fun getFavorites(): List<Media>

    fun getFavoritesAsFlow(): Flow<List<Media>>

    /** Entries outside the library that still have a seen or started episode. */
    suspend fun getWatchedNotInLibrary(): List<Media>

    /** One page of [getFavorites], in its order (title, then id), after the entry ([afterTitle], [afterId]). */
    suspend fun getFavoritesPage(afterTitle: String, afterId: Long, limit: Long): List<Media> =
        getFavorites().sortedWith(compareBy({ it.title }, { it.id }))
            .filter { it.title > afterTitle || (it.title == afterTitle && it.id > afterId) }
            .take(limit.toInt())

    suspend fun getFavoriteIds(): List<Long> = getFavorites().map { it.id }

    /** One page of [getWatchedNotInLibrary] by id, after [afterId]. */
    suspend fun getWatchedNotInLibraryPage(afterId: Long, limit: Long): List<Media> =
        getWatchedNotInLibrary().sortedBy { it.id }.filter { it.id > afterId }.take(limit.toInt())

    suspend fun getWatchedNotInLibraryIds(): List<Long> = getWatchedNotInLibrary().map { it.id }

    /** @return the new id. */
    suspend fun insert(media: Media): Long

    suspend fun update(media: Media)

    /** Moves the entry to another source ("Watching from"); its episodes, progress and tracks stay. */
    suspend fun moveSource(id: Long, sourceId: Long, url: String): Unit = throw UnsupportedOperationException()

    suspend fun setParent(id: Long, parentId: Long?)

    suspend fun delete(id: Long)

    suspend fun getExternalIdsByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaExternalId>>

    suspend fun upsertExternalId(externalId: MediaExternalId)

    suspend fun getMappings(provider: String, catalogId: String): List<MediaMapping>

    suspend fun upsertMapping(mapping: MediaMapping)
}
