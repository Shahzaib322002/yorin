package tachiyomi.data.account

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOne
import app.cash.sqldelight.async.coroutines.awaitAsOneOrNull
import app.cash.sqldelight.coroutines.asFlow
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.source.model.UpdateStrategy
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.serialization.json.JsonObject
import tachiyomi.data.AccountChapters
import tachiyomi.data.AccountProgress
import tachiyomi.data.AccountTitle
import tachiyomi.data.AccountTitles
import tachiyomi.data.Database
import kotlin.time.Instant

/** The manga library as the Yorin account sync reads and writes it. */
@Inject
@SingleIn(AppScope::class)
class AccountMangaSource(private val database: Database) {

    private val q get() = database.accountQueries

    data class Title(
        val id: Long,
        val sourceId: Long,
        val url: String,
        val title: String,
        val cover: String?,
        val favoriteAt: Instant?,
    )

    data class Chapter(
        val id: Long,
        val mangaId: Long,
        val url: String,
        val name: String,
        val number: Double,
        val read: Boolean,
        val lastPage: Int,
        val readAt: Instant?,
    )

    data class Category(val id: Long, val name: String, val order: Long)

    /** Titles in the library or with reading progress. */
    suspend fun titles(): List<Title> = q.accountTitles().awaitAsList().map { it.toTitle() }

    suspend fun title(sourceId: Long, url: String): Title? = q.accountTitle(sourceId, url).awaitAsOneOrNull()?.toTitle()

    /** Chapters read or started. */
    suspend fun progress(): List<Chapter> = q.accountProgress().awaitAsList().map { it.toChapter() }

    suspend fun chapters(mangaId: Long, urls: Collection<String>): List<Chapter> =
        urls.chunked(500).flatMap { q.accountChapters(mangaId, it).awaitAsList().map { r -> r.toChapter() } }

    suspend fun categories(): List<Category> =
        q.accountCategories().awaitAsList().map { Category(it.id, it.name, it.order) }

    /** Category names by title. */
    suspend fun titleCategories(): Map<Long, List<String>> =
        q.accountTitleCategories().awaitAsList().groupBy({ it.manga_id }, { it.name })

    /** MyAnimeList (tracker 1) and AniList (tracker 2) ids by title. */
    suspend fun trackerIds(): Map<Long, Map<String, String>> =
        q.accountTrackerIds().awaitAsList().groupBy { it.manga_id }.mapValues { (_, rows) ->
            rows.associate { (if (it.tracker_id == 1L) "mal" else "anilist") to it.remote_id.toString() }
        }

    /** Fires on any change to titles, chapters or categories. */
    fun changes(): Flow<Unit> = merge(
        q.accountSignalManga().asFlow(),
        q.accountSignalChapter().asFlow(),
        q.accountSignalHistory().asFlow(),
        q.accountSignalCategory().asFlow(),
        q.accountSignalMangaCategory().asFlow(),
    ).map { }

    suspend fun <T> transaction(block: suspend AccountMangaSource.() -> T): T =
        database.transactionWithResult { this@AccountMangaSource.block() }

    /** A title this device hasn't seen yet: from the cloud's library, or a recommendation being opened. */
    suspend fun insert(sourceId: Long, url: String, title: String, cover: String?, favoriteAt: Instant?): Long =
        database.mangaQueries.insertReturningId(
            sourceId = sourceId,
            remoteUrl = url,
            remoteTitle = title,
            remoteAuthor = null,
            remoteArtist = null,
            remoteDescription = null,
            remoteGenre = null,
            remoteStatus = 0L,
            remoteCover = cover,
            remoteUpdateStrategy = UpdateStrategy.ALWAYS_UPDATE,
            remoteMemo = JsonObject(emptyMap()),
            userFavoriteAt = favoriteAt,
            userNotes = "",
            userReaderFlags = 0L,
            userChapterFlags = 0L,
            stateChapterLastUpdate = null,
            stateChapterNextUpdate = null,
            stateChapterFetchInterval = 0L,
            stateCoverLastModified = null,
            stateInitialized = false,
        ).awaitAsOne()

    suspend fun setFavorite(id: Long, favoriteAt: Instant?) = q.accountSetFavorite(favoriteAt, id)

    /** Fills in a title and cover the device doesn't know yet. */
    suspend fun fill(id: Long, title: String, cover: String?) {
        if (title.isNotEmpty()) q.accountFillTitle(title, id)
        if (cover != null) q.accountFillCover(cover, id)
    }

    suspend fun setCategories(mangaId: Long, categoryIds: List<Long>) {
        q.accountClearCategories(mangaId)
        categoryIds.forEach { q.accountAddCategory(mangaId, it) }
    }

    /** The category of that name (any case), created when missing. */
    suspend fun categoryId(name: String): Long {
        val key = name.trim().lowercase()
        q.accountCategoryByName(key).awaitAsOneOrNull()?.let { return it }
        q.accountInsertCategory(name.trim())
        return q.accountCategoryByName(key).awaitAsOne()
    }

    suspend fun renameCategory(id: Long, name: String) = q.accountRenameCategory(name, id)

    suspend fun deleteCategory(id: Long) = q.accountDeleteCategory(id)

    suspend fun setChapter(id: Long, read: Boolean?, lastPage: Int?) {
        if (read != null) q.accountSetRead(read, id)
        if (lastPage != null) q.accountSetLastPage(lastPage, id)
    }

    /** Records [readAt] as the chapter's last read time unless this device read it later. */
    suspend fun setReadAt(id: Long, readAt: Instant) = q.accountSetReadAt(readAt, id)

    private fun AccountTitles.toTitle() = Title(id, source_id, remote_url, remote_title, remote_cover, user_favorite_at)

    private fun AccountTitle.toTitle() = Title(id, source_id, remote_url, remote_title, remote_cover, user_favorite_at)

    private fun AccountProgress.toChapter() = Chapter(
        id,
        manga_id,
        remote_url,
        remote_name,
        remote_chapter_number,
        user_read,
        user_last_page_read,
        read_at,
    )

    private fun AccountChapters.toChapter() = Chapter(
        id,
        manga_id,
        remote_url,
        remote_name,
        remote_chapter_number,
        user_read,
        user_last_page_read,
        read_at,
    )
}
