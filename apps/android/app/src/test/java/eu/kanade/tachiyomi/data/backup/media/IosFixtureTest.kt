package eu.kanade.tachiyomi.data.backup.media

import eu.kanade.tachiyomi.data.backup.BackupReader
import eu.kanade.tachiyomi.data.backup.media.MediaFixtureSummary.normalize
import eu.kanade.tachiyomi.data.backup.media.MediaFixtureSummary.sha256
import eu.kanade.tachiyomi.data.backup.media.MediaFixtureSummary.summarize
import eu.kanade.tachiyomi.data.backup.models.Backup
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeSource
import eu.kanade.tachiyomi.data.backup.models.BackupCategory
import eu.kanade.tachiyomi.data.backup.models.BackupManga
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
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.protobuf.ProtoBuf
import kotlinx.serialization.protobuf.ProtoNumber
import okio.Buffer
import okio.buffer
import okio.gzip
import okio.source
import org.junit.jupiter.api.assertThrows
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource
import java.io.File
import java.security.MessageDigest

/**
 * Decodes the backups the iOS app made (copied from its docs/media-fixtures/backup) and checks them against the
 * summary it wrote next to them.
 */
class IosFixtureTest {

    private val parser = ProtoBuf

    @ParameterizedTest
    @ValueSource(strings = ["media_compat_small", "media_compat_large"])
    fun `stock Mihon keeps the manga of an iOS backup`(name: String) {
        val bytes = read(name)
        val expected = expected(name)

        val stock = parser.decodeFromByteArray(StockBackup.serializer(), bytes)
        // Stock Mihon decodes exactly the manga fields iOS hashed, and they survive its own round trip
        val mangaOnly = MediaFixtureSummary.mangaFieldBytes(bytes)
        val stockMangaOnly = parser.decodeFromByteArray(StockBackup.serializer(), mangaOnly)
        val reencoded = parser.encodeToByteArray(StockBackup.serializer(), stockMangaOnly)

        sha256(bytes) shouldBe expected.string("protobufSha256")
        sha256(mangaOnly) shouldBe expected.string("mangaOnlySha256")
        stock.backupManga.map { encode(it) } shouldBe stockMangaOnly.backupManga.map { encode(it) }
        parser.decodeFromByteArray(StockBackup.serializer(), reencoded).backupManga.map { encode(it) } shouldBe
            stock.backupManga.map { encode(it) }
        stock.backupCategories.size shouldBe stockMangaOnly.backupCategories.size
        stock.backupManga.sumOf { it.chapters.size }.toString() shouldBe expected.string("chapterCount")
        stock.backupManga.map { it.title }.take(3) shouldBe
            expected["mangaTitles"]!!.jsonArray.map { (it as JsonPrimitive).content }
        // Our own top-level model reads the same manga, and the media besides
        val full = parser.decodeFromByteArray(Backup.serializer(), bytes)
        full.backupManga.map { encode(it) } shouldBe stock.backupManga.map { encode(it) }
        full.backupAnime.size.toString() shouldBe expected.string("animeCount")
    }

    @ParameterizedTest
    @ValueSource(strings = ["media_compat_small", "media_compat_large"])
    fun `our models read the media of an iOS backup`(name: String) {
        val bytes = read(name)
        val expected = expected(name)

        normalize(summarize(bytes, withEntries = "anime" in expected)) shouldBe normalize(expected)
    }

    @ParameterizedTest
    @ValueSource(strings = ["media_compat_small", "media_compat_large"])
    fun `the streaming reader and Aniyomi read an iOS backup too`(name: String) {
        val bytes = read(name)
        val full = parser.decodeFromByteArray(Backup.serializer(), bytes)

        val reader = BackupReader(Buffer().write(bytes), parser)
        val anime = mutableListOf<BackupAnime>()
        var manga = 0
        while (true) {
            when (reader.nextEntryKind() ?: break) {
                BackupReader.EntryKind.MANGA -> manga++.also { reader.readEntry() }
                BackupReader.EntryKind.ANIME -> anime += reader.readAnimeEntry()
            }
        }
        reader.readMetadata().backupAnime.shouldBeEmpty()
        manga shouldBe full.backupManga.size
        anime.map { encode(it) } shouldBe full.backupAnime.map { encode(it) }

        AniyomiBackupDetector.isLegacyBackup(bytes) shouldBe false
        val aniyomi = parser.decodeFromByteArray(AniyomiBackup.serializer(), bytes)
        aniyomi.backupManga.size shouldBe full.backupManga.size
        aniyomi.backupAnime.map { it.url } shouldBe full.backupAnime.map { it.url }
        aniyomi.backupAnime.flatMap { it.episodes }.sumOf { it.lastSecondSeen } shouldBe
            full.backupAnime.flatMap { it.episodes }.sumOf { it.lastSecondSeen }
    }

    private fun read(name: String): ByteArray =
        File(FIXTURE_DIR, "$name.tachibk").source().gzip().buffer().use { it.readByteArray() }

    private fun expected(name: String): JsonObject =
        Json.parseToJsonElement(File(FIXTURE_DIR, "media_compat_expected.json").readText()).jsonObject[name]!!
            .jsonObject

    private fun JsonObject.string(key: String) = (this[key] as JsonPrimitive).content

    private fun encode(anime: BackupAnime) = parser.encodeToByteArray(BackupAnime.serializer(), anime)

    private fun encode(manga: BackupManga) = parser.encodeToByteArray(BackupManga.serializer(), manga)

    companion object {
        private val FIXTURE_DIR = File("../docs/media-fixtures/backup")
    }
}
