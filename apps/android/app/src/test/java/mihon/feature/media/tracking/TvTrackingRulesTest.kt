package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import io.kotest.matchers.shouldBe
import mihon.feature.media.tracking.importer.TvImportMatcher
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.model.MediaTrack

class TvTrackingRulesTest {

    private fun track(progress: Double, status: AnimeStatus, total: Long = 0, score: Double = 0.0) = MediaTrack(
        id = 1, mediaId = 1, trackerId = 7701, remoteId = 1390, libraryId = null, title = "Show",
        lastEpisodeSeen = progress, totalEpisodes = total, status = status.value, score = score,
        remoteUrl = "https://trakt.tv/shows/1390", startDate = 5, finishDate = 0, private = false,
    )

    private fun remote(progress: Int, status: AnimeStatus, updatedAt: Long = 0) = AnimeListEntry(
        remoteId = 1390, libraryId = null, title = "Show", status = status, progress = progress, totalEpisodes = 0,
        score = AnimeListEntry.UNKNOWN.toDouble(), startDate = AnimeListEntry.UNKNOWN,
        finishDate = AnimeListEntry.UNKNOWN, updatedAt = updatedAt, private = false, remoteUrl = "",
        statusDerived = true,
    )

    @Test
    fun `episode codes encode season and episode`() {
        TvEpisodeCode.encode(2, 5) shouldBe 2005
        TvEpisodeCode.season(2005) shouldBe 2
        TvEpisodeCode.episode(2005) shouldBe 5
        TvEpisodeCode.label(1005) shouldBe "S1E5"
        TvEpisodeCode.label(0) shouldBe null
        TvEpisodeCode.of(MediaKind.TV, 5.0, 0.0) shouldBe null
        TvEpisodeCode.of(MediaKind.TV, 5.5, 1.0) shouldBe null
        TvEpisodeCode.of(MediaKind.TV, 5.0, -1.0) shouldBe 1005
        TvEpisodeCode.of(MediaKind.MOVIE, 1.0, -1.0) shouldBe 1
        TrackingRules.trackerEpisode(MediaKind.TV, 3.0, 2.0, null) shouldBe 2003
        TrackingRules.trackerEpisode(MediaKind.ANIME, 3.0, 2.0, null) shouldBe 3
    }

    @Test
    fun `first episode sets watching and the last of an ended show completes`() {
        val now = 99L
        val first = TrackingRules.onEpisodeWatched(track(0.0, AnimeStatus.PLAN_TO_WATCH, total = 2010), 1001, now)!!
        first.status shouldBe AnimeStatus.WATCHING.value
        first.lastEpisodeSeen shouldBe 1001.0
        val last = TrackingRules.onEpisodeWatched(track(2009.0, AnimeStatus.WATCHING, total = 2010), 2010, now)!!
        last.status shouldBe AnimeStatus.COMPLETED.value
        last.finishDate shouldBe now
        // Airing show (total 0): never completes; earlier episodes never move it back.
        TrackingRules.onEpisodeWatched(track(2003.0, AnimeStatus.WATCHING), 1010, now) shouldBe null
        TrackingRules.onEpisodeWatched(track(2003.0, AnimeStatus.WATCHING), 2004, now)!!.status shouldBe
            AnimeStatus.WATCHING.value
    }

    @Test
    fun `movies complete once and a rewatch is a play, not a status change`() {
        val planned = track(0.0, AnimeStatus.PLAN_TO_WATCH).copy(remoteUrl = "https://trakt.tv/movies/7")
        val watched = TvTrackingRules.movieWatched(planned, 50)!!
        watched.status shouldBe AnimeStatus.COMPLETED.value
        watched.lastEpisodeSeen shouldBe 1.0
        watched.totalEpisodes shouldBe 1
        watched.finishDate shouldBe 50
        TvTrackingRules.isMovieRewatch(watched) shouldBe true
        TvTrackingRules.movieWatched(watched, 60) shouldBe null
    }

    @Test
    fun `history diff adds forward and removes only what a backward move undoes`() {
        val aired = listOf(1001, 1002, 1003, 2001, 2002)
        val forward = TvTrackingRules.historyDiff(aired, setOf(1001), previous = 1001, target = 2001)
        forward.add shouldBe listOf(1002, 1003, 2001)
        forward.remove shouldBe emptyList()
        val undo = TvTrackingRules.historyDiff(aired, setOf(1001, 1002, 1003), previous = 1003, target = 1002)
        undo.add shouldBe emptyList()
        undo.remove shouldBe listOf(1003)
        // Plays made elsewhere beyond what was synced stay.
        val ahead = TvTrackingRules.historyDiff(aired, setOf(1001, 1002, 1003, 2001), previous = null, target = 1002)
        ahead.isEmpty shouldBe true
        TvTrackingRules.bySeason(listOf(2001, 1002, 1001)) shouldBe mapOf(1 to listOf(1, 2), 2 to listOf(1))
    }

    @Test
    fun `remote unknown score and dates keep the local ones`() {
        val local = track(1002.0, AnimeStatus.WATCHING, score = 8.0)
        val merged = TrackingRules.fromRemote(local, remote(1003, AnimeStatus.WATCHING))
        merged.score shouldBe 8.0
        merged.startDate shouldBe 5
        merged.lastEpisodeSeen shouldBe 1003.0
    }

    @Test
    fun `history-derived status keeps a local on hold or dropped`() {
        val dropped = track(1002.0, AnimeStatus.DROPPED)
        TrackingRules.fromRemote(dropped, remote(1002, AnimeStatus.WATCHING)).status shouldBe AnimeStatus.DROPPED.value
        TrackingRules.fromRemote(dropped, remote(1010, AnimeStatus.COMPLETED)).status shouldBe
            AnimeStatus.COMPLETED.value
        val rewatch = track(1001.0, AnimeStatus.REWATCHING)
        TrackingRules.fromRemote(rewatch, remote(1010, AnimeStatus.COMPLETED)).status shouldBe
            AnimeStatus.REWATCHING.value
    }

    @Test
    fun `a history tracker ahead of an unsent older change wins, so plays are never removed`() {
        val local = track(1002.0, AnimeStatus.WATCHING)
        val merge = TrackingRules.merge(local, remote(1005, AnimeStatus.WATCHING, updatedAt = 1), true, 100)
        (merge is TrackingRules.Merge.TakeRemote) shouldBe true
        val behind = TrackingRules.merge(local, remote(1001, AnimeStatus.WATCHING, updatedAt = 1), true, 100)
        behind shouldBe TrackingRules.Merge.PushLocal
    }

    @Test
    fun `local progress and catch-up use season codes for TV`() {
        val episodes = listOf(
            MediaEpisode.create("a", "").copy(id = 1, episodeNumber = 1.0, seasonNumber = 1.0, seen = true),
            MediaEpisode.create("b", "").copy(id = 2, episodeNumber = 2.0, seasonNumber = 1.0),
            MediaEpisode.create("c", "").copy(id = 3, episodeNumber = 1.0, seasonNumber = 2.0),
            MediaEpisode.create("s", "").copy(id = 4, episodeNumber = 1.0, seasonNumber = 0.0),
        )
        TrackingRules.localProgress(episodes, null, MediaKind.TV) shouldBe 1001
        TrackingRules.catchUpEpisodes(episodes, 2001, null, MediaKind.TV).map { it.id } shouldBe listOf(2L, 3L)
    }

    @Test
    fun `scrobble policy starts, pauses, stops at the threshold and once`() {
        val policy = ScrobblePolicy(minGapMs = 1_000)
        policy.onPlay("e1", 10f, 0).map { it.action } shouldBe listOf(ScrobbleAction.START)
        policy.onPlay("e1", 10f, 500) shouldBe emptyList()
        policy.onPause("e1", 40f, 5_000).single().action shouldBe ScrobbleAction.PAUSE
        policy.onPlay("e1", 40f, 6_000).single().action shouldBe ScrobbleAction.START
        val stop = policy.onWatched("e1", 76f, 9_000).single()
        stop.action shouldBe ScrobbleAction.STOP
        stop.progress shouldBe 80f
        policy.onPause("e1", 95f, 20_000) shouldBe emptyList()
        policy.onClose(99f, 30_000) shouldBe emptyList()
    }

    @Test
    fun `scrobble policy stops the previous episode below the watched mark on switch and close`() {
        val policy = ScrobblePolicy(minGapMs = 0)
        policy.onPlay("e1", 30f, 0)
        val switch = policy.onPlay("e2", 0f, 10)
        switch.map { it.action to it.episodeId } shouldBe
            listOf(ScrobbleAction.STOP to "e1", ScrobbleAction.START to "e2")
        (switch.first().progress < 80f) shouldBe true
        val close = policy.onClose(85f, 20).single()
        close.action shouldBe ScrobbleAction.STOP
        close.progress shouldBe 79f
        ScrobblePolicy.percent(30_000, 60_000) shouldBe 50f
        ScrobblePolicy.percent(1, 0) shouldBe 0f
    }

    @Test
    fun `import matching keys Stremio items by IMDb id`() {
        TvImportMatcher.stremioUrl(MediaKind.TV, "tt0944947") shouldBe "series/tt0944947"
        TvImportMatcher.stremioUrl(MediaKind.MOVIE, "tt1375666") shouldBe "movie/tt1375666"
        TvImportMatcher.stremioUrl(MediaKind.TV, "12345") shouldBe null
        TvImportMatcher.stremioUrl(MediaKind.ANIME, "tt0944947") shouldBe null
        val entry = remote(0, AnimeStatus.PLAN_TO_WATCH).copy(
            title = "Game of Thrones",
            kind = MediaKind.TV,
            year = 2011,
            externalIds = mapOf("trakt" to "1390", "tvdb" to "121361", "tmdb" to ""),
        )
        val ids = TvImportMatcher.externalIds(entry, "tt0944947")
        ids shouldBe
            mapOf("trakt" to "1390", "tvdb" to "121361", "imdb" to "tt0944947", "stremio:series" to "tt0944947")
        val media = TvImportMatcher.media(entry, "series/tt0944947", "tt0944947", 7)
        media.sourceId shouldBe MediaSources.STREMIO_ID
        media.kind shouldBe MediaKind.TV
        media.favorite shouldBe true
        media.year shouldBe 2011
        media.thumbnailUrl shouldBe "https://images.metahub.space/poster/medium/tt0944947/img"
    }
}
