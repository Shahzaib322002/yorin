package mihon.feature.media.ui.detail

import eu.kanade.tachiyomi.ui.player.PlayerMediaKind
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.runBlocking
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.model.MediaKind
import shiori.domain.media.repository.MediaEpisodeRepository

class MediaPlaybackTest {

    private class Progress(val id: Long, val seen: Boolean, val position: Long, val duration: Long)

    private class FakeEpisodes : MediaEpisodeRepository {
        val progress = mutableListOf<Progress>()
        val history = mutableListOf<Pair<Long, Long>>()
        override suspend fun getByMediaId(mediaId: Long) = emptyList<MediaEpisode>()
        override fun getByMediaIdAsFlow(mediaId: Long): Flow<List<MediaEpisode>> = emptyFlow()
        override suspend fun getByMediaIds(mediaIds: List<Long>) = emptyMap<Long, List<MediaEpisode>>()
        override suspend fun insert(episodes: List<MediaEpisode>) = emptyList<Long>()
        override suspend fun update(episode: MediaEpisode) = Unit
        override suspend fun updateProgress(id: Long, seen: Boolean, positionMs: Long, durationMs: Long) {
            progress += Progress(id, seen, positionMs, durationMs)
        }
        override suspend fun getHistoryByMediaIds(mediaIds: List<Long>) = emptyMap<Long, List<MediaHistory>>()
        override suspend fun upsertHistory(episodeId: Long, lastSeen: Long, watchDurationMs: Long) {
            history += episodeId to lastSeen
        }
    }

    private val media = Media.create(7, "/anime/frieren", "Frieren")
        .copy(id = 42, kind = MediaKind.ANIME, backgroundUrl = "bg")

    private fun episode(id: Long, number: Double, season: Double = 1.0, seen: Boolean = false, position: Long = 0) =
        MediaEpisode.create("/ep/$number", "Ep $number").copy(
            id = id,
            mediaId = 42,
            episodeNumber = number,
            seasonNumber = season,
            seen = seen,
            positionMs = position,
            durationMs = 1_440_000,
            filler = number == 3.0,
        )

    private val episodes = listOf(episode(13, 3.0), episode(11, 1.0, seen = true), episode(12, 2.0, position = 300_000))

    @Test
    fun `a downloaded episode plays its copy without asking the source, which becomes the fallback`() = runBlocking {
        var resolved = 0
        val saved = MediaStream("https://cdn.example/12.m3u8", label = "HD-1", downloadId = "media-episode-12")
        val online = MediaStream("https://cdn.example/fresh.m3u8", label = "HD-1")
        val addon = MediaStream("https://addon.example/12.mp4", label = "Add-on")
        val session = MediaPlayback.session(
            media = media,
            episodes = episodes,
            startEpisodeId = 12,
            repository = FakeEpisodes(),
            resolve = { _, _ ->
                resolved++
                listOf(online)
            },
            category = null,
            rememberedLabel = null,
            malId = null,
            incognito = false,
            downloaded = { id -> saved.takeIf { id == 12L } },
            fallback = { _, _ -> listOf(addon) },
        )
        val start = session.episodes.first { it.id == "12" }
        session.resolve(start) shouldBe listOf(saved)
        resolved shouldBe 0
        checkNotNull(session.fallback)(start) shouldBe listOf(online, addon)

        val other = session.episodes.first { it.id == "13" }
        session.resolve(other) shouldBe listOf(online)
        // Not downloaded: the source's streams were already tried, only the add-ons are new.
        checkNotNull(session.fallback)(other) shouldBe listOf(addon)
    }

    @Test
    fun `a failing source still leaves the add-on fallback`() = runBlocking {
        val addon = MediaStream("https://addon.example/12.mp4", label = "Add-on")
        val session = MediaPlayback.session(
            media = media,
            episodes = episodes,
            startEpisodeId = 12,
            repository = FakeEpisodes(),
            resolve = { _, _ -> throw java.io.IOException("offline") },
            category = null,
            rememberedLabel = null,
            malId = null,
            incognito = false,
            downloaded = { MediaStream("https://cdn.example/12.m3u8", downloadId = "d") },
            fallback = { _, _ -> listOf(addon) },
        )
        checkNotNull(session.fallback)(session.episodes.first { it.id == "12" }) shouldBe listOf(addon)
    }

    @Test
    fun `episodes map to the player in watching order and start where the user left off`() {
        val repo = FakeEpisodes()
        val session = MediaPlayback.session(
            media = media,
            episodes = episodes,
            startEpisodeId = null,
            repository = repo,
            resolve = { _, _ -> emptyList() },
            category = "dub",
            rememberedLabel = "",
            malId = 52991,
            incognito = false,
        )
        session.mediaId shouldBe "42"
        session.title shouldBe "Frieren"
        session.kind shouldBe PlayerMediaKind.ANIME
        session.episodes.map { it.id } shouldBe listOf("11", "12", "13")
        session.startEpisodeId shouldBe "12"
        session.preferredKind shouldBe StreamKind.DUB
        session.rememberedLabel shouldBe null
        session.malId shouldBe 52991
        val third = session.episodes.last()
        third.number shouldBe 3.0
        third.season shouldBe 1
        third.filler shouldBe true
        third.still shouldBe null
        session.backdropUrl shouldBe "bg"
        session.episodes[1].positionMs shouldBe 300_000
    }

    @Test
    fun `a requested episode wins over resume`() {
        val session = MediaPlayback.session(media, episodes, 13, FakeEpisodes(), { _, _ ->
            emptyList()
        }, null, null, null, false)
        session.startEpisodeId shouldBe "13"
        session.preferredKind shouldBe null
    }

    @Test
    fun `hooks write progress, watched and history to the media database`() = runBlocking<Unit> {
        val repo = FakeEpisodes()
        val session = MediaPlayback.session(
            media, episodes, null, repo, { _, _ -> emptyList() }, null, null, null, false, now = { 1234L },
        )
        val ep = session.episodes[1]
        session.onHistory(ep)
        session.onProgress(ep, 1_000_000, 1_440_000)
        session.onWatched(ep)
        session.onProgress(ep, 1_400_000, 1_440_000)

        repo.history shouldBe listOf(12L to 1234L)
        repo.progress.map { listOf(it.id, it.seen, it.position) } shouldBe listOf(
            listOf(12L, false, 1_000_000L),
            listOf(12L, true, 1_000_000L),
            // Writes after the watched threshold keep the episode watched.
            listOf(12L, true, 1_400_000L),
        )
    }

    @Test
    fun `resolve passes the episode url and category, a picked stream goes first once`() = runBlocking<Unit> {
        val calls = mutableListOf<Pair<String, String?>>()
        val a = MediaStream("https://a/1.m3u8", label = "A")
        val b = MediaStream("https://b/1.m3u8", label = "B")
        val session = MediaPlayback.session(
            media = media,
            episodes = episodes,
            startEpisodeId = 12,
            repository = FakeEpisodes(),
            resolve = { url, category ->
                calls += url to category
                listOf(a, b)
            },
            category = "sub",
            rememberedLabel = "A",
            malId = null,
            incognito = true,
            chosen = b,
        )
        session.incognito shouldBe true
        session.resolve(session.startEpisode) shouldBe listOf(b, a)
        session.resolve(session.startEpisode) shouldBe listOf(a, b)
        calls shouldBe listOf("/ep/2.0" to "sub", "/ep/2.0" to "sub")
    }

    @Test
    fun `kinds and categories map to the player's`() {
        MediaPlayback.playerKind(MediaKind.MOVIE) shouldBe PlayerMediaKind.MOVIE
        MediaPlayback.playerKind(MediaKind.TV) shouldBe PlayerMediaKind.TV
        MediaPlayback.streamKind("sub") shouldBe StreamKind.SUB
        MediaPlayback.streamKind("") shouldBe null
    }
}
