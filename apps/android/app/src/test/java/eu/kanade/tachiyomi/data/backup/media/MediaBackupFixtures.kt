package eu.kanade.tachiyomi.data.backup.media

import app.cash.sqldelight.async.coroutines.awaitCreate
import app.cash.sqldelight.driver.jdbc.sqlite.JdbcSqliteDriver
import eu.kanade.tachiyomi.data.backup.BackupWriter
import eu.kanade.tachiyomi.data.backup.create.BackupOptions
import eu.kanade.tachiyomi.data.backup.create.creators.AnimeBackupCreator
import eu.kanade.tachiyomi.data.backup.models.Backup
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeHistory
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeSource
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeTracking
import eu.kanade.tachiyomi.data.backup.models.BackupCategory
import eu.kanade.tachiyomi.data.backup.models.BackupChapter
import eu.kanade.tachiyomi.data.backup.models.BackupEpisode
import eu.kanade.tachiyomi.data.backup.models.BackupExternalId
import eu.kanade.tachiyomi.data.backup.models.BackupHistory
import eu.kanade.tachiyomi.data.backup.models.BackupManga
import eu.kanade.tachiyomi.data.backup.models.BackupMediaSetting
import eu.kanade.tachiyomi.data.backup.models.BackupMediaSourceRepo
import eu.kanade.tachiyomi.data.backup.models.BackupSource
import eu.kanade.tachiyomi.data.backup.models.BackupStremioAddon
import eu.kanade.tachiyomi.data.backup.models.BackupStremioRef
import eu.kanade.tachiyomi.data.backup.models.BackupTracking
import eu.kanade.tachiyomi.data.backup.models.ShioriExtras
import eu.kanade.tachiyomi.data.backup.restore.restorers.AnimeRestorer
import kotlinx.serialization.protobuf.ProtoBuf
import okio.Buffer
import shiori.data.media.MediaCategoryRepositoryImpl
import shiori.data.media.MediaDatabase
import shiori.data.media.MediaEpisodeRepositoryImpl
import shiori.data.media.MediaRepositoryImpl
import shiori.data.media.MediaRestoreRepositoryImpl
import shiori.data.media.MediaSourceRepoRepositoryImpl
import shiori.data.media.MediaTrackRepositoryImpl
import shiori.data.media.StremioAddonRepositoryImpl
import shiori.domain.media.model.MediaSources
import java.util.Properties

/** A media database in memory, with every repository the backup uses. */
class MediaTestLibrary private constructor(database: MediaDatabase) {
    val media = MediaRepositoryImpl(database)
    val episodes = MediaEpisodeRepositoryImpl(database)
    val categories = MediaCategoryRepositoryImpl(database)
    val tracks = MediaTrackRepositoryImpl(database)
    val addons = StremioAddonRepositoryImpl(database)
    val repos = MediaSourceRepoRepositoryImpl(database)
    val creator = AnimeBackupCreator(media, episodes, categories, tracks, addons, repos)
    val restorer = AnimeRestorer(
        MediaRestoreRepositoryImpl(database, media, episodes, categories, tracks),
        media,
        categories,
        addons,
        repos,
    )

    companion object {
        suspend fun create(): MediaTestLibrary {
            val driver = JdbcSqliteDriver(
                JdbcSqliteDriver.IN_MEMORY,
                Properties().apply { put("foreign_keys", "true") },
            )
            MediaDatabase.Schema.awaitCreate(driver)
            return MediaTestLibrary(MediaDatabase(driver))
        }
    }
}

/** Writes a backup the way BackupCreator does: manga entries, anime entries, then everything else. */
suspend fun writeBackup(
    manga: List<BackupManga>,
    metadata: Backup,
    library: MediaTestLibrary?,
    options: BackupOptions = BackupOptions(),
): ByteArray {
    val buffer = Buffer()
    val writer = BackupWriter(buffer, ProtoBuf)
    manga.forEach(writer::writeEntry)
    val animeSourceIds = mutableSetOf<Long>()
    library?.creator?.invoke(options)?.collect {
        writer.writeAnimeEntry(it)
        animeSourceIds += it.source
    }
    library?.creator?.fillMetadata(metadata, animeSourceIds, options)
    writer.writeMetadata(metadata)
    return buffer.readByteArray()
}

/** Fixed synthetic data, so encoded fixtures stay byte for byte the same. */
object MediaFixtureData {
    const val ANIME_SOURCE = 4_200_000_000_000_000_001L
    val TV_SOURCE = MediaSources.STREMIO_ID

    fun manga() = listOf(
        BackupManga(
            source = 2_499_283_573_021_220_255L,
            url = "/manga/fixture-1",
            title = "Fixture Manga",
            genre = listOf("Action", "Comedy"),
            status = 1,
            dateAdded = 1_700_000_000_000,
            chapters = listOf(
                BackupChapter(url = "/manga/fixture-1/1", name = "Chapter 1", read = true, chapterNumber = 1F),
                BackupChapter(url = "/manga/fixture-1/2", name = "Chapter 2", lastPageRead = 4, chapterNumber = 2F),
            ),
            categories = listOf(0),
            tracking = listOf(BackupTracking(syncId = 2, libraryId = 0, mediaId = 30_013, title = "Fixture")),
            history = listOf(BackupHistory("/manga/fixture-1/2", 1_700_000_100_000, 60_000)),
        ),
    )

    fun mangaMetadata() = Backup(
        backupManga = emptyList(),
        backupCategories = listOf(BackupCategory(name = "Reading", order = 0, id = 1)),
        backupSources = listOf(BackupSource(name = "Fixture Source", sourceId = 2_499_283_573_021_220_255L)),
    )

    fun anime() = listOf(
        BackupAnime(
            source = ANIME_SOURCE,
            url = "/anime/frieren",
            title = "Frieren: Beyond Journey's End",
            description = "An elf mage outlives her party.",
            genre = listOf("Adventure", "Fantasy"),
            status = 2,
            thumbnailUrl = "https://example.invalid/frieren.jpg",
            dateAdded = 1_700_000_000_000,
            episodes = listOf(
                BackupEpisode(
                    url = "/anime/frieren/ep-1",
                    name = "Episode 1",
                    seen = true,
                    lastSecondSeen = 1_440_000,
                    totalSeconds = 1_440_000,
                    episodeNumber = 1F,
                    sourceOrder = 0,
                    seasonNumber = 1.0,
                ),
                BackupEpisode(
                    url = "/anime/frieren/ep-2",
                    name = "Episode 2",
                    bookmark = true,
                    lastSecondSeen = 751_000,
                    totalSeconds = 1_440_000,
                    episodeNumber = 2F,
                    sourceOrder = 1,
                    fillermark = true,
                    summary = "A summary",
                    previewUrl = "https://example.invalid/ep2.jpg",
                    seasonNumber = 1.0,
                ),
            ),
            categories = listOf(0),
            tracking = listOf(
                BackupAnimeTracking(
                    syncId = 2,
                    libraryId = 0,
                    trackingUrl = "https://anilist.co/anime/154587",
                    title = "Sousou no Frieren",
                    lastEpisodeSeen = 1F,
                    totalEpisodes = 28,
                    score = 9F,
                    status = 1,
                    startedWatchingDate = 1_700_000_000_000,
                    mediaId = 154_587,
                ),
            ),
            episodeFlags = 0,
            history = listOf(BackupAnimeHistory("/anime/frieren/ep-2", 1_700_000_200_000, 751_000)),
            backgroundUrl = "https://example.invalid/frieren-bg.jpg",
            id = 1,
            kind = 0,
            externalIds = listOf(BackupExternalId("anilist", "154587"), BackupExternalId("mal", "52991")),
            year = 2023,
        ),
        BackupAnime(
            source = TV_SOURCE,
            url = "series/tt0903747",
            title = "Breaking Bad",
            favorite = true,
            dateAdded = 1_700_000_000_000,
            episodes = listOf(
                BackupEpisode(
                    url = "series/tt0903747/2/3",
                    name = "Bit by a Dead Bee",
                    lastSecondSeen = 61_500,
                    totalSeconds = 2_820_000,
                    episodeNumber = 3F,
                    seasonNumber = 2.0,
                ),
            ),
            id = 2,
            seasonNumber = 2.0,
            kind = 1,
            externalIds = listOf(BackupExternalId("imdb", "tt0903747")),
            year = 2008,
            stremioRef = BackupStremioRef("series", "tt0903747"),
        ),
        BackupAnime(
            source = ANIME_SOURCE,
            url = "/anime/frieren-specials",
            title = "Frieren Specials",
            favorite = false,
            parentId = 1,
            id = 3,
            seasonNumber = 0.0,
            fetchType = 1,
            kind = 0,
        ),
    )

    fun mediaMetadata(metadata: Backup) = metadata.apply {
        isLegacy = false
        backupAnimeCategories = listOf(BackupCategory(name = "Watching", order = 0, id = 1))
        backupAnimeSources = listOf(
            BackupAnimeSource(name = "Fixture Anime", sourceId = ANIME_SOURCE),
            BackupAnimeSource(name = "Stremio", sourceId = TV_SOURCE),
        )
        shioriExtras = ShioriExtras(
            formatVersion = 1,
            appId = "shiori-android",
            stremioAddons = listOf(
                BackupStremioAddon(
                    transportUrl = "https://v3-cinemeta.strem.io/manifest.json",
                    manifestJson = "{\"id\":\"com.linvo.cinemeta\",\"version\":\"3.0.0\"}",
                    position = 0,
                    enabled = true,
                    addedAt = 1_700_000_000_000,
                ),
            ),
            mediaSourceRepos = listOf(
                BackupMediaSourceRepo("https://example.invalid/media.json", "Fixture Repo", "shiori", "abc123"),
            ),
            settings = listOf(
                BackupMediaSetting(key = "watched_percent", sint64 = 90),
                BackupMediaSetting(key = "autoplay", bool = true),
                BackupMediaSetting(key = "subtitle_scale", double = 1.25),
                BackupMediaSetting(key = "preferred_audio", string = "ja"),
                BackupMediaSetting(key = "subtitle_langs", strings = listOf("en", "pl")),
                BackupMediaSetting(key = "skip_delay", sint64 = -5),
            ),
        )
    }

    fun mangaAndMedia(): Pair<List<BackupManga>, Pair<List<BackupAnime>, Backup>> =
        manga() to (anime() to mediaMetadata(mangaMetadata()))

    fun mediaOnly(): Pair<List<BackupAnime>, Backup> =
        anime() to mediaMetadata(Backup(backupManga = emptyList()))

    /** Writes [manga], then [anime], then [metadata], as BackupCreator orders them. */
    fun encode(manga: List<BackupManga>, anime: List<BackupAnime>, metadata: Backup): ByteArray {
        val buffer = Buffer()
        val writer = BackupWriter(buffer, ProtoBuf)
        manga.forEach(writer::writeEntry)
        anime.forEach(writer::writeAnimeEntry)
        writer.writeMetadata(metadata)
        return buffer.readByteArray()
    }
}
