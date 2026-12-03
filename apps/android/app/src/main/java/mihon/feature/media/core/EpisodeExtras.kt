package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeParseException

/** What an episode row may show beyond the source's own fields. Every field is optional. */
data class EpisodeExtra(
    val airDateMs: Long? = null,
    val runtimeMinutes: Int? = null,
    /** Out of 10. */
    val rating: Double? = null,
    val title: String? = null,
    val image: String? = null,
) {
    /** This one's fields, with [other] filling the gaps. */
    fun orElse(other: EpisodeExtra?): EpisodeExtra = if (other == null) {
        this
    } else {
        EpisodeExtra(
            airDateMs = airDateMs ?: other.airDateMs,
            runtimeMinutes = runtimeMinutes ?: other.runtimeMinutes,
            rating = rating ?: other.rating,
            title = title ?: other.title,
            image = image ?: other.image,
        )
    }
}

object EpisodeExtras {

    /** ani.zip's `episodes` map by entry episode number; specials (non-numeric keys) are skipped. */
    fun fromAniZip(body: String): Map<Int, EpisodeExtra> {
        val root = try {
            Json.parseToJsonElement(body).jsonObject
        } catch (_: IllegalArgumentException) {
            return emptyMap()
        }
        val episodes = root["episodes"] as? JsonObject ?: return emptyMap()
        return episodes.mapNotNull { (key, value) ->
            val number = key.toIntOrNull() ?: return@mapNotNull null
            val item = value as? JsonObject ?: return@mapNotNull null
            val title = (item["title"] as? JsonObject)?.let { it.text("en") ?: it.text("x-jat") }
            number to EpisodeExtra(
                airDateMs = parseDate(item.text("airDateUtc") ?: item.text("airDate") ?: item.text("airdate")),
                runtimeMinutes = (item.number("runtime") ?: item.number("length"))?.toInt()?.takeIf { it > 0 },
                rating = item.number("rating")?.takeIf { it > 0 && it <= 10 },
                title = title?.takeUnless { isGeneric(it) },
                image = item.text("image"),
            )
        }.toMap()
    }

    /** The fields a source may put on an episode: `airDate`, `rating` (0–10, or 0–100), `duration` elsewhere. */
    fun fromSource(raw: JsonObject): EpisodeExtra = EpisodeExtra(
        airDateMs = parseDate(raw.text("airDate") ?: raw.text("aired") ?: raw.text("releaseDate")),
        rating = (raw.number("rating") ?: raw.number("score"))?.let { if (it > 10) it / 10 else it }
            ?.takeIf { it > 0 },
    )

    /** "2023-09-29", "2023-09-29T15:00:00Z" or "2023-09-29T15:00:00+09:00" as epoch milliseconds. */
    fun parseDate(raw: String?): Long? {
        if (raw.isNullOrBlank()) return null
        return try {
            if (raw.length <= 10) {
                LocalDate.parse(raw).atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli()
            } else {
                OffsetDateTime.parse(raw).toInstant().toEpochMilli()
            }
        } catch (_: DateTimeParseException) {
            null
        }
    }

    /** "Episode 5" says nothing a row doesn't already show. */
    fun isGeneric(title: String): Boolean = Regex("^(episode|ep\\.?)\\s*\\d+$", RegexOption.IGNORE_CASE)
        .matches(title.trim())

    private fun JsonObject.text(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull?.takeIf { it.isNotBlank() }

    private fun JsonObject.number(key: String): Double? =
        (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.let {
            it.doubleOrNull
                ?: it.contentOrNull?.toDoubleOrNull()
        }
}
