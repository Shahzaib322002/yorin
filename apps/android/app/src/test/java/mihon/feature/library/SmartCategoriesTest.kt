package mihon.feature.library

import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.matchers.shouldNotBe
import org.junit.jupiter.api.Test
import tachiyomi.domain.library.model.LibraryManga
import tachiyomi.domain.library.model.LibrarySort
import tachiyomi.domain.manga.model.Manga
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant

/** The same cases as the iOS app's SmartCategoryTests. */
class SmartCategoriesTest {

    private val now = Instant.fromEpochMilliseconds(1000 * 86_400_000L)

    private fun item(
        id: Long,
        source: Long = 2,
        status: Long = 1,
        genre: List<String>? = null,
        unread: Long = 3,
        read: Long = 1,
        lastRead: Instant? = null,
        lastUpdate: Instant? = null,
        fetched: Instant? = null,
        categories: List<Long> = emptyList(),
    ) = LibraryManga(
        manga = Manga.create().copy(id = id, source = source, status = status, genre = genre, lastUpdate = lastUpdate),
        categories = categories,
        totalChapters = unread + read,
        readCount = read,
        bookmarkCount = 0,
        latestUpload = null,
        chapterFetchedAt = fetched,
        lastRead = lastRead,
    )

    private val context = SmartRuleContext(
        now = now,
        downloadedIds = setOf(3),
        trackStatuses = mapOf(1L to setOf(TrackBadge.Completed), 2L to setOf(TrackBadge.PlanToRead)),
        categoryNames = mapOf(7L to "Favourites", 8L to "Later"),
    )

    private fun ids(items: List<LibraryManga>, rules: List<SmartRule>, all: Boolean = true): List<Long> {
        val category = SmartCategory(name = "Test", matchAll = all, rules = rules)
        return items.filter { SmartCategoryLogic.matches(it, category, context) }.map { it.id }
    }

    private fun rule(kind: SmartRule.Kind, value: Long = kind.defaultValue, text: String = "") =
        SmartRule(kind, value, text)

    @Test
    fun `unread and download rules`() {
        val items = listOf(item(1, unread = 12), item(2, unread = 0), item(3, unread = 4), item(4, source = 0))
        ids(items, listOf(rule(SmartRule.Kind.UnreadAtLeast, 10))) shouldContainExactly listOf(1L)
        ids(items, listOf(rule(SmartRule.Kind.HasUnread))) shouldContainExactly listOf(1L, 3L, 4L)
        // Downloaded, or local (source 0), which is always on the device
        ids(items, listOf(rule(SmartRule.Kind.Downloaded))) shouldContainExactly listOf(3L, 4L)
    }

    @Test
    fun `genre, source and status rules`() {
        val items = listOf(
            item(1, source = 5, status = 2, genre = listOf("Action", "Romance")),
            item(2, source = 6, status = 1, genre = listOf("Comedy")),
            item(3, source = 5, status = 6),
        )
        ids(items, listOf(rule(SmartRule.Kind.GenreIs, text = "romance "))) shouldContainExactly listOf(1L)
        ids(items, listOf(rule(SmartRule.Kind.GenreIsNot, text = "Romance"))) shouldContainExactly listOf(2L, 3L)
        ids(items, listOf(rule(SmartRule.Kind.SourceIs, 5))) shouldContainExactly listOf(1L, 3L)
        ids(items, listOf(rule(SmartRule.Kind.SourceStatus, 6))) shouldContainExactly listOf(3L)
        // An empty genre matches nothing
        ids(items, listOf(rule(SmartRule.Kind.GenreIs, text = ""))).shouldBeEmpty()
    }

    @Test
    fun `tracker status rule`() {
        val items = listOf(item(1), item(2), item(3))
        fun status(badge: TrackBadge) = listOf(rule(SmartRule.Kind.TrackerStatus, badge.ordinal.toLong()))
        ids(items, status(TrackBadge.Completed)) shouldContainExactly listOf(1L)
        ids(items, status(TrackBadge.PlanToRead)) shouldContainExactly listOf(2L)
    }

    @Test
    fun `date rules`() {
        val items = listOf(
            item(1, lastRead = now - 2.days, lastUpdate = now - 3.days),
            item(2, lastRead = now - 40.days, fetched = now - 6.days),
            item(3, lastRead = null, lastUpdate = now - 30.days),
        )
        ids(items, listOf(rule(SmartRule.Kind.UpdatedWithin, 7))) shouldContainExactly listOf(1L, 2L)
        ids(items, listOf(rule(SmartRule.Kind.LastReadWithin, 7))) shouldContainExactly listOf(1L)
        // Never read is neither recent nor old
        ids(items, listOf(rule(SmartRule.Kind.LastReadOlderThan, 30))) shouldContainExactly listOf(2L)
    }

    @Test
    fun `category rule matches by name`() {
        val items = listOf(item(1, categories = listOf(7)), item(2, categories = listOf(8, 7)), item(3))
        ids(items, listOf(rule(SmartRule.Kind.InCategory, text = "favourites"))) shouldContainExactly listOf(1L, 2L)
        ids(items, listOf(rule(SmartRule.Kind.InCategory, text = "Gone"))).shouldBeEmpty()
    }

    @Test
    fun `all and any`() {
        val items = listOf(
            item(1, genre = listOf("Action"), unread = 12),
            item(2, genre = listOf("Action"), unread = 1),
            item(3, unread = 20),
        )
        val rules = listOf(rule(SmartRule.Kind.UnreadAtLeast, 10), rule(SmartRule.Kind.GenreIs, text = "Action"))
        ids(items, rules, all = true) shouldContainExactly listOf(1L)
        ids(items, rules, all = false) shouldContainExactly listOf(1L, 2L, 3L)
        // No rules: nothing, rather than everything
        ids(items, emptyList()).shouldBeEmpty()
    }

    @Test
    fun `presets match their promise`() {
        val items = listOf(
            item(1, unread = 15, lastRead = now - 45.days, lastUpdate = now - 2.days),
            item(2, unread = 2, lastRead = now - 3.days),
        )
        fun matching(preset: SmartPreset): List<Long> {
            val category = SmartCategory(name = "Preset", rules = preset.rules(stalledDays = 30))
            return items.filter { SmartCategoryLogic.matches(it, category, context) }.map { it.id }
        }
        matching(SmartPreset.BingeReady) shouldContainExactly listOf(1L)
        matching(SmartPreset.UpdatedThisWeek) shouldContainExactly listOf(1L)
        matching(SmartPreset.Stalled) shouldContainExactly listOf(1L)
        matching(SmartPreset.FinishedOnTracker) shouldContainExactly listOf(1L)
    }

    @Test
    fun `groups keep the order, skip hidden ones and have stable negative IDs`() {
        val sort = LibrarySort(LibrarySort.Type.UnreadCount, LibrarySort.Direction.Descending)
        val binge = SmartCategory(
            name = "Binge",
            rules = listOf(rule(SmartRule.Kind.UnreadAtLeast, 10)),
            sort = sort.serialize(),
        )
        val hidden = SmartCategory(name = "Hidden", rules = listOf(rule(SmartRule.Kind.HasUnread)), hidden = true)
        val empty = SmartCategory(name = "Empty", rules = emptyList())
        val items = listOf(item(1, unread = 12), item(2, unread = 1))
        val groups = SmartCategoryLogic.groups(items, listOf(binge, hidden, empty), context)
        groups.map { it.first.name } shouldContainExactly listOf("Binge", "Empty")
        groups[0].second shouldContainExactly listOf(1L)
        groups[1].second.shouldBeEmpty()
        (binge.groupId < 0) shouldBe true
        binge.displayName shouldBe "✨ Binge"
        binge.librarySort shouldBe sort
        empty.librarySort shouldBe null
        binge.copy(name = "Other").groupId shouldBe binge.groupId
        SmartCategory(name = "Binge", rules = emptyList()).groupId shouldNotBe binge.groupId
    }

    @Test
    fun `the group ID is the iOS app's`() {
        // FNV-1a of the UUID string, as SmartCategory.groupID on iOS
        val category = SmartCategory(id = "00000000-0000-0000-0000-000000000000", name = "A", rules = emptyList())
        var hash = 0xCBF29CE484222325uL
        category.id.forEach { hash = (hash xor it.code.toULong()) * 0x100000001B3uL }
        category.groupId shouldBe -(hash and 0xFFFFFFFFFFFFuL).toLong() - 1
    }

    @Test
    fun `json round trips and skips unknown rules`() {
        val category = SmartCategory(
            name = "A",
            matchAll = false,
            rules = listOf(
                rule(SmartRule.Kind.GenreIs, text = "Action"),
                rule(SmartRule.Kind.SourceIs, 123_456_789_012),
            ),
            hidden = true,
        )
        val json = SmartCategoryJson.encode(listOf(category))
        SmartCategoryJson.decode(json) shouldContainExactly listOf(category)
        // A newer build's rule kind is dropped rather than losing the whole list
        val newer = """
            [{"id":"${category.id}","name":"A","rules":[{"kind":"futureRule","value":1},
            {"kind":"hasUnread"}],"extra":true}]
        """.trimIndent()
        val decoded = SmartCategoryJson.decode(newer)
        decoded.size shouldBe 1
        decoded.first().rules shouldContainExactly listOf(SmartRule(SmartRule.Kind.HasUnread, 0))
        decoded.first().matchAll shouldBe true
        decoded.first().hidden shouldBe false
        decoded.first().sort shouldBe ""
        SmartCategoryJson.decode("not json").shouldBeEmpty()
        SmartCategoryJson.decode("").shouldBeEmpty()
    }

    @Test
    fun `a covered Default hides only when asked and fully covered`() {
        val binge = SmartCategory(name = "Binge", rules = listOf(rule(SmartRule.Kind.UnreadAtLeast, 10)))
        val reading = SmartCategory(name = "Reading", rules = listOf(rule(SmartRule.Kind.HasUnread)))
        val items = listOf(item(1, unread = 12), item(2, unread = 1), item(3, unread = 0))
        val defaultIds = listOf(1L, 2L)
        fun hides(enabled: Boolean, smart: List<SmartCategory>, default: List<Long> = defaultIds) =
            SmartCategoryLogic.hidesDefault(enabled, default, SmartCategoryLogic.groups(items, smart, context))

        // Off: unchanged
        hides(false, listOf(binge, reading)) shouldBe false
        // On and every title covered by some smart category
        hides(true, listOf(binge, reading)) shouldBe true
        // On, one title in no smart category
        hides(true, listOf(binge)) shouldBe false
        hides(true, listOf(binge, reading), default = listOf(1L, 3L)) shouldBe false
        // On without shown smart categories with rules
        hides(true, emptyList()) shouldBe false
        hides(true, listOf(SmartCategory(name = "Empty", rules = emptyList())), default = emptyList()) shouldBe false
        // Hidden smart categories don't count
        hides(true, listOf(binge, reading.copy(hidden = true))) shouldBe false
        hides(true, listOf(binge.copy(hidden = true), reading.copy(hidden = true))) shouldBe false
    }
}
