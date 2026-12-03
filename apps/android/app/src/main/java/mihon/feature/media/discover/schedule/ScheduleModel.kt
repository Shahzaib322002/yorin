package mihon.feature.media.discover.schedule

import mihon.feature.media.core.AniListAiring
import mihon.feature.media.discover.AiringEntry
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

/** The parts of a day the timeline groups episodes into. */
enum class DayPart { MORNING, AFTERNOON, EVENING }

enum class AiringStatus { UPCOMING, LIVE, AIRED }

object ScheduleModel {

    const val LIVE_WINDOW_MS = 30 * 60_000L

    /** The strip: yesterday, today and the five days after. */
    fun week(today: LocalDate): List<LocalDate> = (-1L..5L).map { today.plusDays(it) }

    /** Start and end of [day] in epoch milliseconds. */
    fun bounds(day: LocalDate, zone: ZoneId): Pair<Long, Long> {
        fun startOf(date: LocalDate) = date.atStartOfDay(zone).toInstant().toEpochMilli()
        return startOf(day) to startOf(day.plusDays(1))
    }

    fun part(time: LocalTime): DayPart = when {
        time.hour < 12 -> DayPart.MORNING
        time.hour < 18 -> DayPart.AFTERNOON
        else -> DayPart.EVENING
    }

    /**
     * The day's episodes in time order, grouped into parts of the day (empty parts left out). With [libraryOnly], only
     * titles whose AniList id is in [library].
     */
    fun group(
        entries: List<AiringEntry>,
        zone: ZoneId,
        libraryOnly: Boolean,
        library: Set<Int>,
    ): List<Pair<DayPart, List<AiringEntry>>> = entries
        .filter { !libraryOnly || it.media.id in library }
        .sortedBy { it.airingAtMs }
        .groupBy { part(Instant.ofEpochMilli(it.airingAtMs).atZone(zone).toLocalTime()) }
        .toSortedMap()
        .map { (part, list) -> part to list }

    /** Live from the moment it airs until [LIVE_WINDOW_MS] later. */
    fun status(airingAtMs: Long, now: Long): AiringStatus = when {
        now < airingAtMs -> AiringStatus.UPCOMING
        now - airingAtMs < LIVE_WINDOW_MS -> AiringStatus.LIVE
        else -> AiringStatus.AIRED
    }

    /** "2h 14m" until it airs, or null once it has. */
    fun countdown(airingAtMs: Long, now: Long): String? =
        if (now < airingAtMs) AniListAiring.countdown(airingAtMs - now) else null

    /**
     * The list position (one header per part, then its rows) of the first episode that is live or still to come, to
     * open today's timeline there; null when everything has aired.
     */
    fun firstUpcomingIndex(groups: List<Pair<DayPart, List<AiringEntry>>>, now: Long): Int? {
        var index = 0
        groups.forEach { (_, entries) ->
            index++
            entries.forEach { entry ->
                if (status(entry.airingAtMs, now) != AiringStatus.AIRED) return (index - 1).coerceAtLeast(0)
                index++
            }
        }
        return null
    }

    fun reminderKey(entry: AiringEntry) = "${entry.media.id}:${entry.episode}"
}
