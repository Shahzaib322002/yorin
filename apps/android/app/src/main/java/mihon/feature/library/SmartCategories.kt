package mihon.feature.library

import androidx.compose.runtime.Immutable
import dev.icerock.moko.resources.StringResource
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.domain.library.model.LibraryManga
import tachiyomi.domain.library.model.LibrarySort
import tachiyomi.i18n.MR
import tachiyomi.source.local.isLocal
import java.util.UUID
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant

/**
 * A category the library fills on its own: every series matching all (or any) of its rules. Series can't be put
 * in one by hand. The same model, rule names and JSON as the iOS app's `SmartCategory`.
 */
@Immutable
data class SmartCategory(
    val id: String = newId(),
    val name: String,
    /** All rules must match, or any one of them. */
    val matchAll: Boolean = true,
    val rules: List<SmartRule>,
    /** The category's own sort ([LibrarySort.serialize]); empty follows the library sort. */
    val sort: String = "",
    /** Kept, but left out of the library tabs and of the Default coverage check. */
    val hidden: Boolean = false,
) {
    /**
     * Smart categories show in the library as categories with negative IDs, stable per category (an FNV-1a hash
     * of its ID, as on iOS) so the selected tab survives reordering and renaming.
     */
    val groupId: Long
        get() {
            var hash = 0xCBF29CE484222325uL
            for (byte in id.encodeToByteArray()) {
                hash = (hash xor byte.toUByte().toULong()) * 0x100000001B3uL
            }
            return -(hash and 0xFFFFFFFFFFFFuL).toLong() - 1
        }

    val displayName: String get() = "$MARKER $name"

    /** The category's own sort, or null to follow the library's. Sort codes from other apps aren't read. */
    val librarySort: LibrarySort?
        get() = sort.takeIf { ',' in it }?.let(LibrarySort::deserialize)

    companion object {
        const val MARKER = "✨"

        /** Upper case, like the iOS app's UUID strings. */
        fun newId(): String = UUID.randomUUID().toString().uppercase()
    }
}

/** One condition of a smart category. [value] holds a count, days, source ID or status; [text] a genre or category. */
@Immutable
data class SmartRule(val kind: Kind, val value: Long = kind.defaultValue, val text: String = "") {

    /** [raw] is the stored name, shared with the iOS app. */
    enum class Kind(val raw: String, val title: StringResource, val defaultValue: Long = 0) {
        UnreadAtLeast("unreadAtLeast", MR.strings.smart_rule_unread_at_least, 10),
        HasUnread("hasUnread", MR.strings.smart_rule_has_unread),
        GenreIs("genreIs", MR.strings.smart_rule_genre_is),
        GenreIsNot("genreIsNot", MR.strings.smart_rule_genre_is_not),
        SourceIs("sourceIs", MR.strings.smart_rule_source_is),
        TrackerStatus("trackerStatus", MR.strings.smart_rule_tracker_status, TrackBadge.Reading.ordinal.toLong()),
        SourceStatus("sourceStatus", MR.strings.smart_rule_source_status, 1),
        UpdatedWithin("updatedWithin", MR.strings.smart_rule_updated_within, 7),
        LastReadWithin("lastReadWithin", MR.strings.smart_rule_last_read_within, 14),
        LastReadOlderThan("lastReadOlderThan", MR.strings.smart_rule_last_read_older_than, 30),
        Downloaded("downloaded", MR.strings.smart_rule_downloaded),
        InCategory("inCategory", MR.strings.smart_rule_in_category),
        ;

        val takesDays: Boolean get() = this == UpdatedWithin || this == LastReadWithin || this == LastReadOlderThan
    }

    companion object {
        /** Publishing statuses a source reports (`SManga`), in picker order. */
        val sourceStatuses: List<Pair<Long, StringResource>> = listOf(
            1L to MR.strings.ongoing,
            2L to MR.strings.completed,
            4L to MR.strings.publishing_finished,
            6L to MR.strings.on_hiatus,
            5L to MR.strings.cancelled,
            3L to MR.strings.licensed,
            0L to MR.strings.unknown,
        )
    }
}

/** What rules are checked against besides the series. [trackStatuses] holds each series' statuses on any tracker. */
data class SmartRuleContext(
    val now: Instant,
    val downloadedIds: Set<Long> = emptySet(),
    val trackStatuses: Map<Long, Set<TrackBadge>> = emptyMap(),
    val categoryNames: Map<Long, String> = emptyMap(),
)

/** Starting points offered when creating a smart category. */
enum class SmartPreset(val title: StringResource, val description: StringResource) {
    BingeReady(MR.strings.smart_preset_binge, MR.strings.smart_preset_binge_info),
    FinishedOnTracker(MR.strings.smart_preset_finished, MR.strings.smart_preset_finished_info),
    UpdatedThisWeek(MR.strings.smart_preset_updated, MR.strings.smart_preset_updated_info),
    Stalled(MR.strings.smart_preset_stalled, MR.strings.smart_preset_stalled_info),
    ;

    fun rules(stalledDays: Int = 30): List<SmartRule> = when (this) {
        BingeReady -> listOf(SmartRule(SmartRule.Kind.UnreadAtLeast, 10))
        FinishedOnTracker -> listOf(SmartRule(SmartRule.Kind.TrackerStatus, TrackBadge.Completed.ordinal.toLong()))
        UpdatedThisWeek -> listOf(SmartRule(SmartRule.Kind.UpdatedWithin, 7))
        Stalled -> listOf(
            SmartRule(SmartRule.Kind.HasUnread),
            SmartRule(SmartRule.Kind.LastReadOlderThan, stalledDays.toLong()),
        )
    }
}

object SmartCategoryLogic {

    fun matches(item: LibraryManga, category: SmartCategory, context: SmartRuleContext): Boolean {
        if (category.rules.isEmpty()) return false
        return if (category.matchAll) {
            category.rules.all { matches(item, it, context) }
        } else {
            category.rules.any { matches(item, it, context) }
        }
    }

    fun matches(item: LibraryManga, rule: SmartRule, context: SmartRuleContext): Boolean = when (rule.kind) {
        SmartRule.Kind.UnreadAtLeast -> item.unreadCount >= rule.value
        SmartRule.Kind.HasUnread -> item.unreadCount > 0
        SmartRule.Kind.GenreIs -> hasGenre(item, rule.text)
        SmartRule.Kind.GenreIsNot -> !hasGenre(item, rule.text)
        SmartRule.Kind.SourceIs -> item.manga.source == rule.value
        SmartRule.Kind.TrackerStatus ->
            context.trackStatuses[item.id].orEmpty().any { it.ordinal.toLong() == rule.value }
        SmartRule.Kind.SourceStatus -> item.manga.status == rule.value
        SmartRule.Kind.UpdatedWithin -> {
            val latest = listOfNotNull(item.manga.lastUpdate, item.chapterFetchedAt).maxOrNull()
            latest != null && latest.toEpochMilliseconds() > 0 &&
                context.now - latest <= rule.value.days
        }
        SmartRule.Kind.LastReadWithin -> {
            val lastRead = item.lastRead?.takeIf { it.toEpochMilliseconds() > 0 }
            lastRead != null && context.now - lastRead <= rule.value.days
        }
        SmartRule.Kind.LastReadOlderThan -> {
            val lastRead = item.lastRead?.takeIf { it.toEpochMilliseconds() > 0 }
            lastRead != null && context.now - lastRead > rule.value.days
        }
        // Local series are always on the device
        SmartRule.Kind.Downloaded -> item.manga.isLocal() || item.id in context.downloadedIds
        SmartRule.Kind.InCategory -> {
            val wanted = normalized(rule.text)
            item.categories.any { id -> context.categoryNames[id]?.let(::normalized) == wanted }
        }
    }

    private fun normalized(text: String) = text.trim().lowercase()

    fun genres(item: LibraryManga): List<String> = item.manga.genre.orEmpty()
        .flatMap { it.split(',') }
        .map(::normalized)
        .filter { it.isNotEmpty() }

    private fun hasGenre(item: LibraryManga, genre: String): Boolean {
        val wanted = normalized(genre)
        return wanted.isNotEmpty() && wanted in genres(item)
    }

    /** The series of each smart category not [SmartCategory.hidden], in the user's order. */
    fun groups(
        items: List<LibraryManga>,
        smart: List<SmartCategory>,
        context: SmartRuleContext,
    ): List<Pair<SmartCategory, List<Long>>> = smart.filterNot { it.hidden }.map { category ->
        category to items.filter { matches(it, category, context) }.map { it.id }
    }

    /**
     * Whether Default hides: only with [enabled], at least one shown smart category with rules, and every series
     * in Default ([defaultIds], after the library's filters and search) in one of them.
     */
    fun hidesDefault(
        enabled: Boolean,
        defaultIds: Collection<Long>,
        groups: List<Pair<SmartCategory, List<Long>>>,
    ): Boolean {
        if (!enabled) return false
        val covering = groups.filter { (category, _) -> !category.hidden && category.rules.isNotEmpty() }
        if (covering.isEmpty()) return false
        val covered = covering.flatMapTo(HashSet()) { it.second }
        return defaultIds.all { it in covered }
    }
}

/** The smart categories' JSON, read leniently so a newer build's rule kinds or fields don't lose the list. */
object SmartCategoryJson {

    private val json = Json { ignoreUnknownKeys = true }

    fun decode(raw: String?): List<SmartCategory> {
        if (raw.isNullOrBlank()) return emptyList()
        val array = runCatching { json.parseToJsonElement(raw).jsonArray }.getOrNull() ?: return emptyList()
        return array.mapNotNull { element -> runCatching { decodeCategory(element.jsonObject) }.getOrNull() }
    }

    private fun decodeCategory(obj: JsonObject): SmartCategory? {
        val id = obj["id"]?.jsonPrimitive?.contentOrNull ?: return null
        val name = obj["name"]?.jsonPrimitive?.contentOrNull ?: return null
        val rules = (obj["rules"] as? JsonArray).orEmpty().mapNotNull { element ->
            val rule = element as? JsonObject ?: return@mapNotNull null
            val kindName = rule["kind"]?.jsonPrimitive?.contentOrNull
            val kind = SmartRule.Kind.entries.find { it.raw == kindName } ?: return@mapNotNull null
            SmartRule(
                kind = kind,
                value = rule["value"]?.jsonPrimitive?.longOrNull ?: 0,
                text = rule["text"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            )
        }
        return SmartCategory(
            id = id,
            name = name,
            matchAll = obj["matchAll"]?.jsonPrimitive?.booleanOrNull ?: true,
            rules = rules,
            sort = obj["sort"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            hidden = obj["hidden"]?.jsonPrimitive?.booleanOrNull ?: false,
        )
    }

    fun encode(categories: List<SmartCategory>): String = JsonArray(
        categories.map { category ->
            JsonObject(
                mapOf(
                    "hidden" to JsonPrimitive(category.hidden),
                    "id" to JsonPrimitive(category.id),
                    "matchAll" to JsonPrimitive(category.matchAll),
                    "name" to JsonPrimitive(category.name),
                    "rules" to JsonArray(
                        category.rules.map { rule ->
                            JsonObject(
                                mapOf(
                                    "kind" to JsonPrimitive(rule.kind.raw),
                                    "text" to JsonPrimitive(rule.text),
                                    "value" to JsonPrimitive(rule.value),
                                ),
                            )
                        },
                    ),
                    "sort" to JsonPrimitive(category.sort),
                ),
            )
        },
    ).toString()
}

@Inject
@SingleIn(AppScope::class)
class SmartCategoryPreferences(preferenceStore: PreferenceStore) {

    /** The smart categories as JSON, in the user's order. */
    val raw: Preference<String> = preferenceStore.getString(KEY, "")

    /** A local display preference: never synced, and no series' categories change. */
    val hideCoveredDefault: Preference<Boolean> = preferenceStore.getBoolean("library_hide_covered_default", false)

    fun get(): List<SmartCategory> = SmartCategoryJson.decode(raw.get())

    fun changes(): Flow<List<SmartCategory>> = raw.changes().map(SmartCategoryJson::decode).distinctUntilChanged()

    fun find(groupId: Long): SmartCategory? = if (groupId >= 0) null else get().find { it.groupId == groupId }

    /** Adds [category], or replaces the one with its ID. */
    fun save(category: SmartCategory) {
        val current = get()
        val index = current.indexOfFirst { it.id == category.id }
        store(if (index < 0) current + category else current.toMutableList().apply { set(index, category) })
    }

    fun delete(id: String) = store(get().filterNot { it.id == id })

    fun move(from: Int, to: Int) {
        val current = get().toMutableList()
        if (from !in current.indices || to !in current.indices) return
        current.add(to, current.removeAt(from))
        store(current)
    }

    fun setHidden(id: String, hidden: Boolean) {
        get().find { it.id == id }?.let { save(it.copy(hidden = hidden)) }
    }

    fun setSort(groupId: Long, sort: LibrarySort?) {
        find(groupId)?.let { save(it.copy(sort = sort?.serialize().orEmpty())) }
    }

    private fun store(categories: List<SmartCategory>) = raw.set(SmartCategoryJson.encode(categories))

    companion object {
        const val KEY = "library_smart_categories"
    }
}
