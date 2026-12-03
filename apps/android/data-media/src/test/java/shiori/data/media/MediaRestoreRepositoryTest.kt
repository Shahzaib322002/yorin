package shiori.data.media

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.model.RestoredMedia
import shiori.domain.media.model.RestoredMediaHistory

class MediaRestoreRepositoryTest {

    private suspend fun setUp(): Repositories {
        val db = inMemoryMediaDatabase()
        val media = MediaRepositoryImpl(db)
        val episodes = MediaEpisodeRepositoryImpl(db)
        val categories = MediaCategoryRepositoryImpl(db)
        val tracks = MediaTrackRepositoryImpl(db)
        return Repositories(
            media,
            episodes,
            categories,
            tracks,
            MediaRestoreRepositoryImpl(db, media, episodes, categories, tracks),
        )
    }

    private data class Repositories(
        val media: MediaRepositoryImpl,
        val episodes: MediaEpisodeRepositoryImpl,
        val categories: MediaCategoryRepositoryImpl,
        val tracks: MediaTrackRepositoryImpl,
        val restore: MediaRestoreRepositoryImpl,
    )

    @Test
    fun `restoring into an empty library inserts everything`() = runTest {
        val r = setUp()
        val category = r.categories.insert("Watching", 0)

        val (id) = r.restore.restore(
            listOf(
                restored(
                    episodes = listOf(episode("/e1", seen = true), episode("/e2", positionMs = 30_000)),
                    categoryIds = listOf(category),
                    history = listOf(RestoredMediaHistory("/e2", 50, 30_000)),
                    tracks = listOf(track(lastEpisodeSeen = 1.0)),
                ),
            ),
        )

        r.media.getById(id)!!.favorite shouldBe true
        r.episodes.getByMediaId(id).map { Triple(it.url, it.seen, it.positionMs) } shouldContainExactly listOf(
            Triple("/e1", true, 0L),
            Triple("/e2", false, 30_000L),
        )
        r.categories.getByMediaIds(listOf(id))[id]!!.map { it.id } shouldContainExactly listOf(category)
        r.episodes.getHistoryByMediaIds(listOf(id))[id]!!.single().lastSeen shouldBe 50
        r.tracks.getByMediaId(id).single().lastEpisodeSeen shouldBe 1.0
        r.media.getExternalIdsByMediaIds(listOf(id))[id]!!.single().externalId shouldBe "21"
    }

    @Test
    fun `restoring over the library merges by the shared rules`() = runTest {
        val r = setUp()
        val id = r.media.insert(Media.create(1, "/a", "Local").copy(initialized = true, notes = "mine"))
        r.media.upsertExternalId(MediaExternalId(id, "anilist", "local"))
        val local = MediaEpisode.create("", "").copy(mediaId = id)
        r.episodes.insert(
            listOf(
                local.copy(url = "/seen-here", seen = true, positionMs = 10_000),
                local.copy(url = "/further-here", positionMs = 90_000),
                local.copy(url = "/further-there", positionMs = 10_000, bookmark = true),
            ),
        )
        val seenHere = r.episodes.getByMediaId(id).first { it.url == "/seen-here" }.id
        r.episodes.upsertHistory(seenHere, lastSeen = 100, watchDurationMs = 5)
        r.tracks.upsert(track(lastEpisodeSeen = 5.0).copy(mediaId = id, libraryId = 77))

        r.restore.restore(
            listOf(
                restored(
                    title = "Backup",
                    episodes = listOf(
                        episode("/seen-here", positionMs = 50_000),
                        episode("/further-here", positionMs = 20_000),
                        episode("/further-there", positionMs = 40_000, seen = false),
                        episode("/new", seen = true),
                    ),
                    history = listOf(RestoredMediaHistory("/seen-here", 50, 9)),
                    tracks = listOf(track(lastEpisodeSeen = 3.0).copy(score = 9.0)),
                ),
            ),
        )

        val media = r.media.getById(id)!!
        media.title shouldBe "Local"
        media.notes shouldBe "mine"
        media.favorite shouldBe true
        r.episodes.getByMediaId(id).associate { it.url to Triple(it.seen, it.positionMs, it.bookmark) } shouldBe mapOf(
            "/seen-here" to Triple(true, 10_000L, false),
            "/further-here" to Triple(false, 90_000L, false),
            "/further-there" to Triple(false, 40_000L, true),
            "/new" to Triple(true, 0L, false),
        )
        r.episodes.getHistoryByMediaIds(listOf(id))[id]!!.single().let {
            it.lastSeen shouldBe 100
            it.watchDurationMs shouldBe 9
        }
        r.tracks.getByMediaId(id).single().let {
            it.lastEpisodeSeen shouldBe 5.0
            it.score shouldBe 9.0
            it.libraryId shouldBe 77
        }
        r.media.getExternalIdsByMediaIds(listOf(id))[id]!!.map { it.externalId } shouldContainExactlyInAnyOrder
            listOf("local")
    }

    @Test
    fun `restoring the same backup twice changes nothing`() = runTest {
        val r = setUp()
        val entry = restored(episodes = listOf(episode("/e1", positionMs = 1_000)))

        val (first) = r.restore.restore(listOf(entry))
        val before = r.episodes.getByMediaId(first)
        val (second) = r.restore.restore(listOf(entry))

        second shouldBe first
        r.episodes.getByMediaId(first) shouldBe before
    }

    private fun restored(
        title: String = "A",
        episodes: List<MediaEpisode> = emptyList(),
        categoryIds: List<Long> = emptyList(),
        history: List<RestoredMediaHistory> = emptyList(),
        tracks: List<MediaTrack> = emptyList(),
    ) = RestoredMedia(
        media = Media.create(1, "/a", title).copy(favorite = true, dateAdded = 1),
        externalIds = listOf(MediaExternalId(-1, "anilist", "21")),
        episodes = episodes,
        categoryIds = categoryIds,
        history = history,
        tracks = tracks,
    )

    private fun episode(url: String, seen: Boolean = false, positionMs: Long = 0) =
        MediaEpisode.create(url, url).copy(seen = seen, positionMs = positionMs)

    private fun track(lastEpisodeSeen: Double) =
        MediaTrack(-1, -1, 2, 21, null, "A", lastEpisodeSeen, 12, 1, 8.0, "https://anilist.co/anime/21", 0, 0, false)
}
