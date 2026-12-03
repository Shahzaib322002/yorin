package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.anime.ExternalIdTracker
import eu.kanade.tachiyomi.data.track.anime.SavedEntry
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaMapping
import shiori.domain.media.model.MediaSources
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository
import java.io.IOException

class TvTrackingManagerTest {

    private class FakeTrakt : ExternalIdTracker {
        override val trackerId = AnimeTrackers.TRAKT
        override val name = "Trakt"
        override var isLoggedIn = true
        override val kinds = setOf(MediaKind.TV, MediaKind.MOVIE)
        val remote = mutableMapOf<Long, AnimeListEntry>()
        val saved = mutableListOf<MediaTrack>()
        val scrobbles = mutableListOf<Triple<ScrobbleAction, Int, Float>>()
        var plays = 0
        var lookups = mutableListOf<Map<String, String>>()
        var failWith: Exception? = null

        override suspend fun search(query: String) = emptyList<AnimeSearchResult>()
        override suspend fun getEntry(remoteId: Long) = remote[remoteId]
        override suspend fun save(track: MediaTrack): SavedEntry {
            failWith?.let { throw it }
            saved += track
            return SavedEntry(null, 0)
        }
        override suspend fun delete(track: MediaTrack) = Unit
        override suspend fun lookup(kind: MediaKind, ids: Map<String, String>): AnimeSearchResult? {
            lookups += ids
            val url = if (kind == MediaKind.MOVIE) "https://trakt.tv/movies/7" else "https://trakt.tv/shows/1390"
            return if (ids["imdb"] != null) AnimeSearchResult(1390, "", emptyList(), null, 0, null, null, url) else null
        }
        override suspend fun scrobble(track: MediaTrack, action: ScrobbleAction, episode: Int, progress: Float) {
            scrobbles += Triple(action, episode, progress)
        }
        override suspend fun addPlay(track: MediaTrack) {
            plays++
        }
        override suspend fun removeLastPlay(track: MediaTrack) {
            plays--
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

    private class FakeMedia(val media: List<Media>) : MediaRepository {
        val externalIds = mutableListOf<MediaExternalId>()
        override suspend fun getById(id: Long) = media.firstOrNull { it.id == id }
        override suspend fun getByUrlAndSourceId(url: String, sourceId: Long) = null
        override suspend fun getFavorites() = media
        override fun getFavoritesAsFlow(): Flow<List<Media>> = emptyFlow()
        override suspend fun getWatchedNotInLibrary() = emptyList<Media>()
        override suspend fun insert(media: Media) = 0L
        override suspend fun update(media: Media) = Unit
        override suspend fun setParent(id: Long, parentId: Long?) = Unit
        override suspend fun delete(id: Long) = Unit
        override suspend fun getExternalIdsByMediaIds(mediaIds: List<Long>) =
            externalIds.filter { it.mediaId in mediaIds }.groupBy { it.mediaId }
        override suspend fun upsertExternalId(externalId: MediaExternalId) {
            externalIds += externalId
        }
        override suspend fun getMappings(provider: String, catalogId: String) = emptyList<MediaMapping>()
        override suspend fun upsertMapping(mapping: MediaMapping) = Unit
    }

    private class FakeEpisodes(var list: List<MediaEpisode>) : MediaEpisodeRepository {
        override suspend fun getByMediaId(mediaId: Long) = list.filter { it.mediaId == mediaId }
        override fun getByMediaIdAsFlow(mediaId: Long): Flow<List<MediaEpisode>> = emptyFlow()
        override suspend fun getByMediaIds(mediaIds: List<Long>) = emptyMap<Long, List<MediaEpisode>>()
        override suspend fun insert(episodes: List<MediaEpisode>) = emptyList<Long>()
        override suspend fun update(episode: MediaEpisode) = Unit
        override suspend fun updateProgress(id: Long, seen: Boolean, positionMs: Long, durationMs: Long) = Unit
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
        override fun wasPrompted(mediaId: Long) = false
        override fun setPrompted(mediaId: Long) = Unit
        override fun declinedCatchUp(mediaId: Long) = 0
        override fun setDeclinedCatchUp(mediaId: Long, progress: Int) = Unit
    }

    private val show = Media.create(MediaSources.STREMIO_ID, "series/tt0944947", "Game of Thrones")
        .copy(id = 10, kind = MediaKind.TV, favorite = true)
    private val movie = Media.create(MediaSources.STREMIO_ID, "movie/tt1375666", "Inception")
        .copy(id = 20, kind = MediaKind.MOVIE, favorite = true)
    private val anime = Media.create(1, "/frieren", "Frieren").copy(id = 30, kind = MediaKind.ANIME)
    private val trakt = FakeTrakt()
    private val tracks = FakeTracks()
    private val store = MemoryStore()
    private val settings = Settings()
    private val mediaRepo = FakeMedia(listOf(show, movie, anime))
    private val episodes = FakeEpisodes(
        listOf(
            MediaEpisode.create(
                "s1e1",
                "",
            ).copy(id = 1, mediaId = 10, episodeNumber = 1.0, seasonNumber = 1.0, seen = true),
            MediaEpisode.create("s1e2", "").copy(id = 2, mediaId = 10, episodeNumber = 2.0, seasonNumber = 1.0),
            MediaEpisode.create("m", "").copy(id = 3, mediaId = 20, episodeNumber = 1.0),
        ),
    )
    private val scheduled = mutableListOf<Long>()

    private fun manager(scope: CoroutineScope) = MediaTrackingManager(
        trackers = { listOf(trakt) },
        tracks = tracks,
        mediaRepository = mediaRepo,
        episodes = episodes,
        store = store,
        settings = settings,
        ids = { ResolvedIds(emptyMap(), null) },
        scores = object : PersonalScoreStore {
            override fun get(key: String): Int? = null
            override fun set(key: String, score: Int?) = Unit
        },
        scheduler = { scheduled += it },
        scope = scope,
        clock = { 1_000L },
        noticeMillis = Long.MAX_VALUE,
    )

    @Test
    fun `trakt follows movies and shows, not anime`() = runTest {
        val manager = manager(backgroundScope)
        manager.loggedIn(MediaKind.TV) shouldBe listOf(trakt)
        manager.loggedIn(MediaKind.ANIME) shouldBe emptyList()
        manager.firstPlayPrompt(show) shouldBe listOf(trakt)
        manager.firstPlayPrompt(anime) shouldBe emptyList()
    }

    @Test
    fun `auto-bind looks a show up by its IMDb id and sends local progress as a season code`() = runTest {
        val result = manager(backgroundScope).autoBind(show, trakt)
        (result is MediaTrackingManager.BindResult.Bound) shouldBe true
        trakt.lookups.single()["imdb"] shouldBe "tt0944947"
        val sent = trakt.saved.single()
        sent.lastEpisodeSeen shouldBe 1001.0
        sent.status shouldBe AnimeStatus.WATCHING.value
        sent.remoteUrl shouldBe "https://trakt.tv/shows/1390"
        mediaRepo.externalIds.any { it.provider == "trakt" && it.externalId == "1390" } shouldBe true
    }

    @Test
    fun `a watched episode moves the show forward with an S1E2 notice and Undo`() = runTest {
        val manager = manager(backgroundScope)
        manager.autoBind(show, trakt)
        manager.episodeWatched(show, 2.0, 1.0)
        tracks.rows[10L to AnimeTrackers.TRAKT]!!.lastEpisodeSeen shouldBe 1002.0
        val notice = manager.notice.value!!
        notice.kind shouldBe TrackingNotice.Kind.UPDATED
        notice.episode shouldBe 1002
        notice.mediaKind shouldBe MediaKind.TV
        manager.undo(notice)
        tracks.rows[10L to AnimeTrackers.TRAKT]!!.lastEpisodeSeen shouldBe 1001.0
        trakt.saved.last().lastEpisodeSeen shouldBe 1001.0
    }

    @Test
    fun `specials are never sent`() = runTest {
        val manager = manager(backgroundScope)
        manager.autoBind(show, trakt)
        val before = trakt.saved.size
        manager.episodeWatched(show, 1.0, 0.0)
        trakt.saved.size shouldBe before
    }

    @Test
    fun `a movie completes at the threshold and a rewatch adds a play with Undo`() = runTest {
        val manager = manager(backgroundScope)
        manager.autoBind(movie, trakt)
        tracks.rows[20L to AnimeTrackers.TRAKT]!!.totalEpisodes shouldBe 1
        manager.episodeWatched(movie, 1.0, -1.0)
        val track = tracks.rows[20L to AnimeTrackers.TRAKT]!!
        track.status shouldBe AnimeStatus.COMPLETED.value
        track.lastEpisodeSeen shouldBe 1.0
        val saves = trakt.saved.size
        manager.episodeWatched(movie, 1.0, -1.0)
        trakt.plays shouldBe 1
        trakt.saved.size shouldBe saves
        val notice = manager.notice.value!!
        notice.playAdded shouldBe true
        manager.undo(notice)
        trakt.plays shouldBe 0
    }

    @Test
    fun `scrobbles go out in Always mode only, and never in incognito`() = runTest {
        val manager = manager(backgroundScope)
        manager.autoBind(show, trakt)
        manager.scrobble(show, 2.0, 1.0, ScrobbleAction.START, 12f)
        trakt.scrobbles.single() shouldBe Triple(ScrobbleAction.START, 1002, 12f)
        settings.mode = TrackingUpdateMode.ASK
        manager.scrobble(show, 2.0, 1.0, ScrobbleAction.PAUSE, 20f)
        settings.mode = TrackingUpdateMode.ALWAYS
        settings.incognito = true
        manager.scrobble(show, 2.0, 1.0, ScrobbleAction.PAUSE, 20f)
        trakt.scrobbles.size shouldBe 1
    }

    @Test
    fun `offline changes wait in the retry queue and drain later`() = runTest {
        val manager = manager(backgroundScope)
        manager.autoBind(show, trakt)
        trakt.failWith = IOException("offline")
        manager.episodeWatched(show, 2.0, 1.0)
        manager.notice.value!!.kind shouldBe TrackingNotice.Kind.QUEUED
        store.items.single().trackerId shouldBe AnimeTrackers.TRAKT
        scheduled.isNotEmpty() shouldBe true
        trakt.failWith = null
        store.items = store.items.map { it.copy(nextAt = 0) }
        manager.drainQueue() shouldBe null
        trakt.saved.last().lastEpisodeSeen shouldBe 1002.0
        store.meta(10, AnimeTrackers.TRAKT)!!.state shouldBe SyncState.SYNCED
    }

    @Test
    fun `pull takes Trakt progress ahead of local and offers a catch-up in season codes`() = runTest {
        val manager = manager(backgroundScope)
        manager.autoBind(show, trakt)
        trakt.remote[1390] = AnimeListEntry(
            remoteId = 1390, libraryId = null, title = "GoT", status = AnimeStatus.WATCHING, progress = 1002,
            totalEpisodes = 0, score = AnimeListEntry.UNKNOWN.toDouble(), startDate = AnimeListEntry.UNKNOWN,
            finishDate = AnimeListEntry.UNKNOWN, updatedAt = 5_000, private = false,
            remoteUrl = "https://trakt.tv/shows/1390", statusDerived = true,
        )
        val catchUp = manager.pull(show, linkExisting = false)!!
        catchUp.kind shouldBe MediaKind.TV
        catchUp.remoteProgress shouldBe 1002
        catchUp.episodeIds shouldBe listOf(2L)
        tracks.rows[10L to AnimeTrackers.TRAKT]!!.startDate shouldBe 1_000L
    }
}
