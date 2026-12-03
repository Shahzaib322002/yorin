package mihon.feature.media.ui.recents

import io.kotest.matchers.shouldBe
import kotlinx.datetime.TimeZone
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory

class MediaHistoryGroupingTest {

    private val day = 86_400_000L

    @Test
    fun `history is newest first, grouped by day, with the newest unfinished title as hero`() {
        val done = Media.create(1, "/a", "Done").copy(id = 1)
        val going = Media.create(1, "/b", "Going").copy(id = 2)
        val episodes = mapOf(
            1L to listOf(MediaEpisode.create("/a/1", "").copy(id = 10, mediaId = 1, episodeNumber = 1.0, seen = true)),
            2L to listOf(
                MediaEpisode.create("/b/1", "").copy(id = 20, mediaId = 2, episodeNumber = 1.0, seen = true),
                MediaEpisode.create("/b/2", "").copy(id = 21, mediaId = 2, episodeNumber = 2.0),
            ),
        )
        val history = mapOf(
            1L to listOf(MediaHistory(1, 10, 3 * day + 100, 0)),
            2L to listOf(MediaHistory(2, 20, day + 100, 0)),
        )

        val items = MediaHistoryGrouping.items(listOf(done, going), episodes, history)

        items.map { it.episode.id } shouldBe listOf(10L, 20L)
        MediaHistoryGrouping.hero(items)?.media shouldBe going
        MediaHistoryGrouping.hero(items)?.next?.id shouldBe 21L
        MediaHistoryGrouping.byDay(items, TimeZone.UTC).map { it.second.size } shouldBe listOf(1, 1)
    }
}
