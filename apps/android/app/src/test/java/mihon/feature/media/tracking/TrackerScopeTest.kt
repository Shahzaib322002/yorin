package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaKind

class TrackerScopeTest {

    @Test
    fun `anime uses AniList, MyAnimeList and Kitsu only`() {
        TrackerScope.trackerIds(MediaKind.ANIME) shouldBe
            listOf(AnimeTrackers.ANILIST, AnimeTrackers.MAL, AnimeTrackers.KITSU)
        TrackerScope.allows(AnimeTrackers.SIMKL, MediaKind.ANIME) shouldBe false
        TrackerScope.allows(AnimeTrackers.TRAKT, MediaKind.ANIME) shouldBe false
    }

    @Test
    fun `movies and TV use Trakt and Simkl only`() {
        listOf(MediaKind.MOVIE, MediaKind.TV).forEach { kind ->
            TrackerScope.trackerIds(kind) shouldBe listOf(AnimeTrackers.TRAKT, AnimeTrackers.SIMKL)
            TrackerScope.allows(AnimeTrackers.ANILIST, kind) shouldBe false
            TrackerScope.allows(AnimeTrackers.MAL, kind) shouldBe false
            TrackerScope.allows(AnimeTrackers.KITSU, kind) shouldBe false
        }
    }

    @Test
    fun `other entries follow the anime trackers`() {
        TrackerScope.trackerIds(MediaKind.OTHER) shouldBe TrackerScope.trackerIds(MediaKind.ANIME)
    }
}
