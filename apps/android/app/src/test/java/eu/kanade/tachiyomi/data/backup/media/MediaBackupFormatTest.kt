package eu.kanade.tachiyomi.data.backup.media

import eu.kanade.tachiyomi.data.backup.models.Backup
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeHistory
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeSource
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeTracking
import eu.kanade.tachiyomi.data.backup.models.BackupEpisode
import eu.kanade.tachiyomi.data.backup.models.BackupExternalId
import eu.kanade.tachiyomi.data.backup.models.BackupMediaSetting
import eu.kanade.tachiyomi.data.backup.models.BackupMediaSourceRepo
import eu.kanade.tachiyomi.data.backup.models.BackupStremioAddon
import eu.kanade.tachiyomi.data.backup.models.BackupStremioRef
import eu.kanade.tachiyomi.data.backup.models.ShioriExtras
import io.kotest.matchers.shouldBe
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.protobuf.ProtoNumber
import okio.buffer
import okio.gzip
import okio.sink
import okio.source
import org.junit.jupiter.api.Test
import java.io.File

class MediaBackupFormatTest {

    /** The numbers the iOS app writes too; changing one here breaks every backup made so far. */
    @Test
    fun `field numbers are pinned`() {
        Backup.serializer().descriptor.numbers().filterValues { it >= 500 } shouldBe mapOf(
            "isLegacy" to 500,
            "backupAnime" to 501,
            "backupAnimeCategories" to 502,
            "backupAnimeSources" to 503,
            "shioriExtras" to 7700,
        )
        BackupAnime.serializer().descriptor.numbers() shouldBe mapOf(
            "source" to 1, "url" to 2, "title" to 3, "artist" to 4, "author" to 5, "description" to 6, "genre" to 7,
            "status" to 8, "thumbnailUrl" to 9, "dateAdded" to 13, "episodes" to 16, "categories" to 17,
            "tracking" to 18, "favorite" to 100, "episodeFlags" to 101, "viewer_flags" to 103, "history" to 104,
            "updateStrategy" to 105, "lastModifiedAt" to 106, "favoriteModifiedAt" to 107, "version" to 109,
            "memo" to 112, "backgroundUrl" to 500, "parentId" to 502, "id" to 503, "seasonFlags" to 504,
            "seasonNumber" to 505, "seasonSourceOrder" to 506, "fetchType" to 507, "kind" to 7700,
            "externalIds" to 7701, "year" to 7702, "stremioRef" to 7703,
        )
        BackupEpisode.serializer().descriptor.numbers() shouldBe mapOf(
            "url" to 1, "name" to 2, "scanlator" to 3, "seen" to 4, "bookmark" to 5, "lastSecondSeen" to 6,
            "dateFetch" to 7, "dateUpload" to 8, "episodeNumber" to 9, "sourceOrder" to 10, "lastModifiedAt" to 11,
            "version" to 12, "memo" to 13, "totalSeconds" to 16, "fillermark" to 501, "summary" to 502,
            "previewUrl" to 503, "seasonNumber" to 7700,
        )
        BackupAnimeHistory.serializer().descriptor.numbers() shouldBe
            mapOf("url" to 1, "lastRead" to 2, "readDuration" to 3)
        BackupAnimeTracking.serializer().descriptor.numbers() shouldBe mapOf(
            "syncId" to 1, "libraryId" to 2, "mediaIdInt" to 3, "trackingUrl" to 4, "title" to 5,
            "lastEpisodeSeen" to 6, "totalEpisodes" to 7, "score" to 8, "status" to 9, "startedWatchingDate" to 10,
            "finishedWatchingDate" to 11, "private" to 12, "mediaId" to 100,
        )
        BackupAnimeSource.serializer().descriptor.numbers() shouldBe mapOf("name" to 1, "sourceId" to 2)
        BackupExternalId.serializer().descriptor.numbers() shouldBe mapOf("provider" to 1, "value" to 2)
        BackupStremioRef.serializer().descriptor.numbers() shouldBe mapOf("type" to 1, "id" to 2)
        ShioriExtras.serializer().descriptor.numbers() shouldBe mapOf(
            "formatVersion" to 1,
            "appId" to 2,
            "stremioAddons" to 3,
            "mediaSourceRepos" to 4,
            "settings" to 5,
        )
        BackupStremioAddon.serializer().descriptor.numbers() shouldBe mapOf(
            "transportUrl" to 1,
            "manifestJson" to 2,
            "position" to 3,
            "enabled" to 4,
            "addedAt" to 5,
        )
        BackupMediaSourceRepo.serializer().descriptor.numbers() shouldBe
            mapOf("url" to 1, "name" to 2, "kind" to 3, "signingKey" to 4)
        BackupMediaSetting.serializer().descriptor.numbers() shouldBe mapOf(
            "key" to 1,
            "bool" to 2,
            "sint64" to 3,
            "double" to 4,
            "string" to 5,
            "strings" to 6,
        )
    }

    /**
     * Synthetic fixtures for the iOS app to decode, with android_media_compat_expected.json in the iOS summary
     * format. Missing files are written; delete them to regenerate after an intended format change.
     */
    @Test
    fun `golden fixtures match`() {
        val (manga, media) = MediaFixtureData.mangaAndMedia()
        val (onlyAnime, onlyMetadata) = MediaFixtureData.mediaOnly()
        val fixtures = mapOf(
            "android_media_compat_manga_and_media" to MediaFixtureData.encode(manga, media.first, media.second),
            "android_media_compat_media_only" to MediaFixtureData.encode(emptyList(), onlyAnime, onlyMetadata),
            "android_media_compat_manga_only" to
                MediaFixtureData.encode(manga, emptyList(), MediaFixtureData.mangaMetadata()),
        )
        val expected = fixtureJson.encodeToString(
            JsonElement.serializer(),
            JsonObject(fixtures.mapValues { MediaFixtureSummary.summarize(it.value, withEntries = true) }),
        ) + "\n"
        val expectedFile = File(FIXTURE_DIR, "android_media_compat_expected.json")

        fixtures.forEach { (name, bytes) ->
            val file = File(FIXTURE_DIR, "$name.tachibk")
            if (!file.exists()) {
                file.parentFile.mkdirs()
                file.sink().gzip().buffer().use { it.write(bytes) }
            }
            file.source().gzip().buffer().use { it.readByteArray() } shouldBe bytes
        }
        if (!expectedFile.exists()) expectedFile.writeText(expected)
        expectedFile.readText() shouldBe expected
    }

    private fun SerialDescriptor.numbers(): Map<String, Int> = (0..<elementsCount).associate { index ->
        getElementName(index) to getElementAnnotations(index).filterIsInstance<ProtoNumber>().single().number
    }

    companion object {
        private val FIXTURE_DIR = File("../docs/media-fixtures/backup")
        private val fixtureJson = Json { prettyPrint = true }
    }
}
