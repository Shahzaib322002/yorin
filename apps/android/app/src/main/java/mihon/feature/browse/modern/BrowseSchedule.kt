package mihon.feature.browse.modern

import mihon.feature.media.discover.AiringEntry
import mihon.feature.media.discover.schedule.AiringStatus
import mihon.feature.media.discover.schedule.ScheduleModel
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Locale

/** The time badge on a Schedule cover. */
sealed interface ScheduleBadge {
    data object Live : ScheduleBadge

    /** Later today: "in 2h 14m". */
    data class In(val countdown: String) : ScheduleBadge

    data class Tomorrow(val time: String) : ScheduleBadge

    /** Later this week: "Sat 16:00". */
    data class Day(val day: String, val time: String) : ScheduleBadge
}

data class ScheduleSlot(val entry: AiringEntry, val badge: ScheduleBadge) {
    val isLive: Boolean get() = badge == ScheduleBadge.Live
}

/** The Schedule shelf's order and badges, kept pure for tests. */
object BrowseScheduleLogic {

    const val LIMIT = 30

    /** From the start of today to seven days later, in epoch milliseconds. */
    fun window(today: LocalDate, zone: ZoneId): Pair<Long, Long> =
        today.atStartOfDay(zone).toInstant().toEpochMilli() to
            today.plusDays(7).atStartOfDay(zone).toInstant().toEpochMilli()

    /** Today's episodes still to come (live ones first, in time order), then the rest of the week by air time. */
    fun slots(entries: List<AiringEntry>, nowMs: Long, zone: ZoneId, locale: Locale): List<ScheduleSlot> {
        val today = Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
        val endOfToday = ScheduleModel.bounds(today, zone).second
        val upcoming = entries
            .filter { ScheduleModel.status(it.airingAtMs, nowMs) != AiringStatus.AIRED }
            .sortedBy { it.airingAtMs }
        val (todays, later) = upcoming.partition { it.airingAtMs < endOfToday }
        return (todays + later).take(LIMIT).map { ScheduleSlot(it, badge(it.airingAtMs, nowMs, zone, locale)) }
    }

    fun badge(airingAtMs: Long, nowMs: Long, zone: ZoneId, locale: Locale): ScheduleBadge {
        if (ScheduleModel.status(airingAtMs, nowMs) == AiringStatus.LIVE) return ScheduleBadge.Live
        val at = Instant.ofEpochMilli(airingAtMs).atZone(zone)
        val today = Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
        val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).format(at)
        return when (at.toLocalDate()) {
            today -> ScheduleModel.countdown(airingAtMs, nowMs)?.let(ScheduleBadge::In) ?: ScheduleBadge.Live
            today.plusDays(1) -> ScheduleBadge.Tomorrow(time)
            else -> ScheduleBadge.Day(at.dayOfWeek.getDisplayName(TextStyle.SHORT, locale), time)
        }
    }
}
