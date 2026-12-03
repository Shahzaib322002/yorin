package mihon.feature.browse.modern

import io.kotest.matchers.shouldBe
import mihon.feature.media.discover.AiringEntry
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.ui.MediaMode
import org.junit.jupiter.api.Test
import tachiyomi.core.common.preference.InMemoryPreferenceStore
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.Locale

/** Modern Browse's layout model (docs/browse-modern.md); the cases mirror the iOS BrowseLayoutTests. */
class BrowseLayoutTest {

    private val mangaDefaults = BrowseSection.defaultOrder(MediaMode.MANGA)

    @Test
    fun `the default order puts shelves at their slot`() {
        val available = BrowseSection.fixed(MediaMode.MANGA) + listOf("source:1", "source:2")
        BrowseLayoutLogic.ordered(emptyList(), available, mangaDefaults) shouldBe
            listOf("continue", "pinned_sources", "source:1", "source:2", "all_sources")
    }

    @Test
    fun `the stored order wins and new sections find their place`() {
        val stored = listOf("all_sources", "source:1", "continue", "pinned_sources")
        // source:2 was installed after the user arranged the page.
        val available = BrowseSection.fixed(MediaMode.MANGA) + listOf("source:1", "source:2")
        val ordered = BrowseLayoutLogic.ordered(stored, available, mangaDefaults)
        ordered.take(2) shouldBe listOf("all_sources", "source:1")
        ordered.toSet() shouldBe available.toSet()
        (ordered.indexOf("source:2") < ordered.indexOf("continue")) shouldBe true
    }

    @Test
    fun `a newly added shelf goes right after its closest placed predecessor`() {
        val stored = listOf("continue", "source:1", "pinned_sources", "all_sources")
        val available = BrowseSection.fixed(MediaMode.MANGA) + listOf("source:1", "source:2", "source:3")
        BrowseLayoutLogic.ordered(stored, available, mangaDefaults) shouldBe
            listOf("continue", "source:1", "source:2", "source:3", "pinned_sources", "all_sources")
        // With nothing before it in the default order, a new section goes first.
        BrowseLayoutLogic.ordered(listOf("all_sources"), listOf("continue", "all_sources"), mangaDefaults) shouldBe
            listOf("continue", "all_sources")
    }

    @Test
    fun `unknown stored ids are ignored`() {
        val stored = listOf("continue", "trending_v0", "source:999", "all_sources", "continue")
        BrowseLayoutLogic.ordered(stored, BrowseSection.fixed(MediaMode.MANGA), mangaDefaults) shouldBe
            listOf("continue", "pinned_sources", "all_sources")
    }

    @Test
    fun `visibility overrides defaults`() {
        val layout = BrowseLayout(visibility = mapOf("continue" to false, "source:2" to true))
        val available = BrowseSection.fixed(MediaMode.MANGA) + listOf("source:1", "source:2")
        val visible = BrowseLayoutLogic.visible(layout, available, mangaDefaults) { id ->
            BrowseSection.sourceIdOf(id) == null || id == "source:1"
        }
        visible shouldBe listOf("pinned_sources", "source:1", "source:2", "all_sources")
    }

    @Test
    fun `default manga shelves prefer pins then the last used`() {
        BrowseLayoutLogic.defaultMangaShelves(listOf(1, 2, 3, 4), setOf("3"), 2) shouldBe listOf(3L, 2L)
        BrowseLayoutLogic.defaultMangaShelves(listOf(1, 2, 3), emptySet(), -1) shouldBe listOf(1L, 2L)
        BrowseLayoutLogic.defaultMangaShelves(listOf(1, 2, 3, 4, 5), setOf("1", "2", "3", "4"), 5) shouldBe
            listOf(1L, 2L, 3L)
        BrowseLayoutLogic.defaultMangaShelves(emptyList(), setOf("1"), 1) shouldBe emptyList()
    }

    @Test
    fun `the store persists per mode and resets one mode`() {
        val preferences = BrowseStylePreferences(InMemoryPreferenceStore())
        preferences.style() shouldBe BrowseStyle.TRADITIONAL
        preferences.hintDismissed.get() shouldBe false
        preferences.setStyle(BrowseStyle.MODERN)
        preferences.hintDismissed.get() shouldBe true
        preferences.update(MediaMode.MANGA) {
            it.copy(
                order = listOf("all_sources", "continue"),
                visibility = mapOf("continue" to false),
                cardStyle = BrowseCardStyle.WIDE,
                coverSize = BrowseCoverSize.LARGE,
                hero = false,
            )
        }
        preferences.update(MediaMode.ANIME) { it.copy(pinned = listOf("42")) }

        val manga = preferences.layout(MediaMode.MANGA)
        manga.order shouldBe listOf("all_sources", "continue")
        manga.visibility shouldBe mapOf("continue" to false)
        manga.cardStyle shouldBe BrowseCardStyle.WIDE
        manga.coverSize shouldBe BrowseCoverSize.LARGE
        manga.hero shouldBe false
        preferences.layout(MediaMode.ANIME).pinned shouldBe listOf("42")
        preferences.layout(MediaMode.MOVIES_TV) shouldBe BrowseLayout.Default

        preferences.reset(MediaMode.MANGA)
        preferences.layout(MediaMode.MANGA) shouldBe BrowseLayout.Default
        preferences.layout(MediaMode.ANIME).pinned shouldBe listOf("42")
    }

    @Test
    fun `decoding falls back for unknown or missing values`() {
        val layout = BrowseLayout.decode(
            """
            {"order":["search","future_section"],"cover_size":"gigantic","card_style":"carousel","hero":false,
             "visibility":{"future_section":true},"extra_key":[1,2,3]}
            """.trimIndent(),
        )
        layout.order shouldBe listOf("search", "future_section")
        layout.coverSize shouldBe BrowseCoverSize.REGULAR
        layout.cardStyle shouldBe BrowseCardStyle.COVER_TITLE
        layout.hero shouldBe false
        layout.latestShelves shouldBe emptySet()
        layout.pinned shouldBe emptyList()
        BrowseLayout.decode("{}") shouldBe BrowseLayout.Default
        BrowseLayout.decode("not json") shouldBe BrowseLayout.Default
        // A broken value for one key doesn't lose the others.
        val mixed = BrowseLayout.decode("""{"order":5,"hero":false}""")
        mixed.order shouldBe emptyList()
        mixed.hero shouldBe false
    }

    @Test
    fun `layouts round trip through JSON with the spec's keys`() {
        val layout = BrowseLayout(
            order = listOf("a", "b"),
            latestShelves = setOf("source:2", "source:1"),
            cardStyle = BrowseCardStyle.COVER,
            pinned = listOf("42"),
        )
        val json = layout.encode()
        BrowseLayout.decode(json) shouldBe layout
        json shouldBe """{"order":["a","b"],"visibility":{},"cover_size":"regular","card_style":"cover",""" +
            """"hero":true,"latest_shelves":["source:1","source:2"],"pinned":["42"]}"""
    }

    @Test
    fun `pruning drops ids that are gone`() {
        val layout = BrowseLayout(
            order = listOf("continue", "source:9", "all_sources"),
            visibility = mapOf("source:9" to true, "continue" to false),
            latestShelves = setOf("source:9", "source:1"),
            pinned = listOf("9", "1"),
        )
        val pruned = BrowseLayoutLogic.pruned(layout, (BrowseSection.fixed(MediaMode.MANGA) + "source:1" + "1").toSet())
        pruned.order shouldBe listOf("continue", "all_sources")
        pruned.visibility shouldBe mapOf("continue" to false)
        pruned.latestShelves shouldBe setOf("source:1")
        pruned.pinned shouldBe listOf("1")
    }

    @Test
    fun `moving and pinning`() {
        BrowseLayoutLogic.move(listOf("a", "b", "c"), 2, 0) shouldBe listOf("c", "a", "b")
        BrowseLayoutLogic.togglePin("x", listOf("a")) shouldBe listOf("a", "x")
        BrowseLayoutLogic.togglePin("a", listOf("a", "x")) shouldBe listOf("x")
    }

    @Test
    fun `section ids`() {
        BrowseSection.sourceShelf(-42) shouldBe "source:-42"
        BrowseSection.sourceIdOf("source:-42") shouldBe -42L
        BrowseSection.sourceIdOf("trending") shouldBe null
        MediaMode.entries.forEach { mode ->
            val order = BrowseSection.defaultOrder(mode)
            order.contains(BrowseSection.SEARCH) shouldBe false
            order.first() shouldBe BrowseSection.CONTINUE
            order.last() shouldBe BrowseSection.ALL_SOURCES
            order.contains(BrowseSection.SHELVES) shouldBe true
            order.toSet().size shouldBe order.size
        }
        MediaMode.entries.map { it.layoutKey } shouldBe listOf("manga", "anime", "moviesTV")
    }

    @Test
    fun `migration drops search and renames airing today`() {
        val raw = """
            {"order":["search","continue","airing_today","trending","schedule"],
             "visibility":{"search":false,"airing_today":false,"genres":false}}
        """.trimIndent()
        val layout = BrowseLayoutLogic.migrated(BrowseLayout.decode(raw))
        layout.order shouldBe listOf("continue", "schedule", "trending")
        layout.visibility shouldBe mapOf("schedule" to false, "genres" to false)
        BrowseLayoutLogic.migrated(layout) shouldBe layout

        // The store migrates what it reads.
        val store = InMemoryPreferenceStore(
            sequenceOf(InMemoryPreferenceStore.InMemoryPreference("pref_browse_layout_anime", raw, "")),
        )
        val preferences = BrowseStylePreferences(store)
        preferences.layout(MediaMode.ANIME).order shouldBe listOf("continue", "schedule", "trending")
        val visible = BrowseLayoutLogic.visible(
            preferences.layout(MediaMode.ANIME),
            BrowseSection.fixed(MediaMode.ANIME),
            BrowseSection.defaultOrder(MediaMode.ANIME),
        ) { true }
        visible.contains("search") shouldBe false
        visible.contains("schedule") shouldBe false
        visible.first() shouldBe "continue"
    }

    @Test
    fun `the hint waits for the third visit and a day`() {
        val now = 1_800_000_000_000L
        val old = now - 3 * 86_400_000L
        fun shows(
            style: BrowseStyle = BrowseStyle.TRADITIONAL,
            dismissed: Boolean = false,
            visits: Int = 3,
            shownAt: Int = 0,
            installed: Long? = old,
        ) = BrowseLayoutLogic.showsHint(style, dismissed, visits, shownAt, installed, now)
        shows(visits = 1) shouldBe false
        shows(visits = 2) shouldBe false
        shows(visits = 3) shouldBe true
        shows(visits = 7) shouldBe true
        shows(installed = now - 3_600_000L) shouldBe false
        shows(installed = null) shouldBe true
        shows(style = BrowseStyle.MODERN) shouldBe false
        shows(dismissed = true) shouldBe false
        shows(visits = 4, shownAt = 4) shouldBe true
        shows(visits = 5, shownAt = 4) shouldBe false
    }

    @Test
    fun `the hint shows during one visit only`() {
        val first = BrowseStylePreferences(InMemoryPreferenceStore())
        first.recordVisit()
        first.visits.get() shouldBe 1
        first.recordVisit()
        first.visits.get() shouldBe 1

        // The third launch: the hint shows and stays for this visit.
        val third = BrowseStylePreferences(
            InMemoryPreferenceStore(sequenceOf(InMemoryPreferenceStore.InMemoryPreference("pref_browse_visits", 2, 0))),
        )
        third.recordVisit()
        third.showsHint(installedAtMs = 0, nowMs = DAY * 10) shouldBe true
        third.hintShown()
        third.showsHint(installedAtMs = 0, nowMs = DAY * 10) shouldBe true

        // The next launch ends it.
        val fourth = BrowseStylePreferences(
            InMemoryPreferenceStore(
                sequenceOf(
                    InMemoryPreferenceStore.InMemoryPreference("pref_browse_visits", 3, 0),
                    InMemoryPreferenceStore.InMemoryPreference("pref_browse_hint_shown_at", 3, 0),
                ),
            ),
        )
        fourth.recordVisit()
        fourth.hintDismissed.get() shouldBe true
        fourth.showsHint(installedAtMs = 0, nowMs = DAY * 10) shouldBe false
    }

    @Test
    fun `language badges only for shared names`() {
        val badges = BrowseLayoutLogic.languageBadges(
            listOf(
                SourceTile("1", "Pepper&Carrot", "en"),
                SourceTile("2", "Pepper&Carrot", "fr"),
                SourceTile("3", "MangaDex", "all"),
                SourceTile("4", "pepper&carrot", "all"),
                SourceTile("5", "Solo", "en"),
                SourceTile("6", "Solo", null),
            ),
        )
        // "6" shares a name too but has no language to show.
        badges shouldBe mapOf("1" to "EN", "2" to "FR", "4" to "MULTI", "5" to "EN")
    }

    @Test
    fun `the schedule is today then the week`() {
        val zone = ZoneOffset.UTC
        // Wednesday 2027-01-13 12:00 UTC.
        val now = LocalDateTime.of(2027, 1, 13, 12, 0).toInstant(zone).toEpochMilli()
        fun entry(id: Int, hours: Double) =
            AiringEntry(id, id, now + (hours * 3_600_000).toLong(), CatalogMedia(id = id))
        val entries = listOf(
            entry(1, 30.0), // Thursday 18:00
            entry(2, -3.0), // aired this morning
            entry(3, 2.0), // today 14:00
            entry(4, -0.2), // live
            entry(5, 76.0), // Saturday 16:00
        )
        val slots = BrowseScheduleLogic.slots(entries, now, zone, Locale.UK)
        slots.map { it.entry.id } shouldBe listOf(4, 3, 1, 5)
        slots[0].badge shouldBe ScheduleBadge.Live
        slots[0].isLive shouldBe true
        slots[1].badge shouldBe ScheduleBadge.In("2h 0m")
        slots[2].badge shouldBe ScheduleBadge.Tomorrow("18:00")
        slots[3].badge shouldBe ScheduleBadge.Day("Sat", "16:00")
        val (from, to) = BrowseScheduleLogic.window(java.time.LocalDate.of(2027, 1, 13), zone)
        to - from shouldBe DAY * 7
    }

    private companion object {
        const val DAY = 86_400_000L
    }
}
