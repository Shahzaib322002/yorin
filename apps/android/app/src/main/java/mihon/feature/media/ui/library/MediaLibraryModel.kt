package mihon.feature.media.ui.library

import mihon.feature.media.seasons.SeasonBadge
import mihon.feature.media.tracking.TrackBadge
import mihon.feature.media.ui.MediaLibrarySort
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.TvFilter
import mihon.feature.media.ui.recents.MediaUpdates
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaCategory
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.model.MediaKind

/** The default categories, seeded once; uncategorised entries land in the first three by their progress. */
enum class WatchStatus { WATCHING, PLAN_TO_WATCH, COMPLETED, ON_HOLD, DROPPED }

data class MediaLibraryEntry(
    val media: Media,
    val total: Int,
    val seen: Int,
    /** Unwatched episodes found after the first sync and the last watch: the "new episodes" badge. */
    val newEpisodes: Int,
    val lastWatched: Long,
    /** The episode Play continues with, if the user started this title and hasn't finished it. */
    val resume: MediaEpisode?,
    val started: Boolean,
    val categoryIds: List<Long>,
    /** The poster's tracker dot. */
    val trackBadge: TrackBadge? = null,
    /** "Continue S2 · E5" on a franchise card (Group anime seasons). */
    val seasonBadge: SeasonBadge? = null,
    /** The library entries a franchise card stands for, itself included; empty when not grouped. */
    val groupedIds: List<Long> = emptyList(),
) {
    val progress: Float get() = if (total == 0) 0f else seen.toFloat() / total

    val autoStatus: WatchStatus
        get() = when {
            total > 0 && seen >= total -> WatchStatus.COMPLETED
            started -> WatchStatus.WATCHING
            else -> WatchStatus.PLAN_TO_WATCH
        }
}

data class MediaLibraryTab(val category: MediaCategory, val entries: List<MediaLibraryEntry>)

object MediaLibraryGrouping {

    /** Episodes in watching order: season, then number, then the source's order. */
    fun ordered(episodes: List<MediaEpisode>): List<MediaEpisode> =
        episodes.sortedWith(compareBy({ it.seasonNumber }, { it.episodeNumber }, { -it.sourceOrder }))

    fun entry(
        media: Media,
        episodes: List<MediaEpisode>,
        history: List<MediaHistory>,
        categoryIds: List<Long>,
    ): MediaLibraryEntry {
        val list = ordered(episodes)
        val lastSeen = history.associate { it.episodeId to it.lastSeen }
        val seen = list.count { it.seen }
        val started = list.any { it.seen || it.positionMs > 0 } || history.isNotEmpty()
        val lastWatched = history.maxOfOrNull { it.lastSeen } ?: 0
        return MediaLibraryEntry(
            media = media,
            total = list.size,
            seen = seen,
            newEpisodes = MediaUpdates.newEpisodeCount(list, lastWatched),
            lastWatched = lastWatched,
            resume = resumeEpisode(list, lastSeen),
            started = started,
            categoryIds = categoryIds,
        )
    }

    /**
     * The episode to continue: the most recently played unfinished one, else the one after the last watched.
     * Null when nothing was started or everything is watched.
     */
    fun resumeEpisode(ordered: List<MediaEpisode>, lastSeen: Map<Long, Long> = emptyMap()): MediaEpisode? {
        val inProgress = ordered.filter { !it.seen && it.positionMs > 0 }
            .maxByOrNull { lastSeen[it.id] ?: 0 }
        if (inProgress != null) return inProgress
        val lastSeenIndex = ordered.indexOfLast { it.seen }
        if (lastSeenIndex < 0) return null
        return ordered.drop(lastSeenIndex + 1).firstOrNull { !it.seen }
    }

    fun matches(media: Media, mode: MediaMode, filter: TvFilter = TvFilter.ALL): Boolean {
        if (media.kind !in mode.kinds) return false
        if (mode != MediaMode.MOVIES_TV) return true
        return when (filter) {
            TvFilter.ALL -> true
            TvFilter.SHOWS -> media.kind == MediaKind.TV
            TvFilter.MOVIES -> media.kind == MediaKind.MOVIE
        }
    }

    /** Continue watching: started, unfinished entries, most recent first, without the ones the user [hidden]. */
    fun continueWatching(
        entries: List<MediaLibraryEntry>,
        limit: Int = 12,
        hidden: Map<Long, Long> = emptyMap(),
    ): List<MediaLibraryEntry> =
        ContinueWatchingHides.visible(entries.filter { it.resume != null && it.lastWatched > 0 }, hidden)
            .sortedByDescending { it.lastWatched }
            .take(limit)

    /**
     * One tab per category in order. An entry sits in its own categories; one without any goes to the status
     * category matching its progress. Without categories everything is one tab.
     */
    fun tabs(
        entries: List<MediaLibraryEntry>,
        categories: List<MediaCategory>,
        statusCategories: Map<WatchStatus, Long>,
        allLabel: String,
        sort: MediaLibrarySort = MediaLibrarySort.TITLE,
        descending: Boolean = false,
        title: (Media) -> String = Media::title,
    ): List<MediaLibraryTab> {
        if (categories.isEmpty()) {
            return listOf(
                MediaLibraryTab(MediaCategory(ALL_ID, allLabel, 0, 0), sorted(entries, sort, descending, title)),
            )
        }
        val known = categories.map { it.id }.toSet()
        val byCategory = mutableMapOf<Long, MutableList<MediaLibraryEntry>>()
        entries.forEach { entry ->
            val own = entry.categoryIds.filter { it in known }
            val targets = own.ifEmpty {
                listOfNotNull(statusCategories[entry.autoStatus]?.takeIf { it in known } ?: categories.first().id)
            }
            targets.forEach { byCategory.getOrPut(it) { mutableListOf() } += entry }
        }
        return categories.sortedBy { it.order }.map { category ->
            MediaLibraryTab(category, sorted(byCategory[category.id].orEmpty(), sort, descending, title))
        }
    }

    /**
     * Titles A–Z (by the shown [title]), most recently watched, most recently added, or most new episodes first;
     * [descending] flips it.
     */
    fun sorted(
        entries: List<MediaLibraryEntry>,
        sort: MediaLibrarySort,
        descending: Boolean,
        title: (Media) -> String = Media::title,
    ): List<MediaLibraryEntry> {
        val byTitle = compareBy<MediaLibraryEntry> { title(it.media).lowercase() }
        val comparator = when (sort) {
            MediaLibrarySort.TITLE -> byTitle
            MediaLibrarySort.LAST_WATCHED -> compareByDescending<MediaLibraryEntry> { it.lastWatched }.then(byTitle)
            MediaLibrarySort.DATE_ADDED -> compareByDescending<MediaLibraryEntry> { it.media.dateAdded }.then(byTitle)
            MediaLibrarySort.NEW_EPISODES -> compareByDescending<MediaLibraryEntry> { it.newEpisodes }.then(byTitle)
        }
        val ordered = entries.sortedWith(comparator)
        return if (descending) ordered.reversed() else ordered
    }

    /** Parses [MediaPreferences.statusCategories]. */
    fun parseStatusCategories(raw: Set<String>): Map<WatchStatus, Long> = raw.mapNotNull { item ->
        val status = WatchStatus.entries.firstOrNull { it.name == item.substringBefore('=') }
        val id = item.substringAfter('=', "").toLongOrNull()
        if (status != null && id != null) status to id else null
    }.toMap()

    fun formatStatusCategories(map: Map<WatchStatus, Long>): Set<String> =
        map.map { (status, id) -> "${status.name}=$id" }.toSet()

    const val ALL_ID = -1L
}

/** "S1·E5" or "E5"; whole numbers without a decimal point. */
fun episodeLabel(season: Double, number: Double): String {
    val episode = "E${formatNumber(number)}"
    return if (season > 0) "S${formatNumber(season)}·$episode" else episode
}

fun formatNumber(value: Double): String =
    if (value == Math.floor(value)) value.toLong().toString() else value.toString()

/** "12m" or "1h 5m" of what is left of [episode], or null when nothing is known. */
fun remainingText(positionMs: Long, durationMs: Long): String? {
    if (durationMs <= 0 || positionMs <= 0) return null
    val minutes = ((durationMs - positionMs).coerceAtLeast(0) / 60_000).coerceAtLeast(1)
    return if (minutes >= 60) "${minutes / 60}h ${minutes % 60}m" else "${minutes}m"
}
