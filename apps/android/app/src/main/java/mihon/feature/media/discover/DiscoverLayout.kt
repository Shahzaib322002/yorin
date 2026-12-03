package mihon.feature.media.discover

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

/** The fixed Discover rows; each installed source adds a "Latest" row with the id `source:<sourceId>`. */
enum class DiscoverRow(val id: String) {
    FEATURED("featured"),
    CONTINUE("continue"),
    TRENDING("trending"),
    SEASON("season"),
    AIRING_TODAY("airing_today"),
    BECAUSE("because"),
    POPULAR("popular"),
    TOP_RATED("top_rated"),
    GENRES("genres"),
    ;

    companion object {
        fun of(id: String): DiscoverRow? = entries.firstOrNull { it.id == id }
    }
}

/** Order and visibility of Discover rows, as the user arranged them in Edit Discover. */
object DiscoverLayout {

    const val SOURCE_PREFIX = "source:"

    val defaultOrder: List<String> = DiscoverRow.entries.map { it.id }

    fun sourceRowId(sourceId: Long) = "$SOURCE_PREFIX$sourceId"

    fun sourceIdOf(rowId: String): Long? = rowId.removePrefix(SOURCE_PREFIX).takeIf { rowId.startsWith(SOURCE_PREFIX) }
        ?.toLongOrNull()

    /**
     * Every [available] row in the stored order. Rows the user never placed (new sources, rows added in an update)
     * go where the default order puts them relative to their neighbours, or at the end; rows that are gone drop out.
     */
    fun ordered(stored: List<String>, available: List<String>): List<String> {
        val known = stored.filter { it in available }.distinct().toMutableList()
        available.filter { it !in known }.forEach { id ->
            val defaultIndex = defaultOrder.indexOf(id)
            val before = if (defaultIndex > 0) defaultOrder.take(defaultIndex).lastOrNull { it in known } else null
            when {
                defaultIndex == 0 -> known.add(0, id)
                before != null -> known.add(known.indexOf(before) + 1, id)
                else -> known.add(id)
            }
        }
        return known
    }

    /** What Discover shows, top to bottom. */
    fun visible(stored: List<String>, hidden: Set<String>, available: List<String>): List<String> =
        ordered(stored, available).filter { it !in hidden }

    fun move(order: List<String>, from: Int, to: Int): List<String> {
        if (from !in order.indices || to !in order.indices || from == to) return order
        return order.toMutableList().apply { add(to, removeAt(from)) }
    }

    fun toggle(hidden: Set<String>, id: String): Set<String> = if (id in hidden) hidden - id else hidden + id

    fun encode(order: List<String>): String = order.joinToString(",")

    fun decode(raw: String): List<String> = raw.split(',').map(String::trim).filter(String::isNotEmpty)
}

@Inject
@SingleIn(AppScope::class)
class DiscoverPreferences(preferenceStore: PreferenceStore) {

    /** Row ids, comma-separated; empty means the default order. */
    val order: Preference<String> = preferenceStore.getString("pref_discover_order", "")

    val hidden: Preference<Set<String>> = preferenceStore.getStringSet("pref_discover_hidden", emptySet())

    /** AniList's adult titles in Discover, Schedule and search; off unless turned on. */
    val adult: Preference<Boolean> = preferenceStore.getBoolean("pref_discover_adult", false)

    /** 0 = Discover, 1 = Sources in Browse. */
    val browseSegment: Preference<Int> = preferenceStore.getInt("pref_discover_browse_segment", 0)

    /** Schedule's "My library" filter. */
    val scheduleLibraryOnly: Preference<Boolean> = preferenceStore.getBoolean("pref_schedule_library_only", false)

    /** `anilistId:episode` of each episode with a reminder. */
    val reminders: Preference<Set<String>> =
        preferenceStore.getStringSet(Preference.appStateKey("schedule_reminders"), emptySet())

    /** Whether the media onboarding sheet was shown, and the mode chip's coach mark. */
    val onboarded: Preference<Boolean> = preferenceStore.getBoolean(Preference.appStateKey("media_onboarded"), false)
    val chipCoachShown: Preference<Boolean> =
        preferenceStore.getBoolean(Preference.appStateKey("media_chip_coach"), false)

    fun resetLayout() {
        order.delete()
        hidden.delete()
    }
}
