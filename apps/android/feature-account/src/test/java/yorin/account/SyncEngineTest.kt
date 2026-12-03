package yorin.account

import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Test

class SyncEngineTest {

    /** The server's tables and its rules: upsert when newer (progress: or equal and further), pull by rev. */
    private class Cloud(val pageSize: Int = 1000, val clock: () -> Long = { T0 }) {
        val rows = linkedMapOf<Pair<SyncTable, String>, Pair<SyncRow, Long>>()
        var rev = 0L
        val pushes = mutableListOf<Int>()
        val pullCursors = mutableListOf<Long>()

        fun put(row: SyncRow) {
            rows[row.table to row.key] = row to ++rev
        }

        val server = FakeServer { req ->
            when {
                req.url.endsWith("/rpc/sync_push") -> {
                    val changes = req.body.jsonObject["p_changes"]!!.jsonObject
                    var n = 0
                    SyncTable.entries.forEach { t ->
                        changes[t.wire]!!.jsonArray.forEach {
                            val row = SyncRow.fromWire(t, it.jsonObject)
                            val old = rows[t to row.key]?.first
                            if (old == null || Merge.replaces(old, row)) {
                                put(row)
                                n++
                            }
                        }
                    }
                    pushes += SyncTable.entries.sumOf { changes[it.wire]!!.jsonArray.size }
                    200 to "$n"
                }
                req.url.endsWith("/rpc/sync_pull") -> {
                    val cursor = req.body.jsonObject["p_cursor"]!!.jsonPrimitive.long
                    pullCursors += cursor
                    val after = rows.values.filter { it.second > cursor }.sortedBy { it.second }
                    val page = after.take(pageSize)
                    val more = after.size > pageSize
                    val body = buildJsonObject {
                        SyncTable.entries.forEach { t ->
                            put(
                                t.wire,
                                JsonArray(
                                    page.filter { it.first.table == t }.map { (row, rev) ->
                                        JsonObject(row.toWire() + ("rev" to JsonPrimitive(rev)))
                                    },
                                ),
                            )
                        }
                        put("cursor", page.lastOrNull()?.second ?: cursor)
                        put("more", more)
                        put("server_time", IsoTime.format(clock()))
                    }
                    200 to body.toString()
                }
                else -> 204 to ""
            }
        }
    }

    /** This device's library, held as contract rows. */
    private class Device : LocalLibrary {
        val rows = linkedMapOf<Pair<SyncTable, String>, LocalRow>()
        val changes = mutableListOf<LocalChange>()
        private var nextId = 1L

        fun title(
            key: String,
            favorite: Boolean,
            hint: Long = 0,
            kind: String = "manga",
            categories: List<String> = emptyList(),
        ) {
            val data = buildJsonObject {
                put("title", key)
                put("source_id", key.split(':')[1])
                put("favorite", favorite)
                put("categories", JsonArray(categories.map { JsonPrimitive(Keys.category("manga", it)) }))
            }
            rows[SyncTable.LIBRARY to key] =
                LocalRow(SyncTable.LIBRARY, key, kind, data, hint, Target.Manga(nextId++))
        }

        fun chapter(item: String, url: String, read: Boolean, page: Long = 0, hint: Long = 0, readAt: Long? = null) {
            val key = Keys.progress(item, Keys.chapter(url))
            val data = buildJsonObject {
                put("read", read)
                put("last_page", page)
                readAt?.let { put("read_at", it) }
            }
            val target = rows[SyncTable.PROGRESS to key]?.target ?: Target.Chapter(nextId++)
            rows[SyncTable.PROGRESS to key] = LocalRow(SyncTable.PROGRESS, key, null, data, hint, target)
        }

        fun category(name: String, order: Long) {
            val key = Keys.category("manga", name)
            val data = buildJsonObject {
                put("name", name)
                put("order", order)
                put("kind", "manga")
            }
            rows[SyncTable.CATEGORIES to key] =
                LocalRow(SyncTable.CATEGORIES, key, null, data, 0, Target.MangaCategory(nextId++))
        }

        fun data(table: SyncTable, key: String) = rows[table to key]?.data

        override suspend fun snapshot(cloudKeys: Set<String>) = rows.values.toList()

        override suspend fun apply(changes: List<LocalChange>) {
            this.changes += changes
            for (c in changes) {
                when (c) {
                    is LocalChange.Chapter -> {
                        val (id, row) = rows.entries.first { it.value.target == Target.Chapter(c.id) }.toPair()
                        // The history keeps the later time, as the app's upsert does.
                        val here = row.data["read_at"]?.jsonPrimitive?.long ?: 0
                        val data = JsonObject(
                            row.data + listOfNotNull(
                                c.read?.let { "read" to JsonPrimitive(it) },
                                c.lastPage?.let { "last_page" to JsonPrimitive(it) },
                                c.readAt?.takeIf { it > here }?.let { "read_at" to JsonPrimitive(it) },
                            ),
                        )
                        rows[id] = row.copy(data = data)
                    }
                    is LocalChange.Library -> {
                        val key = Keys.manga(c.sourceId, c.url)
                        title(key, c.favorite, categories = c.categories.orEmpty())
                    }
                    is LocalChange.CreateCategory -> category(c.name, c.order ?: 0)
                    else -> Unit
                }
            }
        }
    }

    private fun cloudChapter(item: String, url: String, read: Boolean, at: Long, readAt: Long? = null) = SyncRow(
        SyncTable.PROGRESS,
        Keys.progress(item, Keys.chapter(url)),
        null,
        buildJsonObject {
            put("read", read)
            put("last_page", 0)
            readAt?.let { put("read_at", it) }
        },
        at,
        false,
    )

    @Test
    fun `first sign-in pushes this device's data, then takes the cloud's`() = runTest {
        val cloud = Cloud()
        cloud.put(cloudChapter("manga:2:/b", "/b/1", read = true, at = T0 - 5_000))
        cloud.put(
            SyncRow(
                SyncTable.LIBRARY,
                "manga:2:/b",
                "manga",
                buildJsonObject {
                    put("title", "B")
                    put("favorite", true)
                    put("categories", JsonArray(listOf(JsonPrimitive("manga:reading"))))
                },
                T0 - 5_000,
                false,
            ),
        )
        cloud.put(
            SyncRow(
                SyncTable.CATEGORIES,
                "manga:reading",
                null,
                buildJsonObject {
                    put("name", "Reading")
                    put("order", 1)
                    put("kind", "manga")
                },
                T0 - 5_000,
                false,
            ),
        )
        val device = Device()
        device.title("manga:1:/a", favorite = true, hint = T0 - 60_000)
        device.chapter("manga:1:/a", "/a/1", read = true)
        device.category("Done", 0)
        val engine = SyncEngine(cloud.server.api(), inMemoryStore(), device) { T0 }

        val report = engine.run("t", "u")

        // Pushed: the title, its chapter and the category; the cloud's title and category were created here.
        cloud.rows.keys.map { it.second }.toSet() shouldBe setOf(
            "manga:2:/b",
            "manga:2:/b\nch:/b/1",
            "manga:reading",
            "manga:1:/a",
            "manga:1:/a\nch:/a/1",
            "manga:done",
        )
        report.pushed shouldBe 3
        report.added shouldBe emptyList()
        cloud.rows[SyncTable.LIBRARY to "manga:1:/a"]!!.first.data["source_id"] shouldBe JsonPrimitive("1")
        device.data(SyncTable.LIBRARY, "manga:2:/b")!!["favorite"] shouldBe JsonPrimitive(true)
        device.data(SyncTable.CATEGORIES, "manga:reading")!!["name"] shouldBe JsonPrimitive("Reading")
        report.counts shouldBe Counts(library = 2, progress = 2, categories = 2)

        // The cloud's read chapter waits until the chapter is listed here, then wins over this unread copy.
        device.chapter("manga:2:/b", "/b/1", read = false)
        engine.run("t", "u")
        device.data(SyncTable.PROGRESS, "manga:2:/b\nch:/b/1")!!["read"] shouldBe JsonPrimitive(true)
        cloud.rows[SyncTable.PROGRESS to "manga:2:/b\nch:/b/1"]!!.first.data["read"] shouldBe JsonPrimitive(true)
    }

    @Test
    fun `a change here wins over an older cloud row, an older change here loses to a newer one`() = runTest {
        var now = T0
        val cloud = Cloud { now }
        val device = Device()
        device.title("manga:1:/a", favorite = true, hint = T0 - 1)
        device.chapter("manga:1:/a", "/a/1", read = true, hint = T0 - 1)
        val engine = SyncEngine(cloud.server.api(), inMemoryStore(), device) { now }
        engine.run("t", "u")

        // Unread here later: pushed.
        now = T0 + 60_000
        device.chapter("manga:1:/a", "/a/1", read = false)
        engine.scan() shouldBe true
        engine.run("t", "u")
        cloud.rows[SyncTable.PROGRESS to "manga:1:/a\nch:/a/1"]!!.first.data["read"] shouldBe JsonPrimitive(false)

        // Read on another device after that: applied here.
        cloud.put(cloudChapter("manga:1:/a", "/a/1", read = true, at = T0 + 120_000))
        now = T0 + 180_000
        engine.run("t", "u")
        device.data(SyncTable.PROGRESS, "manga:1:/a\nch:/a/1")!!["read"] shouldBe JsonPrimitive(true)
        engine.scan() shouldBe false
    }

    @Test
    fun `pushes in batches of 2000 and pulls page by page`() = runTest {
        val cloud = Cloud(pageSize = 1000)
        repeat(2500) { cloud.put(cloudChapter("manga:9:/z", "/z/$it", read = true, at = T0 - 1)) }
        val device = Device()
        device.title("manga:1:/a", favorite = true)
        repeat(4500) { device.chapter("manga:1:/a", "/a/$it", read = true) }
        val engine = SyncEngine(cloud.server.api(), inMemoryStore(), device) { T0 }

        val report = engine.run("t", "u")

        cloud.pushes shouldContainExactly listOf(2000, 2000, 501)
        cloud.pullCursors shouldContainExactly listOf(0L, 1000L, 2000L, 2500L, 3500L, 4500L, 5500L, 6500L)
        report.pulled shouldBe 2500 + 4501
        report.counts.progress shouldBe 7000
    }

    @Test
    fun `stamps changes on the server's clock`() = runTest {
        // This device's clock is an hour behind.
        val cloud = Cloud { T0 + 3_600_000 }
        val device = Device()
        device.title("manga:1:/a", favorite = true, hint = T0 - 1)
        val engine = SyncEngine(cloud.server.api(), inMemoryStore(), device) { T0 }
        engine.run("t", "u")
        device.title("manga:1:/a", favorite = false)
        engine.run("t", "u")
        cloud.rows[SyncTable.LIBRARY to "manga:1:/a"]!!.first.updatedAt shouldBe T0 + 3_600_000
    }

    private fun Cloud.readAt(key: String) = rows[SyncTable.PROGRESS to key]!!.first.data["read_at"]?.jsonPrimitive?.long

    private fun Device.readAt(key: String) = data(SyncTable.PROGRESS, key)!!["read_at"]?.jsonPrimitive?.long

    @Test
    fun `history times are pushed, and re-reading a read chapter is a change`() = runTest {
        var now = T0
        val cloud = Cloud { now }
        val device = Device()
        val key = "manga:1:/a\nch:/a/1"
        device.title("manga:1:/a", favorite = true, hint = T0 - 1)
        device.chapter("manga:1:/a", "/a/1", read = true, hint = T0 - 10, readAt = T0 - 10)
        val engine = SyncEngine(cloud.server.api(), inMemoryStore(), device) { now }
        engine.run("t", "u")
        cloud.readAt(key) shouldBe T0 - 10

        // Read again: only the history time moved.
        now = T0 + 60_000
        device.chapter("manga:1:/a", "/a/1", read = true, hint = now, readAt = now)
        engine.scan() shouldBe true
        engine.run("t", "u").pushed shouldBe 1
        cloud.readAt(key) shouldBe T0 + 60_000

        // Nothing more to send.
        now = T0 + 120_000
        engine.run("t", "u").pushed shouldBe 0
    }

    @Test
    fun `an incoming history time is applied, never moves a later one back, and doesn't loop`() = runTest {
        var now = T0
        val cloud = Cloud { now }
        val device = Device()
        val a = "manga:1:/a\nch:/a/1"
        val b = "manga:1:/a\nch:/a/2"
        device.title("manga:1:/a", favorite = true, hint = T0 - 1)
        device.chapter("manga:1:/a", "/a/1", read = true, hint = T0 - 100, readAt = T0 - 100)
        device.chapter("manga:1:/a", "/a/2", read = true, hint = T0 - 100, readAt = T0 + 500_000)
        val engine = SyncEngine(cloud.server.api(), inMemoryStore(), device) { now }
        engine.run("t", "u")

        // Another device read both later (by its row times); its read times: later for /a/1, earlier for /a/2.
        cloud.put(cloudChapter("manga:1:/a", "/a/1", read = true, at = T0 + 60_000, readAt = T0 + 50_000))
        cloud.put(cloudChapter("manga:1:/a", "/a/2", read = true, at = T0 + 60_000, readAt = T0 + 40_000))
        now = T0 + 120_000
        engine.run("t", "u")
        device.changes.filterIsInstance<LocalChange.Chapter>().mapNotNull { it.readAt }.toSet() shouldBe
            setOf(T0 + 50_000, T0 + 40_000)
        device.readAt(a) shouldBe T0 + 50_000
        device.readAt(b) shouldBe T0 + 500_000

        // The later time here goes back to the cloud once; then both sides agree and nothing moves.
        now = T0 + 180_000
        engine.run("t", "u")
        cloud.readAt(b) shouldBe T0 + 500_000
        cloud.readAt(a) shouldBe T0 + 50_000
        now = T0 + 240_000
        engine.scan() shouldBe false
        engine.run("t", "u").pushed shouldBe 0
        engine.run("t", "u").applied shouldBe 0
    }

    @Test
    fun `fingerprints stored before history times don't count as changes`() {
        val data = buildJsonObject {
            put("read", true)
            put("last_page", 3)
            put("read_at", 42)
        }
        val fp = Rows.fingerprint(SyncTable.PROGRESS, "manga:1:/a\nch:/a/1", data)
        Rows.isLegacyOf("r=true|p=3", fp) shouldBe true
        Rows.isLegacyOf("r=true|p=4", fp) shouldBe false
        Rows.isLegacyOf("r=true|p=3|h=41", fp) shouldBe false
    }

    companion object {
        val T0 = IsoTime.parse("2026-12-02T10:00:00Z")!!
    }
}
