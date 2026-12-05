package mihon.feature.trackerimport

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import mihon.feature.tracklibrary.TitleMatcher

enum class ImportKind { MANGA, ANIME, MOVIES_TV }

/** A list status as the import groups it; rereading / rewatching counts as current. */
enum class ImportStatus { CURRENT, PLANNING, COMPLETED, PAUSED, DROPPED }

enum class ImportOutcome { ADDED, LINKED, NOT_FOUND }

/** One title to import: the same entry from every tracker that lists it ([entries] maps tracker id → entry). */
data class ImportItem(
    val kind: ImportKind,
    val status: ImportStatus,
    val title: String,
    val titles: List<String>,
    val progress: Int,
    val entries: Map<Long, AnimeListEntry>,
) {
    /** The AniList entry when AniList lists it: its id is what the anime catalog matches by. */
    val anilistId: Long? get() = entries[ANILIST]?.remoteId

    val malId: Long? get() = entries.values.firstNotNullOfOrNull { it.malId } ?: entries[MAL]?.remoteId

    companion object {
        const val MAL = 1L
        const val ANILIST = 2L
    }
}

data class ImportResult(val kind: ImportKind, val title: String, val outcome: ImportOutcome)

/** The pure rules behind Settings › Tracking › Import from trackers. */
object TrackerImportRules {

    fun status(status: AnimeStatus): ImportStatus = when (status) {
        AnimeStatus.WATCHING, AnimeStatus.REWATCHING -> ImportStatus.CURRENT
        AnimeStatus.PLAN_TO_WATCH -> ImportStatus.PLANNING
        AnimeStatus.COMPLETED -> ImportStatus.COMPLETED
        AnimeStatus.ON_HOLD -> ImportStatus.PAUSED
        AnimeStatus.DROPPED -> ImportStatus.DROPPED
    }

    /** MyAnimeList's list status names (the same for manga and anime lists). */
    fun malStatus(name: String?, repeating: Boolean): AnimeStatus = when {
        repeating -> AnimeStatus.REWATCHING
        name == "completed" -> AnimeStatus.COMPLETED
        name == "on_hold" -> AnimeStatus.ON_HOLD
        name == "dropped" -> AnimeStatus.DROPPED
        name == "plan_to_read" || name == "plan_to_watch" -> AnimeStatus.PLAN_TO_WATCH
        else -> AnimeStatus.WATCHING
    }

    /** The manga category an imported entry goes into; made when missing. */
    fun mangaCategory(status: ImportStatus): String = when (status) {
        ImportStatus.CURRENT -> "Reading"
        ImportStatus.PLANNING -> "Plan to read"
        ImportStatus.COMPLETED -> "Completed"
        ImportStatus.PAUSED -> "Paused"
        ImportStatus.DROPPED -> "Dropped"
    }

    /** How far along a status is, so merging two trackers' entries never moves one back. */
    private fun rank(status: ImportStatus): Int = when (status) {
        ImportStatus.PLANNING -> 0
        ImportStatus.DROPPED -> 1
        ImportStatus.PAUSED -> 2
        ImportStatus.CURRENT -> 3
        ImportStatus.COMPLETED -> 4
    }

    /**
     * Merges the lists of several trackers into one item per title: entries agreeing on the MAL id, an external id
     * (IMDb / TMDB) or the normalized title are the same title. The merged item keeps the furthest status and the
     * highest progress.
     */
    fun dedupe(kind: ImportKind, lists: Map<Long, List<AnimeListEntry>>): List<ImportItem> {
        val groups = mutableListOf<MutableMap<Long, AnimeListEntry>>()
        val byKey = mutableMapOf<String, MutableMap<Long, AnimeListEntry>>()
        lists.forEach { (trackerId, entries) ->
            entries.forEach { entry ->
                val keys = keys(trackerId, entry)
                val group = keys.firstNotNullOfOrNull { key -> byKey[key]?.takeIf { trackerId !in it } }
                    ?: mutableMapOf<Long, AnimeListEntry>().also(groups::add)
                group[trackerId] = entry
                keys.forEach { byKey.putIfAbsent(it, group) }
            }
        }
        return groups.map { group ->
            val entries = group.toMap()
            val main = entries[ImportItem.ANILIST] ?: entries.values.first()
            ImportItem(
                kind = kind,
                status = entries.values.map { status(it.status) }.maxBy(::rank),
                title = main.title,
                titles = entries.values.flatMap {
                    listOf(it.title) + it.altTitles
                }.filter { it.isNotBlank() }.distinct(),
                progress = entries.values.maxOf { it.progress },
                entries = entries,
            )
        }
    }

    private fun keys(trackerId: Long, entry: AnimeListEntry): List<String> = buildList {
        (entry.malId ?: entry.remoteId.takeIf { trackerId == ImportItem.MAL })?.let { add("mal:$it") }
        entry.externalIds["imdb"]?.takeIf { it.isNotBlank() }?.let { add("imdb:$it") }
        entry.externalIds["tmdb"]?.takeIf { it.isNotBlank() }?.let { add("tmdb:${entry.kind}:$it") }
        TitleMatcher.tokens(entry.title).joinToString("").takeIf { it.isNotEmpty() }
            ?.let { add("title:${entry.kind}:$it") }
    }

    /** Counts per status, for the preview. */
    fun counts(items: List<ImportItem>): Map<ImportStatus, Int> =
        items.groupingBy { it.status }.eachCount()

    /** The index of the candidate (its titles, main first) that best and strongly matches [ours], or null. */
    fun bestMatch(ours: List<String>, candidates: List<List<String>>): Int? = candidates
        .mapIndexed { index, titles -> index to TitleMatcher.score(ours, titles) }
        .filter { (_, score) -> TitleMatcher.isStrong(score) }
        .maxByOrNull { (_, score) -> score }
        ?.first

    /** The unread chapters (id to number) a list progress of [progress] chapters covers. */
    fun chaptersToMarkRead(chapters: List<Triple<Long, Double, Boolean>>, progress: Int): List<Long> =
        if (progress <= 0) {
            emptyList()
        } else {
            chapters.filter { (_, number, read) -> !read && number >= 0 && number <= progress }.map { it.first }
        }
}
