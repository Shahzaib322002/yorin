package shiori.domain.media.repository

import shiori.domain.media.model.MediaCategory

interface MediaCategoryRepository {

    suspend fun getAll(): List<MediaCategory>

    suspend fun getByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaCategory>>

    /** Appends a category after the last one. @return the new id. */
    suspend fun insert(name: String, flags: Long): Long

    suspend fun setMediaCategories(mediaId: Long, categoryIds: List<Long>)

    suspend fun rename(id: Long, name: String)

    /** Removes the category; its titles keep their other categories. */
    suspend fun delete(id: Long)

    /** Writes `order` = position in [ids] for each. */
    suspend fun reorder(ids: List<Long>)
}
