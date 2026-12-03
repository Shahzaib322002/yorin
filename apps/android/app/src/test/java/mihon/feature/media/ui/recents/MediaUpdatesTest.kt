package mihon.feature.media.ui.recents

import io.kotest.matchers.shouldBe
import kotlinx.datetime.LocalDateTime
import kotlinx.datetime.TimeZone
import kotlinx.datetime.toInstant
import mihon.feature.media.core.NextAiring
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode

class MediaUpdatesTest {

    private val zone = TimeZone.UTC
    private fun at(day: Int, hour: Int = 12) =
        LocalDateTime(2026, 11, day, hour, 0).toInstant(zone).toEpochMilliseconds()

    private val show = Media.create(1, "/show", "Show").copy(id = 1, favorite = true)

    private fun episode(id: Long, fetched: Long, seen: Boolean = false) =
        MediaEpisode.create("/ep/$id", "Episode $id").copy(
            id = id,
            mediaId = 1,
            episodeNumber = id.toDouble(),
            dateFetch = fetched,
            seen = seen,
        )

    @Test
    fun `the first sync never counts as new`() {
        val first = listOf(episode(1, at(1)), episode(2, at(1)))
        MediaUpdates.newlyFetched(first) shouldBe emptyList()
        MediaUpdates.newInserts(emptyList(), first) shouldBe emptyList()
        val later = episode(3, at(20))
        MediaUpdates.newInserts(first, listOf(later)) shouldBe listOf(later)
        MediaUpdates.newlyFetched(first + later) shouldBe listOf(later)
    }

    @Test
    fun `badges count unwatched episodes found after the last watch`() {
        val episodes = listOf(
            episode(1, at(1), seen = true),
            episode(2, at(10)),
            episode(3, at(20)),
            episode(4, at(21), seen = true),
        )
        MediaUpdates.newEpisodeCount(episodes, lastWatchedMs = at(15)) shouldBe 1
        MediaUpdates.newEpisodeCount(episodes, lastWatchedMs = 0) shouldBe 2
        MediaUpdates.newEpisodeCount(emptyList(), 0) shouldBe 0
    }

    @Test
    fun `updates group into today, yesterday and this week, newest first`() {
        val now = at(29, 18)
        MediaUpdates.bucket(at(29, 1), now, zone) shouldBe UpdateBucket.TODAY
        MediaUpdates.bucket(at(28, 23), now, zone) shouldBe UpdateBucket.YESTERDAY
        MediaUpdates.bucket(at(23), now, zone) shouldBe UpdateBucket.THIS_WEEK
        MediaUpdates.bucket(at(22), now, zone) shouldBe null

        val episodes = listOf(episode(1, at(1)), episode(2, at(27)), episode(3, at(29, 2)), episode(4, at(29, 9)))
        val groups = MediaUpdates.grouped(listOf(show), mapOf(1L to episodes), now, zone)
        groups.map { it.first } shouldBe listOf(UpdateBucket.TODAY, UpdateBucket.THIS_WEEK)
        groups.first().second.map { it.episode.id } shouldBe listOf(4L, 3L)
    }

    @Test
    fun `upcoming keeps future episodes of known titles, soonest first`() {
        val other = show.copy(id = 2, title = "Other")
        val now = at(29)
        val upcoming = MediaUpdates.upcoming(
            mapOf(10 to show, 20 to other),
            listOf(
                NextAiring(20, 5, at(30)),
                NextAiring(10, 12, at(29, 20)),
                NextAiring(30, 1, at(30)),
                NextAiring(10, 11, at(28)),
            ),
            now,
        )
        upcoming.map { it.media.id to it.episode } shouldBe listOf(1L to 12, 2L to 5)
    }
}
