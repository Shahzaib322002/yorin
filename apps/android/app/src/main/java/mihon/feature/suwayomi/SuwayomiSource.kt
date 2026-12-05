package mihon.feature.suwayomi

import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.async
import kotlinx.coroutines.supervisorScope
import okhttp3.Headers
import okhttp3.OkHttpClient

/**
 * One source installed on a Suwayomi server (`docs/SUWAYOMI.md`). To the rest of the app it is an ordinary
 * [HttpSource]: Browse, the library, updates and the reader call it, and every call goes to the server's GraphQL API.
 * [headers] carry the server's Basic auth, so covers (Coil) and pages (reader, downloads) send it too.
 */
class SuwayomiSource(
    val serverId: Long,
    val serverName: String,
    val remote: SuwayomiRemoteSource,
    private val api: SuwayomiClient,
    override val client: OkHttpClient,
) : HttpSource() {

    override val id: Long = SuwayomiRules.sourceId(serverId, remote.id)
    override val name: String = remote.name
    override val lang: String = remote.lang
    override val baseUrl: String = api.base
    override val supportsLatest: Boolean = remote.supportsLatest

    // The app adds its User-Agent when a request has none
    override fun headersBuilder(): Headers.Builder = Headers.Builder().apply {
        api.headers().forEach { (name, value) -> set(name, value) }
    }

    override suspend fun getPopularManga(page: Int): MangasPage = browse(SuwayomiBrowseType.POPULAR, page, null)

    override suspend fun getLatestUpdates(page: Int): MangasPage = browse(SuwayomiBrowseType.LATEST, page, null)

    override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
        if (query.isBlank()) {
            getPopularManga(page)
        } else {
            browse(SuwayomiBrowseType.SEARCH, page, query)
        }

    private suspend fun browse(type: SuwayomiBrowseType, page: Int, query: String?): MangasPage {
        val answer = api.browse(remote.id, type, page, query)
        return MangasPage(answer.mangas.map { it.toSManga() }, answer.hasNextPage)
    }

    override suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate = supervisorScope {
        val id = manga.url.toInt()
        val details = if (fetchDetails) async { api.manga(id).toSManga().also { it.memo = manga.memo } } else null
        val list = if (fetchChapters) async { api.chapters(id).map { it.toSChapter() } } else null
        SMangaUpdate(details?.await() ?: manga, list?.await() ?: chapters)
    }

    override suspend fun getPageList(chapter: SChapter): List<Page> =
        api.pages(chapter.url.toInt()).mapIndexed { index, url -> Page(index, imageUrl = url) }

    /** The manga's page in the server's web app. */
    override fun getMangaUrl(manga: SManga): String = "$baseUrl/manga/${manga.url}"

    override fun getChapterUrl(chapter: SChapter): String = baseUrl

    override fun toString(): String = "$name (${lang.uppercase()}, Suwayomi · $serverName)"

    private fun SuwayomiManga.toSManga(): SManga = SManga.create().also {
        it.url = url
        it.title = title
        it.thumbnail_url = thumbnailUrl
        it.author = author
        it.artist = artist
        it.description = description
        it.genre = genre
        it.status = status
        it.initialized = initialized
    }

    private fun SuwayomiChapter.toSChapter(): SChapter = SChapter.create().also {
        it.url = url
        it.name = name
        it.chapter_number = chapterNumber
        it.scanlator = scanlator
        it.date_upload = dateUpload
    }
}
