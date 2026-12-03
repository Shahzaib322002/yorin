package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import io.kotest.matchers.shouldBe
import mihon.feature.media.core.EpisodeMapper
import mihon.feature.media.core.EpisodeMapping
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaTrack

class TrackingRulesTest {

    private val now = 1_800_000_000_000

    private fun track(status: AnimeStatus, seen: Double = 0.0, total: Long = 12, start: Long = 0, finish: Long = 0) =
        MediaTrack(
            id = 1, mediaId = 1, trackerId = 2, remoteId = 10, libraryId = null, title = "T",
            lastEpisodeSeen = seen, totalEpisodes = total, status = status.value, score = 0.0, remoteUrl = "",
            startDate = start, finishDate = finish, private = false,
        )

    @Test
    fun `first episode sets watching and the start date`() {
        val next = TrackingRules.onEpisodeWatched(track(AnimeStatus.PLAN_TO_WATCH), 1, now)!!
        next.status shouldBe AnimeStatus.WATCHING.value
        next.lastEpisodeSeen shouldBe 1.0
        next.startDate shouldBe now
    }

    @Test
    fun `only ever forward`() {
        TrackingRules.onEpisodeWatched(track(AnimeStatus.WATCHING, seen = 5.0), 5, now) shouldBe null
        TrackingRules.onEpisodeWatched(track(AnimeStatus.WATCHING, seen = 5.0), 3, now) shouldBe null
        TrackingRules.onEpisodeWatched(track(AnimeStatus.WATCHING, seen = 5.0, start = 7), 6, now)!!.startDate shouldBe
            7
    }

    @Test
    fun `last episode of a show with a known count completes it`() {
        val next = TrackingRules.onEpisodeWatched(track(AnimeStatus.WATCHING, seen = 11.0, start = 7), 12, now)!!
        next.status shouldBe AnimeStatus.COMPLETED.value
        next.finishDate shouldBe now
        // An airing show without a count stays Watching.
        TrackingRules.onEpisodeWatched(track(AnimeStatus.WATCHING, seen = 11.0, total = 0), 12, now)!!
            .status shouldBe AnimeStatus.WATCHING.value
    }

    @Test
    fun `watching after completed is a rewatch that completes again without new dates`() {
        val done = track(AnimeStatus.COMPLETED, seen = 12.0, start = 5, finish = 9)
        val rewatch = TrackingRules.onEpisodeWatched(done, 1, now)!!
        rewatch.status shouldBe AnimeStatus.REWATCHING.value
        rewatch.lastEpisodeSeen shouldBe 1.0
        TrackingRules.onEpisodeWatched(done, 12, now) shouldBe null
        val again = TrackingRules.onEpisodeWatched(rewatch.copy(lastEpisodeSeen = 11.0), 12, now)!!
        again.status shouldBe AnimeStatus.COMPLETED.value
        again.startDate shouldBe 5
        again.finishDate shouldBe 9
    }

    @Test
    fun `specials are never sent and absolute numbers map to the entry`() {
        TrackingRules.trackerEpisode(12.5, 1.0, null) shouldBe null
        TrackingRules.trackerEpisode(3.0, 0.0, null) shouldBe null
        TrackingRules.trackerEpisode(0.0, 1.0, null) shouldBe null
        TrackingRules.trackerEpisode(3.0, 1.0, null) shouldBe 3
        val mapper = EpisodeMapper(
            mappings = (1..12).map { EpisodeMapping("$it", it, it + 24, 3, it, false) } +
                EpisodeMapping("S1", null, null, 0, 1, true),
            episodeCount = 12,
        )
        TrackingRules.trackerEpisode(26.0, 3.0, mapper) shouldBe 2
        TrackingRules.trackerEpisode(40.0, 3.0, mapper) shouldBe null
    }

    @Test
    fun `catch up marks the unwatched episodes up to the tracker`() {
        fun ep(id: Long, number: Double, seen: Boolean) =
            MediaEpisode.create("/e$id", "").copy(id = id, episodeNumber = number, seasonNumber = 1.0, seen = seen)
        val episodes =
            listOf(ep(1, 1.0, true), ep(2, 2.0, false), ep(3, 3.0, false), ep(4, 3.5, false), ep(5, 4.0, false))
        TrackingRules.localProgress(episodes, null) shouldBe 1
        TrackingRules.catchUpEpisodes(episodes, 3, null).map { it.id } shouldBe listOf(2L, 3L)
        TrackingRules.catchUpEpisodes(episodes, 0, null) shouldBe emptyList()
    }

    private fun remote(progress: Int, updatedAt: Long, status: AnimeStatus = AnimeStatus.WATCHING) = AnimeListEntry(
        remoteId = 10, libraryId = 3, title = "T", status = status, progress = progress, totalEpisodes = 12,
        score = 0.0, startDate = 0, finishDate = 0, updatedAt = updatedAt, private = false, remoteUrl = "u",
    )

    @Test
    fun `two-way merge takes the tracker unless a newer local change is waiting`() {
        val local = track(AnimeStatus.WATCHING, seen = 4.0)
        TrackingRules.merge(local, remote(4, 100), pendingLocal = false, localUpdatedAt = 0) shouldBe
            TrackingRules.Merge.Same
        val taken = TrackingRules.merge(local, remote(7, 100), pendingLocal = false, localUpdatedAt = 500)
        (taken as TrackingRules.Merge.TakeRemote).track.lastEpisodeSeen shouldBe 7.0
        taken.track.libraryId shouldBe 3
        TrackingRules.merge(local, remote(7, 100), pendingLocal = true, localUpdatedAt = 500) shouldBe
            TrackingRules.Merge.PushLocal
        (
            TrackingRules.merge(local, remote(7, 900), pendingLocal = true, localUpdatedAt = 500) is
                TrackingRules.Merge.TakeRemote
            ) shouldBe true
    }

    @Test
    fun `sheet edits follow the same rules`() {
        val completed = TrackingRules.withStatus(track(AnimeStatus.WATCHING, seen = 3.0), AnimeStatus.COMPLETED, now)
        completed.lastEpisodeSeen shouldBe 12.0
        completed.finishDate shouldBe now
        TrackingRules.withProgress(track(AnimeStatus.PLAN_TO_WATCH), 2, now).status shouldBe AnimeStatus.WATCHING.value
        TrackingRules.withProgress(track(AnimeStatus.WATCHING, seen = 5.0), 4, now).lastEpisodeSeen shouldBe 4.0
    }

    @Test
    fun `scores convert between the personal and tracker scales`() {
        TrackingRules.personalScore(0.0) shouldBe null
        TrackingRules.personalScore(8.5) shouldBe 9
        TrackingRules.trackScore(7) shouldBe 7.0
        TrackingRules.trackScore(null) shouldBe 0.0
    }
}
