package yorin.account

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class KeysTest {

    @Test
    fun `keys follow the contract`() {
        Keys.manga(2, "/m") shouldBe "manga:2:/m"
        Keys.media(8425771932667600381, "series/tt1") shouldBe "media:8425771932667600381:series/tt1"
        Keys.parseItem("media:8425771932667600381:series/tt1:x") shouldBe
            Keys.Item(Keys.Owner.MEDIA, 8425771932667600381, "series/tt1:x")
        Keys.parseItem("manga:-5:/m") shouldBe Keys.Item(Keys.Owner.MANGA, -5, "/m")
        Keys.parseItem("book:1:/x") shouldBe null
        Keys.chapter("/m/1") shouldBe "ch:/m/1"
        Keys.episode(1.0, 3.0) shouldBe "ep:1:3"
        Keys.episode(2.0, 12.5) shouldBe "ep:2:12.5"
        Keys.episode(-1.0, 7.0) shouldBe "ep:1:7"
        Keys.episode(0.0, 4.0) shouldBe "ep:0:4"
        Keys.episode(1.0, -1.0) shouldBe null
        Keys.category("anime", " Watching ") shouldBe "anime:watching"
        Keys.categoryKind("manga:to read") shouldBe "manga"
        Keys.splitProgress(Keys.progress("media:1:/a", "ep:1:3")) shouldBe ("media:1:/a" to "ep:1:3")
    }

    @Test
    fun `times round trip and read Postgres times`() {
        val ms = IsoTime.parse("2026-12-01T10:00:00.120Z")!!
        IsoTime.format(ms) shouldBe "2026-12-01T10:00:00.120Z"
        IsoTime.parse("2026-12-01T10:00:00.12+00:00") shouldBe ms
        IsoTime.parse("2026-12-01T11:00:00.120456+01:00") shouldBe ms
        IsoTime.parse("2026-12-01 10:00:00.12+00") shouldBe ms
        IsoTime.format(0) shouldBe "1970-01-01T00:00:00.000Z"
        IsoTime.parse("nope") shouldBe null
    }
}
