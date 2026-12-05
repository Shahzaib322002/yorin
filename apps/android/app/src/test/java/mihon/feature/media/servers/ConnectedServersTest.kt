package mihon.feature.media.servers

import io.kotest.matchers.shouldBe
import mihon.feature.media.jellyfin.ServerRecord
import mihon.feature.media.shares.ShareRecord
import mihon.feature.suwayomi.SuwayomiServerRecord
import org.junit.jupiter.api.Test

class ConnectedServersTest {

    private val media = listOf(
        ServerRecord(2, "emby", "b", "Den", "http://den:8096", "u", "me", addedAt = 20),
        ServerRecord(1, "jellyfin", "a", "Home", "https://home.lan:8920/jf", "u", "me", addedAt = 10),
    )
    private val shares = listOf(ShareRecord(3, "webdav", "Films", "https://nas/films", "", addedAt = 5))
    private val suwayomi = listOf(SuwayomiServerRecord(4, "windows", "http://pc:4567", "", addedAt = 1))

    @Test
    fun `video lists media servers then folders, each in the order added`() {
        val entries = ConnectedServers.entries(ServerScope.VIDEO, media, shares, suwayomi)
        entries.map { it.key } shouldBe listOf("media:1", "media:2", "share:3")
        entries.map { it.title } shouldBe listOf("Home", "Den", "Films")
        entries[0].subtitle shouldBe "${media[1].serverKind.displayName} · home.lan"
    }

    @Test
    fun `manga lists only Suwayomi servers`() {
        ConnectedServers.entries(ServerScope.MANGA, media, shares, suwayomi) shouldBe listOf(
            ServerEntry.Suwayomi(4, "windows", "Suwayomi · pc:4567"),
        )
    }

    @Test
    fun `all lists every kind, none without servers`() {
        ConnectedServers.entries(ServerScope.ALL, media, shares, suwayomi).map { it.key } shouldBe
            listOf("media:1", "media:2", "share:3", "suwayomi:4")
        ConnectedServers.entries(ServerScope.ALL, emptyList(), emptyList(), emptyList()) shouldBe emptyList()
    }
}
