package mihon.feature.browse.modern

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import mihon.feature.media.ui.MediaMode

/**
 * Which Browse the user picked: Traditional is the source list (manga) and Discover · Sources (media), Modern the
 * page of shelves. Stored under `pref_browse_style` (docs/browse-modern.md in the Yorin monorepo).
 */
enum class BrowseStyle(val key: String) {
    TRADITIONAL("traditional"),
    MODERN("modern"),
    ;

    companion object {
        fun of(key: String?): BrowseStyle = entries.firstOrNull { it.key == key } ?: TRADITIONAL
    }
}

/** How big the covers on Modern's shelves are, in dp: a 2:3 cover's width and a wide card's width. */
enum class BrowseCoverSize(val key: String, val posterWidth: Int, val wideWidth: Int) {
    COMPACT("compact", 96, 220),
    REGULAR("regular", 118, 264),
    LARGE("large", 148, 312),
    ;

    /** Continue uses one size smaller. */
    fun smaller(): BrowseCoverSize = entries[(ordinal - 1).coerceAtLeast(0)]

    companion object {
        fun of(key: String?): BrowseCoverSize? = entries.firstOrNull { it.key == key }
    }
}

/** A shelf item: the cover alone, the cover with its title, or a wide card with the art behind the title. */
enum class BrowseCardStyle(val key: String) {
    COVER("cover"),
    COVER_TITLE("cover_title"),
    WIDE("wide"),
    ;

    companion object {
        fun of(key: String?): BrowseCardStyle? = entries.firstOrNull { it.key == key }
    }
}

/** Section ids of Modern Browse; they match the iOS app's so a layout means the same on both. */
object BrowseSection {
    /** The search field: always first, not a section. Older layouts that list it are migrated. */
    const val SEARCH = "search"
    const val SCHEDULE = "schedule"
    const val CONTINUE = "continue"
    const val PINNED_SOURCES = "pinned_sources"

    /** Where the mode's dynamic shelves go when the user hasn't placed them. */
    const val SHELVES = "*shelves*"
    const val ALL_SOURCES = "all_sources"
    const val SOURCE_PREFIX = "source:"

    /** The hero isn't a section: its switch is the layout's `hero`. */
    const val HERO = "hero"

    fun sourceShelf(sourceId: Long) = "$SOURCE_PREFIX$sourceId"

    fun sourceIdOf(id: String): Long? = if (id.startsWith(SOURCE_PREFIX)) {
        id.removePrefix(SOURCE_PREFIX).toLongOrNull()
    } else {
        null
    }

    /** Sections under the search field and the hero, top to bottom by default; [SHELVES] marks the dynamic ones. */
    fun defaultOrder(mode: MediaMode): List<String> = when (mode) {
        MediaMode.MANGA -> listOf(CONTINUE, PINNED_SOURCES, SHELVES, ALL_SOURCES)
        MediaMode.ANIME -> listOf(
            CONTINUE, PINNED_SOURCES, "trending", SCHEDULE, "season", "because", "popular", "top_rated", "genres",
            SHELVES, ALL_SOURCES,
        )
        MediaMode.MOVIES_TV -> listOf(CONTINUE, PINNED_SOURCES, "recommended", SHELVES, "genres", ALL_SOURCES)
    }

    /** Ids older layouts stored that mean something else now. */
    val renamed: Map<String, String> = mapOf("airing_today" to SCHEDULE)

    fun fixed(mode: MediaMode): List<String> = defaultOrder(mode).filter { it != SHELVES }
}

/** The key of a mode in `pref_browse_layout_<mode>`. */
val MediaMode.layoutKey: String
    get() = when (this) {
        MediaMode.MANGA -> "manga"
        MediaMode.ANIME -> "anime"
        MediaMode.MOVIES_TV -> "moviesTV"
    }

/**
 * One mode's Modern Browse settings, stored as JSON under `pref_browse_layout_<mode>`. Decoding is lenient: a
 * missing or unknown key or value falls back to its default, and one bad key never loses the others.
 */
data class BrowseLayout(
    /** Section ids in the user's order; empty means the default order. */
    val order: List<String> = emptyList(),
    /** Only explicit choices; a section without an entry uses its default. */
    val visibility: Map<String, Boolean> = emptyMap(),
    val coverSize: BrowseCoverSize = BrowseCoverSize.REGULAR,
    val cardStyle: BrowseCardStyle = BrowseCardStyle.COVER_TITLE,
    val hero: Boolean = true,
    /** Manga source shelves that show Latest instead of Popular. */
    val latestShelves: Set<String> = emptySet(),
    /** Pinned anime sources / add-ons in pin order (manga uses Browse's own pins). */
    val pinned: List<String> = emptyList(),
) {

    fun encode(): String = buildJsonObject {
        putJsonArray("order") { order.forEach { add(JsonPrimitive(it)) } }
        putJsonObject("visibility") { visibility.forEach { (id, shown) -> put(id, shown) } }
        put("cover_size", coverSize.key)
        put("card_style", cardStyle.key)
        put("hero", hero)
        putJsonArray("latest_shelves") { latestShelves.sorted().forEach { add(JsonPrimitive(it)) } }
        putJsonArray("pinned") { pinned.forEach { add(JsonPrimitive(it)) } }
    }.toString()

    companion object {
        val Default = BrowseLayout()

        fun decode(raw: String): BrowseLayout {
            val json = runCatching { Json.parseToJsonElement(raw) as? JsonObject }.getOrNull() ?: return Default
            fun strings(key: String): List<String>? = (json[key] as? JsonArray)
                ?.mapNotNull { (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content }
            fun string(key: String): String? = (json[key] as? JsonPrimitive)?.contentOrNull
            return BrowseLayout(
                order = strings("order").orEmpty(),
                visibility = (json["visibility"] as? JsonObject)
                    ?.mapNotNull { (id, value) -> (value as? JsonPrimitive)?.booleanOrNull?.let { id to it } }
                    ?.toMap()
                    .orEmpty(),
                coverSize = BrowseCoverSize.of(string("cover_size")) ?: BrowseCoverSize.REGULAR,
                cardStyle = BrowseCardStyle.of(string("card_style")) ?: BrowseCardStyle.COVER_TITLE,
                hero = (json["hero"] as? JsonPrimitive)?.booleanOrNull ?: true,
                latestShelves = strings("latest_shelves").orEmpty().toSet(),
                pinned = strings("pinned").orEmpty(),
            )
        }
    }
}

/** A tile of the pinned strip or the sources grid, as the language badge rule sees it. */
data class SourceTile(val id: String, val name: String, val lang: String?)

/** The rules behind Modern Browse's sections, kept apart from Compose so they're unit tested. */
object BrowseLayoutLogic {

    /**
     * Every available section in the user's order. Sections the user never placed go right after their closest
     * predecessor in the default order (wherever the user moved that one), dynamic shelves at the [BrowseSection.SHELVES]
     * slot in [available] order, or first when nothing precedes them. Stored ids that aren't available drop out.
     */
    fun ordered(stored: List<String>, available: List<String>, defaults: List<String>): List<String> {
        val result = mutableListOf<String>()
        stored.forEach { if (it in available && it !in result) result += it }
        val slot = defaults.indexOf(BrowseSection.SHELVES).let { if (it < 0) defaults.size else it }.toDouble()
        val positions = available.withIndex().associate { (index, id) -> id to index }
        fun rank(id: String): Double {
            val index = defaults.indexOf(id)
            if (index >= 0) return index.toDouble()
            return slot + (positions[id] ?: 0).toDouble() / (available.size.coerceAtLeast(1) + 1)
        }
        available.forEach { id ->
            if (id in result) return@forEach
            val own = rank(id)
            val previous = result.indices.filter { rank(result[it]) < own }.maxByOrNull { rank(result[it]) }
            result.add(previous?.plus(1) ?: 0, id)
        }
        return result
    }

    fun isVisible(id: String, layout: BrowseLayout, defaultVisible: (String) -> Boolean): Boolean =
        layout.visibility[id] ?: defaultVisible(id)

    /** What the page shows, top to bottom. */
    fun visible(
        layout: BrowseLayout,
        available: List<String>,
        defaults: List<String>,
        defaultVisible: (String) -> Boolean,
    ): List<String> = ordered(layout.order, available, defaults).filter { isVisible(it, layout, defaultVisible) }

    /** Manga sources with a shelf until the user picks: pinned ones, then the last used, at most three; else two. */
    fun defaultMangaShelves(sources: List<Long>, pinned: Set<String>, lastUsed: Long): List<Long> {
        val picked = sources.filter { it.toString() in pinned }.toMutableList()
        if (lastUsed in sources && lastUsed !in picked) picked += lastUsed
        return (picked.ifEmpty { sources.take(2) }).take(3)
    }

    fun move(ids: List<String>, from: Int, to: Int): List<String> {
        if (from !in ids.indices || to !in ids.indices || from == to) return ids
        return ids.toMutableList().apply { add(to, removeAt(from)) }
    }

    /** Drops ids that no longer exist, so the stored JSON doesn't grow forever. */
    fun pruned(layout: BrowseLayout, known: Set<String>): BrowseLayout = layout.copy(
        order = layout.order.filter { it in known },
        visibility = layout.visibility.filterKeys { it in known },
        latestShelves = layout.latestShelves.filterTo(mutableSetOf()) { it in known },
        pinned = layout.pinned.filter { it in known },
    )

    /**
     * A stored layout in today's terms: `search` is no longer a section and renamed ids take their new names,
     * keeping their place and visibility. Idempotent.
     */
    fun migrated(layout: BrowseLayout): BrowseLayout {
        fun rename(id: String) = BrowseSection.renamed[id] ?: id
        val order = layout.order.map(::rename).filter { it != BrowseSection.SEARCH }.distinct()
        val visibility = layout.visibility
            .filterKeys { it != BrowseSection.SEARCH }
            .entries
            .associate { (id, shown) -> rename(id) to shown }
        return layout.copy(order = order, visibility = visibility)
    }

    /**
     * The Try Modern hint: on Traditional, from the third launch with a Browse visit, never within a day of
     * installing, and only during one visit ([shownAtVisit] is the visit it first showed in, 0 before).
     */
    fun showsHint(
        style: BrowseStyle,
        dismissed: Boolean,
        visits: Int,
        shownAtVisit: Int,
        installedAtMs: Long?,
        nowMs: Long,
    ): Boolean {
        if (style != BrowseStyle.TRADITIONAL || dismissed || visits < 3) return false
        if (shownAtVisit != 0 && shownAtVisit != visits) return false
        return installedAtMs == null || nowMs - installedAtMs >= DAY_MS
    }

    /** A language badge for tiles whose name another tile shares ("Pepper&Carrot" EN and FR); none for the rest. */
    fun languageBadges(tiles: List<SourceTile>): Map<String, String> {
        val counts = tiles.groupingBy { it.name.lowercase() }.eachCount()
        return tiles
            .filter { (counts[it.name.lowercase()] ?: 0) > 1 && !it.lang.isNullOrEmpty() }
            .associate { it.id to if (it.lang == "all") "MULTI" else it.lang!!.uppercase() }
    }

    fun togglePin(id: String, pinned: List<String>): List<String> = if (id in pinned) pinned - id else pinned + id

    private const val DAY_MS = 24 * 3_600_000L
}
