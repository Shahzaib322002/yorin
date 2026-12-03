package eu.kanade.tachiyomi.data.backup.media

import eu.kanade.tachiyomi.data.backup.BackupReader
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeSource
import eu.kanade.tachiyomi.data.backup.models.BackupCategory
import eu.kanade.tachiyomi.data.backup.models.BackupMediaSetting
import eu.kanade.tachiyomi.data.backup.models.ShioriExtras
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import kotlinx.serialization.MissingFieldException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.protobuf.ProtoBuf
import kotlinx.serialization.protobuf.ProtoNumber
import okio.Buffer
import okio.buffer
import okio.gzip
import okio.source
import java.io.File
import java.security.MessageDigest

object MediaFixtureSummary {

    /**
     * The summary format of media_compat_expected.json, which the iOS app writes for its fixtures and checks for
     * ours: hashes, counts and totals, top-level field numbers and, with [withEntries], every anime. Int64 ids are
     * strings, since source ids exceed 2^53.
     */
    fun summarize(bytes: ByteArray, withEntries: Boolean): JsonObject {
        val backup = ProtoBuf.decodeFromByteArray(MediaView.serializer(), bytes)
        val mangaOnlySha256 = sha256(mangaFieldBytes(bytes))
        val episodes = backup.backupAnime.flatMap { it.episodes }
        val extras = backup.shioriExtras ?: ShioriExtras()
        return buildJsonObject {
            put(
                "animeCategories",
                array(backup.backupAnimeCategories) {
                    obj(
                        "flags" to it.flags,
                        "name" to it.name,
                        "order" to it.order,
                    )
                },
            )
            put("animeCount", backup.backupAnime.size)
            put(
                "animeSources",
                array(backup.backupAnimeSources) {
                    obj("id" to it.sourceId.toString(), "name" to it.name)
                },
            )
            put("chapterCount", backup.backupManga.sumOf { it.chapters.size })
            put("durationMsTotal", episodes.sumOf { it.totalSeconds })
            put("episodeCount", episodes.size)
            put(
                "extras",
                buildJsonObject {
                    put("appId", extras.appId)
                    put("formatVersion", extras.formatVersion)
                    put(
                        "mediaSourceRepos",
                        array(extras.mediaSourceRepos) {
                            obj("kind" to it.kind, "name" to it.name, "signingKey" to it.signingKey, "url" to it.url)
                        },
                    )
                    put("settings", array(extras.settings) { setting(it) })
                    put(
                        "stremioAddons",
                        array(extras.stremioAddons) {
                            obj(
                                "addedAt" to it.addedAt,
                                "enabled" to it.enabled,
                                "position" to it.position,
                                "transportUrl" to it.transportUrl,
                            )
                        },
                    )
                },
            )
            put("historyCount", backup.backupAnime.sumOf { it.history.size })
            put(
                "kinds",
                JsonObject(
                    backup.backupAnime.groupingBy {
                        it.kind.toString()
                    }.eachCount().mapValues { JsonPrimitive(it.value) },
                ),
            )
            put("mangaCount", backup.backupManga.size)
            put("mangaOnlySha256", mangaOnlySha256)
            put("mangaTitles", array(backup.backupManga.take(3)) { JsonPrimitive(it.title) })
            put("positionMsTotal", episodes.sumOf { it.lastSecondSeen })
            put("protobufSha256", sha256(bytes))
            put("seenEpisodes", episodes.count { it.seen })
            put("topLevelFields", array(topLevelFields(bytes)) { JsonPrimitive(it) })
            put(
                "tracksBySyncId",
                JsonObject(
                    backup.backupAnime.flatMap { it.tracking }.groupingBy { it.syncId.toString() }.eachCount()
                        .mapValues { JsonPrimitive(it.value) },
                ),
            )
            if (withEntries) put("anime", array(backup.backupAnime) { anime(it) })
        }
    }

    private fun anime(anime: BackupAnime) = obj(
        "categories" to JsonArray(anime.categories.map { JsonPrimitive(it) }),
        "episodes" to array(anime.episodes) {
            obj(
                "bookmark" to it.bookmark,
                "durationMs" to it.totalSeconds,
                "episodeNumber" to it.episodeNumber,
                "filler" to it.fillermark,
                "name" to it.name,
                "positionMs" to it.lastSecondSeen,
                "seasonNumber" to it.seasonNumber,
                "seen" to it.seen,
                "url" to it.url,
            )
        },
        "externalIds" to array(anime.externalIds) { obj("provider" to it.provider, "value" to it.value) },
        "favorite" to anime.favorite,
        "history" to array(anime.history) {
            obj("lastRead" to it.lastRead, "readDuration" to it.readDuration, "url" to it.url)
        },
        "id" to anime.id?.toString(),
        "kind" to anime.kind,
        "parentId" to anime.parentId?.toString(),
        "seasonNumber" to anime.seasonNumber,
        "source" to anime.source.toString(),
        "stremioRef" to (anime.stremioRef?.let { obj("id" to it.id, "type" to it.type) } ?: JsonNull),
        "title" to anime.title,
        "tracking" to array(anime.tracking) {
            obj(
                "lastEpisodeSeen" to it.lastEpisodeSeen,
                "mediaId" to it.mediaId,
                "score" to it.score,
                "status" to it.status,
                "syncId" to it.syncId,
                "totalEpisodes" to it.totalEpisodes,
            )
        },
        "url" to anime.url,
        "year" to anime.year,
    )

    private fun setting(setting: BackupMediaSetting): JsonObject {
        val (type, value) = when {
            setting.bool != null -> "bool" to JsonPrimitive(setting.bool)
            setting.sint64 != null -> "sint64" to JsonPrimitive(setting.sint64)
            setting.double != null -> "double" to JsonPrimitive(setting.double)
            setting.string != null -> "string" to JsonPrimitive(setting.string)
            else -> "strings" to JsonArray(setting.strings.map { JsonPrimitive(it) })
        }
        return obj("key" to setting.key, "type" to type, "value" to value)
    }

    private fun topLevelFields(bytes: ByteArray): List<Int> =
        topLevelRecords(bytes).map { it.first }.toSortedSet().toList()

    /** Fields 1, 2 and 101 exactly as written, in order: what stock Mihon reads. */
    fun mangaFieldBytes(bytes: ByteArray): ByteArray = topLevelRecords(bytes)
        .filter { it.first in setOf(1, 2, 101) }
        .fold(ByteArray(0)) { acc, (_, range) -> acc + bytes.copyOfRange(range.first, range.last + 1) }

    /** Each top-level field number with the byte range of its whole record. */
    private fun topLevelRecords(bytes: ByteArray): List<Pair<Int, IntRange>> {
        val records = mutableListOf<Pair<Int, IntRange>>()
        var i = 0
        fun varint(): Long {
            var result = 0L
            var shift = 0
            while (true) {
                val b = bytes[i++].toInt()
                result = result or ((b and 0x7F).toLong() shl shift)
                if (b and 0x80 == 0) return result
                shift += 7
            }
        }
        while (i < bytes.size) {
            val start = i
            val tag = varint()
            when ((tag and 7).toInt()) {
                0 -> varint()
                1 -> i += 8
                2 -> {
                    val length = varint().toInt()
                    i += length
                }
                5 -> i += 4
            }
            records += (tag ushr 3).toInt() to (start..<i)
        }
        return records
    }

    private fun obj(vararg pairs: Pair<String, Any?>) = JsonObject(
        pairs.associate { (key, value) ->
            key to when (value) {
                null -> JsonNull
                is JsonElement -> value
                is Boolean -> JsonPrimitive(value)
                is Number -> JsonPrimitive(value)
                else -> JsonPrimitive(value.toString())
            }
        },
    )

    private fun <T> array(items: List<T>, transform: (T) -> JsonElement) = buildJsonArray {
        items.forEach { add(transform(it)) }
    }

    // Numbers compare by value, since iOS writes 1 where Kotlin writes 1.0
    fun normalize(element: JsonElement): JsonElement = when (element) {
        is JsonObject -> JsonObject(element.mapValues { normalize(it.value) })
        is JsonArray -> JsonArray(element.map { normalize(it) })
        is JsonPrimitive -> if (!element.isString && element !is JsonNull && element.content.toDoubleOrNull() != null) {
            JsonPrimitive(element.content.toDouble())
        } else {
            element
        }
    }

    fun sha256(bytes: ByteArray) =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    /** Our top-level model, reading manga only as far as the summary needs. */
    @Serializable
    class MediaView(
        @ProtoNumber(1) val backupManga: List<MangaView> = emptyList(),
        @ProtoNumber(501) val backupAnime: List<BackupAnime> = emptyList(),
        @ProtoNumber(502) val backupAnimeCategories: List<BackupCategory> = emptyList(),
        @ProtoNumber(503) val backupAnimeSources: List<BackupAnimeSource> = emptyList(),
        @ProtoNumber(7700) val shioriExtras: ShioriExtras? = null,
    )

    @Serializable
    class MangaView(
        @ProtoNumber(3) val title: String = "",
        @ProtoNumber(16) val chapters: List<ChapterView> = emptyList(),
    )

    @Serializable
    class ChapterView(@ProtoNumber(1) val url: String = "")
}
