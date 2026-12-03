package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOne
import app.cash.sqldelight.async.coroutines.awaitAsOneOrNull
import app.cash.sqldelight.coroutines.asFlow
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge

/** The media library (anime, movies, TV) as the Yorin account sync reads and writes it. */
@Inject
@SingleIn(AppScope::class)
class AccountMediaSource(private val database: MediaDatabase) {

    private val q get() = database.media_accountQueries

    data class Title(
        val id: Long,
        /** `MediaKind.value`. */
        val kind: Long,
        val sourceId: Long,
        val url: String,
        val title: String,
        val cover: String?,
        val favorite: Boolean,
        val dateAdded: Long,
    )

    data class Episode(
        val id: Long,
        val mediaId: Long,
        val url: String,
        val name: String,
        val number: Double,
        val season: Double,
        val seen: Boolean,
        val positionMs: Long,
        val durationMs: Long,
        val lastSeen: Long?,
    )

    data class Category(val id: Long, val name: String, val order: Long)

    /** Titles in the library or with watch progress. */
    suspend fun titles(): List<Title> = q.accountTitles().awaitAsList().map {
        Title(it.id, it.kind, it.source_id, it.url, it.title, it.thumbnail_url, it.favorite, it.date_added)
    }

    suspend fun title(sourceId: Long, url: String): Title? = q.accountTitle(sourceId, url).awaitAsOneOrNull()?.let {
        Title(it.id, it.kind, it.source_id, it.url, it.title, it.thumbnail_url, it.favorite, it.date_added)
    }

    suspend fun episodes(mediaIds: Collection<Long>): List<Episode> = mediaIds.chunked(500).flatMap { ids ->
        q.accountEpisodes(ids).awaitAsList().map {
            Episode(
                it.id, it.media_id, it.url, it.name, it.episode_number, it.season_number, it.seen, it.position_ms,
                it.duration_ms, it.last_seen,
            )
        }
    }

    suspend fun categories(): List<Category> =
        q.accountCategories().awaitAsList().map { Category(it.id, it.name, it.order) }

    /** Category names by title. */
    suspend fun titleCategories(): Map<Long, List<String>> =
        q.accountTitleCategories().awaitAsList().groupBy({ it.media_id }, { it.name })

    /** AniList, MAL, TMDB and IMDb ids by title. */
    suspend fun externalIds(): Map<Long, Map<String, String>> =
        q.accountExternalIds().awaitAsList().groupBy { it.media_id }
            .mapValues { (_, rows) -> rows.associate { it.provider to it.external_id } }

    /** Fires on any change to titles, episodes or categories. */
    fun changes(): Flow<Unit> = merge(
        q.accountSignalMedia().asFlow(),
        q.accountSignalEpisode().asFlow(),
        q.accountSignalHistory().asFlow(),
        q.accountSignalCategory().asFlow(),
        q.accountSignalMediaCategory().asFlow(),
    ).map { }

    suspend fun <T> transaction(block: suspend AccountMediaSource.() -> T): T =
        database.transactionWithResult { this@AccountMediaSource.block() }

    /** A title the cloud has in the library and this device hasn't seen yet. */
    suspend fun insert(kind: Long, sourceId: Long, url: String, title: String, cover: String?, dateAdded: Long): Long {
        q.accountInsert(kind, sourceId, url, title, cover, dateAdded)
        return q.accountInsertedId().awaitAsOne()
    }

    suspend fun setFavorite(id: Long, favorite: Boolean, dateAdded: Long) =
        q.accountSetFavorite(favorite, dateAdded, id)

    /** Fills in a title and cover the device doesn't know yet. */
    suspend fun fill(id: Long, title: String, cover: String?) {
        if (title.isNotEmpty()) q.accountFillTitle(title, id)
        if (cover != null) q.accountFillCover(cover, id)
    }

    suspend fun addExternalId(mediaId: Long, provider: String, id: String) = q.accountAddExternalId(
        mediaId,
        provider,
        id,
    )

    suspend fun setCategories(mediaId: Long, categoryIds: List<Long>) {
        q.accountClearCategories(mediaId)
        categoryIds.forEach { q.accountAddCategory(mediaId, it) }
    }

    /** The category of that name (any case), created when missing. */
    suspend fun categoryId(name: String): Long {
        val key = name.trim().lowercase()
        q.accountCategoryByName(key).awaitAsOneOrNull()?.let { return it }
        q.accountInsertCategory(name.trim())
        return q.accountCategoryByName(key).awaitAsOne()
    }

    suspend fun updateCategory(id: Long, name: String, order: Long?) {
        q.accountUpdateCategory(name, id)
        if (order != null) q.accountSetCategoryOrder(order, id)
    }

    suspend fun deleteCategory(id: Long) = q.accountDeleteCategory(id)

    /** Records [lastSeen] as the episode's last watch time unless this device watched it later. */
    suspend fun setLastSeen(id: Long, lastSeen: Long) = q.accountSetLastSeen(id, lastSeen)

    suspend fun setEpisode(id: Long, seen: Boolean?, positionMs: Long?, durationMs: Long) {
        if (seen != null) q.accountSetSeen(seen, id)
        if (positionMs != null) q.accountSetPosition(positionMs, id)
        if (durationMs > 0) q.accountRaiseDuration(durationMs, id)
    }
}
