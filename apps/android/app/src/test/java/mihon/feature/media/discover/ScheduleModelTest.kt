package mihon.feature.media.discover

import io.kotest.matchers.shouldBe
import mihon.feature.media.discover.schedule.AiringStatus
import mihon.feature.media.discover.schedule.DayPart
import mihon.feature.media.discover.schedule.ScheduleModel
import org.junit.jupiter.api.Test
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

class ScheduleModelTest {

    private val zone: ZoneId = ZoneOffset.UTC
    private val day = LocalDate.of(2026, 11, 29)
    private fun at(hour: Int, minute: Int = 0) =
        day.atTime(hour, minute).atZone(zone).toInstant().toEpochMilli()

    private fun entry(id: Int, mediaId: Int, hour: Int) =
        AiringEntry(id, 1, at(hour), CatalogMedia(id = mediaId, romaji = "T$mediaId"))

    @Test
    fun `groups a day into morning, afternoon and evening in time order`() {
        val entries = listOf(entry(1, 10, 20), entry(2, 11, 9), entry(3, 12, 13), entry(4, 13, 7))
        val groups = ScheduleModel.group(entries, zone, libraryOnly = false, library = emptySet())
        groups.map { it.first } shouldBe listOf(DayPart.MORNING, DayPart.AFTERNOON, DayPart.EVENING)
        groups.first().second.map { it.id } shouldBe listOf(4, 2)
        val library = ScheduleModel.group(entries, zone, libraryOnly = true, library = setOf(12))
        library.single().second.single().id shouldBe 3
    }

    @Test
    fun `today opens just above the first episode still to come`() {
        val groups = ScheduleModel.group(
            listOf(entry(1, 10, 7), entry(2, 11, 9), entry(3, 12, 13)),
            zone,
            libraryOnly = false,
            library = emptySet(),
        )
        // Morning header, 7:00, 9:00, Afternoon header, 13:00: at 12:00 the 13:00 row (4) is next.
        ScheduleModel.firstUpcomingIndex(groups, at(12)) shouldBe 3
        ScheduleModel.firstUpcomingIndex(groups, at(8)) shouldBe 1
        ScheduleModel.firstUpcomingIndex(groups, at(23)) shouldBe null
    }

    @Test
    fun `countdowns, live window and the week strip`() {
        val airing = at(18)
        ScheduleModel.status(airing, at(15, 46)) shouldBe AiringStatus.UPCOMING
        ScheduleModel.countdown(airing, at(15, 46)) shouldBe "2h 14m"
        ScheduleModel.status(airing, at(18, 29)) shouldBe AiringStatus.LIVE
        ScheduleModel.countdown(airing, at(18, 29)) shouldBe null
        ScheduleModel.status(airing, at(18, 31)) shouldBe AiringStatus.AIRED
        ScheduleModel.week(day).let {
            it.size shouldBe 7
            it[1] shouldBe day
        }
        ScheduleModel.bounds(day, zone) shouldBe (at(0) to at(0) + 24 * 60 * 60_000L)
    }
}
