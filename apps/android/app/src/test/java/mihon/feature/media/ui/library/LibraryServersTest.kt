package mihon.feature.media.ui.library

import io.kotest.matchers.shouldBe
import mihon.feature.media.servers.ServerStatus
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaKind

class LibraryServersTest {

    private val jellyfin = 101L
    private val share = 202L
    private val servers = setOf(jellyfin, share)

    private fun entry(id: Long, sourceId: Long) = MediaLibraryGrouping.entry(
        Media.create(sourceId, "/title/$id", "Title $id").copy(id = id, kind = MediaKind.MOVIE, favorite = true),
        emptyList(),
        emptyList(),
        emptyList(),
    )

    private val texts = ServerStatusTexts(
        signedIn = "Signed in",
        signedOut = "Signed out — sign in again",
        unreachable = "Can't reach",
        movies = { "%,d movies".format(java.util.Locale.US, it) },
        shows = { "$it shows" },
    )

    @Test
    fun `the filter round-trips and a removed server falls back to All`() {
        listOf(SourceFilter.All, SourceFilter.SourcesAndAddons, SourceFilter.Server(jellyfin)).forEach {
            LibraryServers.parse(LibraryServers.format(it), servers) shouldBe it
        }
        LibraryServers.parse("999", servers) shouldBe SourceFilter.All
        LibraryServers.parse("", servers) shouldBe SourceFilter.All
        LibraryServers.parse("nonsense", servers) shouldBe SourceFilter.All
    }

    @Test
    fun `titles filter by where they come from`() {
        val entries = listOf(entry(1, 7), entry(2, jellyfin), entry(3, share), entry(4, jellyfin))
        LibraryServers.filter(entries, SourceFilter.All, servers).map { it.media.id } shouldBe listOf(1L, 2, 3, 4)
        LibraryServers.filter(entries, SourceFilter.SourcesAndAddons, servers).map { it.media.id } shouldBe listOf(1L)
        LibraryServers.filter(entries, SourceFilter.Server(jellyfin), servers).map { it.media.id } shouldBe
            listOf(2L, 4)
        LibraryServers.filter(entries, SourceFilter.Server(share), servers).map { it.media.id } shouldBe listOf(3L)
    }

    @Test
    fun `a title from a removed server counts as a source title`() {
        LibraryServers.matches(jellyfin, SourceFilter.SourcesAndAddons, setOf(share)) shouldBe true
    }

    @Test
    fun `status needs a token, then follows the last answer`() {
        LibraryServers.status(signedIn = false, last = ServerStatus.SignedIn(3, 4)) shouldBe ServerStatus.SignedOut
        LibraryServers.status(signedIn = true, last = null) shouldBe ServerStatus.SignedIn()
        LibraryServers.status(signedIn = true, last = ServerStatus.Unreachable) shouldBe ServerStatus.Unreachable
    }

    @Test
    fun `status lines`() {
        LibraryServers.statusText(ServerStatus.SignedIn(1240, 86), texts) shouldBe
            "Signed in · 1,240 movies · 86 shows"
        LibraryServers.statusText(ServerStatus.SignedIn(), texts) shouldBe "Signed in"
        LibraryServers.statusText(ServerStatus.SignedIn(movies = 0, shows = 12), texts) shouldBe
            "Signed in · 12 shows"
        LibraryServers.statusText(ServerStatus.SignedOut, texts) shouldBe "Signed out — sign in again"
        LibraryServers.statusText(ServerStatus.Unreachable, texts) shouldBe "Can't reach"
    }
}
