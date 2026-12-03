package yorin.account

import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/** Times as the contract sends them (`2026-12-01T10:00:00.120Z`) and as Postgres returns them (any offset, µs). */
object IsoTime {
    private val format = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'").withZone(ZoneOffset.UTC)

    fun format(ms: Long): String = format.format(Instant.ofEpochMilli(ms))

    fun parse(text: String): Long? {
        val s = text.trim().replace(' ', 'T')
        return runCatching { OffsetDateTime.parse(s).toInstant().toEpochMilli() }.getOrNull()
            // Postgres may shorten the offset to `+00`
            ?: runCatching { OffsetDateTime.parse("$s:00").toInstant().toEpochMilli() }.getOrNull()
    }
}
