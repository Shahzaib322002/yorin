package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerApi
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerAuthException
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.anime.SavedEntry
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaMapping
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository
import java.io.IOException

class MediaTrackingManagerTest {

    private class FakeApi(override val trackerId: Long, override val name: String) : AnimeTrackerApi {
        override var isLoggedIn = true
        val remote = mutableMapOf<Long, AnimeListEntry>()
        val saved = mutableListOf<MediaTrack>()
        var failWith: Exception? = null

        override suspend fun search(query: String) = listOf(
            AnimeSearchResult(500, "Found", emptyList(), null, 24, 2024, "TV", "url"),
        )

        override suspend fun getEntry(remoteId: Long) = remote[remoteId]

        override suspend fun save(track: MediaTrack): SavedEntry {
            failWith?.let { throw it }
            saved += track
            return SavedEntry(libraryId = 900, updatedAt = 0)
        }

        override suspend fun delete(track: MediaTrack) {
            remote.remove(track.remoteId)
        }
    }

    private class FakeTracks : MediaTrackRepository {
        val rows = mutableMapOf<Pair<Long, Long>, MediaTrack>()
        override suspend fun getByMediaId(mediaId: Long) = rows.values.filter { it.mediaId == mediaId }
        override suspend fun getByMediaIds(mediaIds: List<Long>) =
            rows.values.filter { it.mediaId in mediaIds }.groupBy { it.mediaId }
        override suspend fun upsert(track: MediaTrack) {
            rows[track.mediaId to track.trackerId] = track
        }
        override suspend fun delete(mediaId: Long, trackerId: Long) {
            rows.remove(mediaId to trackerId)
        }
    }

    private class FakeMedia(val favorites: List<Media>) : MediaRepository {
        val externalIds = mutableListOf<MediaExternalId>()
        override suspend fun getById(id: Long) = favorites.firstOrNull { it.id == id }
        override suspend fun getByUrlAndSourceId(url: String, sourceId: Long) = null
        override suspend fun getFavorites() = favorites
        override fun getFavoritesAsFlow(): Flow<List<Media>> = emptyFlow()
        override suspend fun getWatchedNotInLibrary() = emptyList<Media>()
        override suspend fun insert(media: Media) = 0L
        override suspend fun update(media: Media) = Unit
        override suspend fun setParent(id: Long, parentId: Long?) = Unit
        override suspend fun delete(id: Long) = Unit
        override suspend fun getExternalIdsByMediaIds(mediaIds: List<Long>) = emptyMap<Long, List<MediaExternalId>>()
        override suspend fun upsertExternalId(externalId: MediaExternalId) {
            externalIds += externalId
        }
        override suspend fun getMappings(provider: String, catalogId: String) = emptyList<MediaMapping>()
        override suspend fun upsertMapping(mapping: MediaMapping) = Unit
    }

    private class FakeEpisodes(var list: List<MediaEpisode>) : MediaEpisodeRepository {
        override suspend fun getByMediaId(mediaId: Long) = list
        override fun getByMediaIdAsFlow(mediaId: Long): Flow<List<MediaEpisode>> = emptyFlow()
        override suspend fun getByMediaIds(mediaIds: List<Long>) = emptyMap<Long, List<MediaEpisode>>()
        override suspend fun insert(episodes: List<MediaEpisode>) = emptyList<Long>()
        override suspend fun update(episode: MediaEpisode) = Unit
        override suspend fun updateProgress(id: Long, seen: Boolean, positionMs: Long, durationMs: Long) {
            list = list.map { if (it.id == id) it.copy(seen = seen) else it }
        }
        override suspend fun getHistoryByMediaIds(mediaIds: List<Long>) = emptyMap<Long, List<MediaHistory>>()
        override suspend fun upsertHistory(episodeId: Long, lastSeen: Long, watchDurationMs: Long) = Unit
    }

    private class MemoryStore : TrackSyncStore {
        val meta = mutableMapOf<String, SyncMeta>()
        var items = listOf<RetryItem>()
        override fun meta(mediaId: Long, trackerId: Long) = meta[TrackSyncStore.key(mediaId, trackerId)]
        override fun allMeta() = meta.toMap()
        override fun setMeta(mediaId: Long, trackerId: Long, meta: SyncMeta?) {
            val key = TrackSyncStore.key(mediaId, trackerId)
            if (meta == null) this.meta.remove(key) else this.meta[key] = meta
        }
        override fun queue() = items
        override fun setQueue(items: List<RetryItem>) {
            this.items = items
        }
    }

    private class Settings : TrackingSettings {
        override var mode = TrackingUpdateMode.ALWAYS
        override var incognito = false
        val prompted = mutableSetOf<Long>()
        var declined = 0
        override fun wasPrompted(mediaId: Long) = mediaId in prompted
        override fun setPrompted(mediaId: Long) {
            prompted += mediaId
        }
        override fun declinedCatchUp(mediaId: Long) = declined
        override fun setDeclinedCatchUp(mediaId: Long, progress: Int) {
            declined = progress
        }
    }

    private val media = Media.create(7, "/frieren", "Frieren").copy(id = 42, favorite = true)
    private val anilist = FakeApi(2, "AniList")
    private val mal = FakeApi(1, "MyAnimeList")
    private val trakt = FakeApi(AnimeTrackers.TRAKT, "Trakt")
    private val movie = Media.create(9, "/dune", "Dune").copy(id = 43, favorite = true, kind = MediaKind.MOVIE)
    private val tracks = FakeTracks()
    private val store = MemoryStore()
    private val settings = Settings()
    private val scores = mutableMapOf<String, Int>()
    private val scheduled = mutableListOf<Long>()
    private var ids = ResolvedIds(mapOf(2L to 154587L, 1L to 52991L), null)
    private var now = 1_000_000L
    private val episodes = FakeEpisodes(
        (1..6).map {
            MediaEpisode.create("/e$it", "").copy(id = it.toLong(), mediaId = 42, episodeNumber = it.toDouble())
        },
    )

    private fun manager(scope: CoroutineScope) = MediaTrackingManager(
        trackers = { listOf(anilist, mal, trakt) },
        tracks = tracks,
        mediaRepository = FakeMedia(listOf(media, movie)),
        episodes = episodes,
        store = store,
        settings = settings,
        ids = { ids },
        scores = object : PersonalScoreStore {
            override fun get(key: String) = scores[key]
            override fun set(key: String, score: Int?) {
                if (score == null) scores.remove(key) else scores[key] = score
            }
        },
        scheduler = { scheduled += it },
        scope = scope,
        clock = { now },
        noticeMillis = Long.MAX_VALUE,
    )

    private fun entry(progress: Int, updatedAt: Long = 0, score: Double = 0.0) = AnimeListEntry(
        remoteId = 154587, libraryId = 11, title = "Sousou no Frieren", status = AnimeStatus.WATCHING,
        progress = progress, totalEpisodes = 28, score = score, startDate = 5, finishDate = 0,
        updatedAt = updatedAt, private = false, remoteUrl = "https://anilist.co/anime/154587",
    )

    private fun TestScope.bound(progress: Double = 0.0): MediaTrackingManager {
        val manager = manager(backgroundScope)
        tracks.rows[42L to 2L] = MediaTrack(
            id = 1, mediaId = 42, trackerId = 2, remoteId = 154587, libraryId = 11, title = "Frieren",
            lastEpisodeSeen = progress, totalEpisodes = 28, status = AnimeStatus.WATCHING.value, score = 0.0,
            remoteUrl = "", startDate = 5, finishDate = 0, private = false,
        )
        store.setMeta(42, 2, SyncMeta(SyncState.SYNCED, 0))
        return manager
    }

    @Test
    fun `auto-bind adopts an entry already on the list`() = runTest {
        anilist.remote[154587] = entry(progress = 3, score = 8.0)
        val result = manager(backgroundScope).autoBind(media, anilist)
        (result as MediaTrackingManager.BindResult.Bound).track.lastEpisodeSeen shouldBe 3.0
        anilist.saved shouldBe emptyList()
        scores[MediaTrackKeys.scoreKey(media)] shouldBe 8
        store.meta(42, 2)!!.state shouldBe SyncState.SYNCED
    }

    @Test
    fun `auto-bind adds a new entry with local progress`() = runTest {
        episodes.list = episodes.list.map { if (it.id <= 2) it.copy(seen = true) else it }
        scores[MediaTrackKeys.scoreKey(media)] = 7
        manager(backgroundScope).autoBind(media, anilist)
        val sent = anilist.saved.single()
        sent.lastEpisodeSeen shouldBe 2.0
        sent.status shouldBe AnimeStatus.WATCHING.value
        sent.score shouldBe 7.0
        tracks.rows[42L to 2L]!!.libraryId shouldBe 900
    }

    @Test
    fun `without an id the user searches`() = runTest {
        ids = ResolvedIds(emptyMap(), null)
        manager(backgroundScope).autoBind(media, anilist) shouldBe MediaTrackingManager.BindResult.NeedsSearch
    }

    @Test
    fun `a watched episode updates the tracker and Undo restores it`() = runTest {
        val manager = bound(progress = 4.0)
        manager.episodeWatched(media, 5.0, -1.0)
        anilist.saved.last().lastEpisodeSeen shouldBe 5.0
        val notice = manager.notice.value!!
        notice.kind shouldBe TrackingNotice.Kind.UPDATED
        notice.trackerNames shouldBe listOf("AniList")
        notice.episode shouldBe 5
        manager.undo(notice)
        tracks.rows[42L to 2L]!!.lastEpisodeSeen shouldBe 4.0
        anilist.saved.last().lastEpisodeSeen shouldBe 4.0
        manager.notice.value shouldBe null
    }

    @Test
    fun `several trackers merge into one notice`() = runTest {
        val manager = bound(progress = 4.0)
        tracks.rows[42L to 1L] = tracks.rows[42L to 2L]!!.copy(trackerId = 1, remoteId = 52991)
        manager.episodeWatched(media, 5.0, -1.0)
        manager.notice.value!!.trackerNames.toSet() shouldBe setOf("AniList", "MyAnimeList")
    }

    @Test
    fun `offline changes wait in the queue and go out later`() = runTest {
        val manager = bound(progress = 4.0)
        anilist.failWith = IOException("offline")
        manager.episodeWatched(media, 5.0, -1.0)
        manager.notice.value!!.kind shouldBe TrackingNotice.Kind.QUEUED
        store.meta(42, 2)!!.state shouldBe SyncState.QUEUED
        store.items.single().trackerId shouldBe 2
        scheduled.single() shouldBe now + TrackingRetryQueue.backoff(0)

        anilist.failWith = null
        manager.drainQueue() shouldBe 1_030_000L // not due yet
        now += 60_000
        manager.drainQueue() shouldBe null
        store.meta(42, 2)!!.state shouldBe SyncState.SYNCED
        anilist.saved.last().lastEpisodeSeen shouldBe 5.0
    }

    @Test
    fun `a refused login fails at once and asks to log in again`() = runTest {
        val manager = bound(progress = 4.0)
        anilist.failWith = AnimeTrackerAuthException("expired")
        manager.episodeWatched(media, 5.0, -1.0)
        manager.notice.value!!.kind shouldBe TrackingNotice.Kind.AUTH
        store.meta(42, 2)!!.authError shouldBe true
        store.items shouldBe emptyList()
        manager.badges(listOf(media))[42]!!.failed shouldBe true
    }

    @Test
    fun `specials, incognito and Never send nothing and Ask waits for Update`() = runTest {
        val manager = bound(progress = 4.0)
        manager.episodeWatched(media, 5.5, -1.0)
        settings.incognito = true
        manager.episodeWatched(media, 5.0, -1.0)
        settings.incognito = false
        settings.mode = TrackingUpdateMode.NEVER
        manager.episodeWatched(media, 5.0, -1.0)
        anilist.saved shouldBe emptyList()

        settings.mode = TrackingUpdateMode.ASK
        manager.episodeWatched(media, 5.0, -1.0)
        anilist.saved shouldBe emptyList()
        val ask = manager.notice.value!!
        ask.kind shouldBe TrackingNotice.Kind.ASK
        manager.act(ask)
        anilist.saved.single().lastEpisodeSeen shouldBe 5.0
    }

    @Test
    fun `pull takes a newer remote entry and offers to catch up`() = runTest {
        val manager = bound(progress = 2.0)
        episodes.list = episodes.list.map { if (it.id <= 2) it.copy(seen = true) else it }
        anilist.remote[154587] = entry(progress = 4, updatedAt = 50, score = 9.0)
        val catchUp = manager.pull(media, linkExisting = true)!!
        tracks.rows[42L to 2L]!!.lastEpisodeSeen shouldBe 4.0
        scores[MediaTrackKeys.scoreKey(media)] shouldBe 9
        catchUp.remoteProgress shouldBe 4
        catchUp.episodeIds shouldBe listOf(3L, 4L)
        manager.applyCatchUp(catchUp)
        episodes.list.filter { it.seen }.map { it.id } shouldBe listOf(1L, 2L, 3L, 4L)
    }

    @Test
    fun `pull sends a newer local change instead`() = runTest {
        val manager = bound(progress = 6.0)
        store.setMeta(42, 2, SyncMeta(SyncState.QUEUED, localUpdatedAt = 900))
        anilist.remote[154587] = entry(progress = 4, updatedAt = 100)
        manager.pull(media, linkExisting = false)
        anilist.saved.single().lastEpisodeSeen shouldBe 6.0
        tracks.rows[42L to 2L]!!.lastEpisodeSeen shouldBe 6.0
    }

    @Test
    fun `pull links entries already on a list and a declined catch-up stays quiet`() = runTest {
        val manager = manager(backgroundScope)
        mal.remote[52991] = entry(progress = 3).copy(remoteId = 52991)
        val catchUp = manager.pull(media, linkExisting = true)!!
        tracks.rows[42L to 1L]!!.lastEpisodeSeen shouldBe 3.0
        manager.declineCatchUp(catchUp)
        manager.pull(media, linkExisting = true) shouldBe null
    }

    @Test
    fun `the personal score goes to every tracker`() = runTest {
        val manager = bound()
        manager.setScore(media, 8)
        scores[MediaTrackKeys.scoreKey(media)] shouldBe 8
        anilist.saved.single().score shouldBe 8.0
    }

    @Test
    fun `the first play asks once, only with nothing bound`() = runTest {
        val manager = manager(backgroundScope)
        manager.firstPlayPrompt(media).map { it.name } shouldBe listOf("AniList", "MyAnimeList")
        manager.markPrompted(42)
        manager.firstPlayPrompt(media) shouldBe emptyList()
    }

    @Test
    fun `logged-in trackers follow the entry's kind`() = runTest {
        val manager = manager(backgroundScope)
        manager.loggedIn(MediaKind.ANIME).map { it.trackerId } shouldBe listOf(2L, 1L)
        manager.loggedIn(MediaKind.MOVIE).map { it.trackerId } shouldBe listOf(AnimeTrackers.TRAKT)
        manager.loggedIn(MediaKind.TV).map { it.trackerId } shouldBe listOf(AnimeTrackers.TRAKT)
    }

    @Test
    fun `a movie can't be bound to AniList`() = runTest {
        val result = manager(backgroundScope).autoBind(movie, anilist)
        (result as MediaTrackingManager.BindResult.Failed).error.shouldBeInstanceOf<WrongKindException>()
        tracks.rows shouldBe emptyMap()
        anilist.saved shouldBe emptyList()
    }

    @Test
    fun `rows and badges leave out trackers of another kind`() = runTest {
        val manager = bound()
        tracks.rows[43L to 2L] = tracks.rows[42L to 2L]!!.copy(id = 2, mediaId = 43)
        tracks.rows[42L to AnimeTrackers.TRAKT] = tracks.rows[42L to 2L]!!.copy(id = 3, trackerId = AnimeTrackers.TRAKT)
        manager.rows(42).map { it.track.trackerId } shouldBe listOf(2L)
        manager.rows(43) shouldBe emptyList()
        manager.badges(listOf(media, movie)).keys shouldBe setOf(42L)
        manager.firstPlayPrompt(movie).map { it.trackerId } shouldBe listOf(AnimeTrackers.TRAKT)
    }
}
