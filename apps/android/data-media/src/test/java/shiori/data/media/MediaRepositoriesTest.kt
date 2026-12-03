package shiori.data.media

import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaMapping
import shiori.domain.media.model.MediaSourceRepo
import shiori.domain.media.model.MediaSources
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.model.StremioAddon
import io.kotest.matchers.maps.shouldBeEmpty as shouldBeEmptyMap

class MediaRepositoriesTest {

    @Test
    fun `media round trips and is unique per source and url`() = runTest {
        val db = inMemoryMediaDatabase()
        val repository = MediaRepositoryImpl(db)
        val media = Media.create(sourceId = 7, url = "/a", title = "A").copy(
            kind = MediaKind.TV,
            genre = listOf("Action", "Drama"),
            year = 2024,
            favorite = true,
            seasonNumber = 2.0,
            notes = "n",
        )

        val id = repository.insert(media)

        repository.getById(id) shouldBe media.copy(id = id)
        repository.getByUrlAndSourceId("/a", 7) shouldBe media.copy(id = id)
        repository.getFavorites() shouldContainExactly listOf(media.copy(id = id))
        assertThrows<Exception> { repository.insert(media) }
    }

    @Test
    fun `entries outside the library count as watched only with a seen or started episode`() = runTest {
        val db = inMemoryMediaDatabase()
        val repository = MediaRepositoryImpl(db)
        val episodes = MediaEpisodeRepositoryImpl(db)
        val untouched = repository.insert(Media.create(1, "/untouched", "U"))
        val started = repository.insert(Media.create(1, "/started", "S"))
        episodes.insert(listOf(MediaEpisode.create("/e", "E").copy(mediaId = untouched)))
        episodes.insert(listOf(MediaEpisode.create("/e", "E").copy(mediaId = started, positionMs = 5_000)))

        repository.getWatchedNotInLibrary().map { it.id } shouldContainExactly listOf(started)
    }

    @Test
    fun `episodes, history, external ids and parent follow their media`() = runTest {
        val db = inMemoryMediaDatabase()
        val repository = MediaRepositoryImpl(db)
        val episodes = MediaEpisodeRepositoryImpl(db)
        val parent = repository.insert(Media.create(1, "/parent", "P"))
        val child = repository.insert(Media.create(1, "/child", "C"))
        repository.setParent(child, parent)
        repository.upsertExternalId(MediaExternalId(child, "anilist", "1"))
        repository.upsertExternalId(MediaExternalId(child, "anilist", "2"))
        val (episodeId) = episodes.insert(
            listOf(MediaEpisode.create("/e1", "E1").copy(mediaId = child, seasonNumber = 2.0, episodeNumber = 1.5)),
        )
        episodes.updateProgress(episodeId, seen = false, positionMs = 61_000, durationMs = 1_440_000)
        episodes.upsertHistory(episodeId, lastSeen = 10, watchDurationMs = 100)
        episodes.upsertHistory(episodeId, lastSeen = 20, watchDurationMs = 200)

        repository.getById(child)!!.parentId shouldBe parent
        repository.getExternalIdsByMediaIds(listOf(child))[child]!!.single().externalId shouldBe "2"
        episodes.getByMediaId(child).single().let {
            it.positionMs shouldBe 61_000
            it.durationMs shouldBe 1_440_000
            it.seasonNumber shouldBe 2.0
            it.episodeNumber shouldBe 1.5
        }
        episodes.getHistoryByMediaIds(listOf(child))[child]!!.single().let {
            it.lastSeen shouldBe 20
            it.watchDurationMs shouldBe 200
        }

        repository.delete(parent)
        repository.getById(child)!!.parentId.shouldBeNull()
        repository.delete(child)
        episodes.getByMediaId(child).shouldBeEmpty()
        episodes.getHistoryByMediaIds(listOf(child)).shouldBeEmptyMap()
        repository.getExternalIdsByMediaIds(listOf(child)).shouldBeEmptyMap()
    }

    @Test
    fun `categories append in order and are set per media`() = runTest {
        val db = inMemoryMediaDatabase()
        val categories = MediaCategoryRepositoryImpl(db)
        val mediaId = MediaRepositoryImpl(db).insert(Media.create(1, "/a", "A"))

        val first = categories.insert("Watching", 0)
        val second = categories.insert("Later", 4)
        categories.setMediaCategories(mediaId, listOf(second, first))

        categories.getAll().map { it.name to it.order } shouldContainExactly listOf("Watching" to 0L, "Later" to 1L)
        categories.getByMediaIds(listOf(mediaId))[mediaId]!!.map { it.id } shouldContainExactly listOf(first, second)
        categories.setMediaCategories(mediaId, emptyList())
        categories.getByMediaIds(listOf(mediaId)).shouldBeEmptyMap()
    }

    @Test
    fun `one track per media and tracker`() = runTest {
        val db = inMemoryMediaDatabase()
        val tracks = MediaTrackRepositoryImpl(db)
        val mediaId = MediaRepositoryImpl(db).insert(Media.create(1, "/a", "A"))
        val track =
            MediaTrack(-1, mediaId, 2, 100, null, "A", 3.0, 12, 1, 8.5, "https://anilist.co/anime/100", 0, 0, true)

        tracks.upsert(track)
        tracks.upsert(track.copy(lastEpisodeSeen = 4.0))

        tracks.getByMediaId(mediaId).single().let {
            it.lastEpisodeSeen shouldBe 4.0
            it.private shouldBe true
        }
        tracks.delete(mediaId, 2)
        tracks.getByMediaId(mediaId).shouldBeEmpty()
    }

    @Test
    fun `add-ons and repos keep the installed copy when added again`() = runTest {
        val db = inMemoryMediaDatabase()
        val addons = StremioAddonRepositoryImpl(db)
        val repos = MediaSourceRepoRepositoryImpl(db)
        val addon = StremioAddon("https://a.example/manifest.json", "{}", 1, true, 5)
        val repo = MediaSourceRepo("https://r.example/media.json", "R", "media", "key")

        addons.upsert(addon)
        addons.insertIfAbsent(addon.copy(manifestJson = "{\"changed\":1}", position = 0))
        repos.upsert(repo)
        repos.insertIfAbsent(repo.copy(name = "Other"))

        addons.getAll() shouldContainExactly listOf(addon)
        repos.getAll() shouldContainExactly listOf(repo)
        addons.delete(addon.transportUrl)
        repos.delete(repo.url)
        addons.getAll().shouldBeEmpty()
        repos.getAll().shouldBeEmpty()
    }

    @Test
    fun `mappings are kept per catalog item and source`() = runTest {
        val repository = MediaRepositoryImpl(inMemoryMediaDatabase())
        val mapping = MediaMapping("anilist", "21", 9, "/one-piece", 1)

        repository.upsertMapping(mapping)
        repository.upsertMapping(mapping.copy(url = "/one-piece-2", updatedAt = 2))

        repository.getMappings("anilist", "21") shouldContainExactly
            listOf(mapping.copy(url = "/one-piece-2", updatedAt = 2))
    }

    @Test
    fun `stremio source id is made like an extension's`() {
        MediaSources.STREMIO_ID shouldBe MediaSources.sourceId("stremio/all/1")
        (MediaSources.STREMIO_ID > 0) shouldBe true
    }
}
