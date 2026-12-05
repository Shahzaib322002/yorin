package mihon.feature.media.ui.library

import io.kotest.matchers.shouldBe
import mihon.feature.media.jellyfin.JellyfinLibrary
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.TvFilter
import org.junit.jupiter.api.Test

class ServerLibraryTest {

    private val films = JellyfinLibrary("1", "Films", "movies")
    private val shows = JellyfinLibrary("2", "TV Shows", "tvshows")
    private val anime = JellyfinLibrary("3", "Anime", "tvshows")

    @Test
    fun `item types follow the section and its shows or movies filter`() {
        ServerLibrary.types(MediaMode.MOVIES_TV, TvFilter.ALL) shouldBe "Movie,Series,Video"
        ServerLibrary.types(MediaMode.MOVIES_TV, TvFilter.SHOWS) shouldBe "Series"
        ServerLibrary.types(MediaMode.MOVIES_TV, TvFilter.MOVIES) shouldBe "Movie,Video"
        ServerLibrary.types(MediaMode.ANIME, TvFilter.MOVIES) shouldBe "Series,Movie"
    }

    @Test
    fun `anime reads anime libraries, movies and tv the others, all when none tells them apart`() {
        val all = listOf(films, shows, anime)
        ServerLibrary.libraries(MediaMode.ANIME, all) shouldBe listOf(anime)
        ServerLibrary.libraries(MediaMode.MOVIES_TV, all) shouldBe listOf(films, shows)
        ServerLibrary.libraries(MediaMode.ANIME, listOf(films, shows)) shouldBe listOf(films, shows)
        ServerLibrary.libraries(MediaMode.MOVIES_TV, listOf(anime)) shouldBe listOf(anime)
    }

    @Test
    fun `paging moves through a library, then on to the next`() {
        val first = ServerCursor()
        ServerLibrary.advance(first, received = 60, total = 130) shouldBe ServerCursor(0, 60)
        ServerLibrary.advance(ServerCursor(0, 120), received = 10, total = 130) shouldBe ServerCursor(1, 0)
        ServerLibrary.advance(ServerCursor(1, 0), received = 0, total = 0) shouldBe ServerCursor(2, 0)
        ServerLibrary.ended(ServerCursor(2, 0), libraryCount = 2) shouldBe true
        ServerLibrary.ended(ServerCursor(1, 0), libraryCount = 2) shouldBe false
    }
}
