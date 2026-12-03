package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOne
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import shiori.domain.media.model.MediaCategory
import shiori.domain.media.repository.MediaCategoryRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class MediaCategoryRepositoryImpl(
    private val database: MediaDatabase,
) : MediaCategoryRepository {

    override suspend fun getAll(): List<MediaCategory> {
        return database.media_categoryQueries.getAll().awaitAsList().map { it.toDomain() }
    }

    override suspend fun getByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaCategory>> {
        return database.media_categoryQueries.getCategoriesByMediaIds(mediaIds) { mediaId, id, name, order, flags ->
            mediaId to MediaCategory(id, name, order, flags)
        }
            .awaitAsList()
            .groupBy({ it.first }, { it.second })
    }

    override suspend fun insert(name: String, flags: Long): Long {
        return database.transactionWithResult {
            database.media_categoryQueries.insert(name, flags)
            database.media_categoryQueries.selectLastInsertedRowId().awaitAsOne()
        }
    }

    override suspend fun setMediaCategories(mediaId: Long, categoryIds: List<Long>) {
        database.transaction {
            database.media_categoriesQueries.deleteByMediaId(mediaId)
            categoryIds.forEach { database.media_categoriesQueries.insert(mediaId, it) }
        }
    }

    override suspend fun rename(id: Long, name: String) {
        database.media_categoryQueries.updateName(name, id)
    }

    override suspend fun delete(id: Long) {
        database.transaction {
            // Not left to ON DELETE CASCADE, which only runs with foreign keys switched on.
            database.media_categoriesQueries.deleteByCategoryId(id)
            database.media_categoryQueries.delete(id)
        }
    }

    override suspend fun reorder(ids: List<Long>) {
        database.transaction {
            ids.forEachIndexed { index, id -> database.media_categoryQueries.updateOrder(index.toLong(), id) }
        }
    }
}
