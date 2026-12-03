package eu.kanade.tachiyomi.data.backup.media

import eu.kanade.tachiyomi.data.backup.BackupWriter
import eu.kanade.tachiyomi.data.backup.create.BackupOptions
import eu.kanade.tachiyomi.data.backup.create.creators.AnimeBackupCreator
import eu.kanade.tachiyomi.data.backup.models.Backup
import io.kotest.matchers.ints.shouldBeLessThanOrEqual
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.protobuf.ProtoBuf
import okio.Buffer
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.repository.MediaRepository

/** A media library far larger than a page, written without reading the whole library at once. */
class MediaBackupStreamingTest {

    /** Refuses the whole-library reads and records the largest page asked for. */
    private class PagedOnly(private val delegate: MediaRepository) : MediaRepository by delegate {
        var largestPage = 0
        var pages = 0

        override suspend fun getFavorites(): List<Media> = error("read the whole library")

        override suspend fun getWatchedNotInLibrary(): List<Media> = error("read the whole library")

        override suspend fun getFavoritesPage(afterTitle: String, afterId: Long, limit: Long): List<Media> =
            delegate.getFavoritesPage(afterTitle, afterId, limit).also(::count)

        override suspend fun getWatchedNotInLibraryPage(afterId: Long, limit: Long): List<Media> =
            delegate.getWatchedNotInLibraryPage(afterId, limit).also(::count)

        private fun count(page: List<Media>) {
            pages++
            largestPage = maxOf(largestPage, page.size)
        }
    }

    /** What the creator read before it paged: the whole library and the watched titles in one list. */
    private class OneShot(private val delegate: MediaRepository) : MediaRepository by delegate {
        override suspend fun getFavoritesPage(afterTitle: String, afterId: Long, limit: Long): List<Media> =
            if (afterId == -1L) delegate.getFavorites() + delegate.getWatchedNotInLibrary() else emptyList()

        override suspend fun getWatchedNotInLibraryPage(afterId: Long, limit: Long): List<Media> = emptyList()
    }

    @Test
    fun `a large library streams in pages and writes the same bytes as reading it at once`() = runTest {
        val library = MediaTestLibrary.create()
        library.seedLarge(favorites = 1_050, watchedOutside = 230, episodesEach = 6)
        val options = BackupOptions(readEntries = true)

        val paged = PagedOnly(library.media)
        val streamed = write(library.creatorWith(paged), options)
        val oneShot = write(library.creatorWith(OneShot(library.media)), options)

        streamed.contentEquals(oneShot) shouldBe true
        paged.largestPage shouldBeLessThanOrEqual AnimeBackupCreator.CHUNK_SIZE
        // 11 library pages (the last short) and 3 for the watched titles
        paged.pages shouldBe 14

        val decoded = ProtoBuf.decodeFromByteArray(Backup.serializer(), streamed)
        decoded.backupAnime.size shouldBe 1_280
        decoded.backupAnime.take(4).map { it.title } shouldBe listOf("Show 0000", "Show 0000", "Show 0000", "Show 0001")
        decoded.backupAnime.all { it.episodes.size == 2 } shouldBe true
        // Seasons keep their parent across pages
        decoded.backupAnime.count { it.parentId != null } shouldBe 350
    }

    private fun MediaTestLibrary.creatorWith(media: MediaRepository) =
        AnimeBackupCreator(media, episodes, categories, tracks, addons, repos)

    private suspend fun write(creator: AnimeBackupCreator, options: BackupOptions): ByteArray {
        val buffer = Buffer()
        val writer = BackupWriter(buffer, ProtoBuf)
        val sources = mutableSetOf<Long>()
        creator(options).collect {
            writer.writeAnimeEntry(it)
            sources += it.source
        }
        writer.writeMetadata(Backup(emptyList()).apply { creator.fillMetadata(this, sources, options) })
        return buffer.readByteArray()
    }

    /**
     * Titles repeat in threes so pages split runs of equal titles; every third entry is a season of the entry
     * before it, and each title has one watched and one started episode among untouched ones.
     */
    private suspend fun MediaTestLibrary.seedLarge(favorites: Int, watchedOutside: Int, episodesEach: Int) {
        val base = MediaEpisode.create("", "")
        var previous: Long? = null
        for (index in 0 until favorites + watchedOutside) {
            val favorite = index < favorites
            val id = media.insert(
                Media.create(1, "/show/$index", "Show %04d".format(index / 3)).copy(
                    favorite = favorite,
                    description = "A long enough description for entry $index. ".repeat(4),
                    dateAdded = index.toLong(),
                ),
            )
            if (index % 3 == 2 && favorite) previous?.let { media.setParent(id, it) }
            previous = id
            episodes.insert(
                (1..episodesEach).map { number ->
                    base.copy(
                        mediaId = id,
                        url = "/show/$index/$number",
                        name = "Episode $number",
                        episodeNumber = number.toDouble(),
                        sourceOrder = number.toLong(),
                        seen = number == 1,
                        positionMs = if (number == 2) 60_000 else 0,
                        durationMs = 1_440_000,
                    )
                },
            )
        }
    }
}
