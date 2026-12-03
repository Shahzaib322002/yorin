package eu.kanade.tachiyomi.data.backup.media

import eu.kanade.tachiyomi.data.backup.BackupReader
import eu.kanade.tachiyomi.data.backup.create.BackupOptions
import eu.kanade.tachiyomi.data.backup.models.Backup
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupCategory
import eu.kanade.tachiyomi.data.backup.models.BackupManga
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.protobuf.ProtoBuf
import okio.Buffer
import org.junit.jupiter.api.Test
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSourceRepo
import shiori.domain.media.model.MediaSources
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.model.StremioAddon

class MediaBackupTest {

    private val parser = ProtoBuf

    @Test
    fun `without media the backup is byte for byte the stock encoding`() = runTest {
        val manga = MediaFixtureData.manga()
        val metadata = MediaFixtureData.mangaMetadata()

        val bytes = writeBackup(manga, metadata, MediaTestLibrary.create())

        bytes shouldBe parser.encodeToByteArray(StockBackup.serializer(), metadata.toStock(manga))
    }

    @Test
    fun `stock Mihon decodes a backup with media and keeps every manga field`() {
        val (manga, media) = MediaFixtureData.mangaAndMedia()
        val bytes = MediaFixtureData.encode(manga, media.first, media.second)

        val stock = parser.decodeFromByteArray(StockBackup.serializer(), bytes)

        parser.encodeToByteArray(StockBackup.serializer(), stock) shouldBe
            parser.encodeToByteArray(StockBackup.serializer(), media.second.toStock(manga))
    }

    // Documents what stock apps do with a backup that has media and no manga: field 1 is absent, and
    // kotlinx-serialization's protobuf decoder reads an absent repeated field as empty even without a default, so
    // the decode succeeds with an empty library instead of throwing
    @Test
    fun `stock Mihon reads a media-only backup as an empty manga library`() {
        val (anime, metadata) = MediaFixtureData.mediaOnly()
        val bytes = MediaFixtureData.encode(emptyList(), anime, metadata)

        val stock = parser.decodeFromByteArray(StockBackup.serializer(), bytes)

        stock.backupManga.shouldBeEmpty()
        stock.backupCategories.shouldBeEmpty()
    }

    @Test
    fun `Aniyomi reads the anime, episodes, positions and tracks and does not take it for a legacy backup`() {
        val (manga, media) = MediaFixtureData.mangaAndMedia()
        val bytes = MediaFixtureData.encode(manga, media.first, media.second)

        AniyomiBackupDetector.isLegacyBackup(bytes) shouldBe false
        val aniyomi = parser.decodeFromByteArray(AniyomiBackup.serializer(), bytes)

        aniyomi.isLegacy shouldBe false
        aniyomi.backupManga.map { it.url } shouldContainExactly manga.map { it.url }
        aniyomi.backupAnimeCategories.map { it.name } shouldContainExactly listOf("Watching")
        aniyomi.backupAnimeSources.map { it.sourceId } shouldContainExactly
            listOf(MediaFixtureData.ANIME_SOURCE, MediaFixtureData.TV_SOURCE)
        val frieren = aniyomi.backupAnime.first()
        frieren.title shouldBe "Frieren: Beyond Journey's End"
        frieren.favorite shouldBe true
        frieren.fetchType shouldBe FetchType.Episodes
        frieren.updateStrategy shouldBe AnimeUpdateStrategy.ALWAYS_UPDATE
        frieren.episodes.map { Triple(it.url, it.seen, it.lastSecondSeen) } shouldContainExactly listOf(
            Triple("/anime/frieren/ep-1", true, 1_440_000L),
            Triple("/anime/frieren/ep-2", false, 751_000L),
        )
        frieren.episodes[1].totalSeconds shouldBe 1_440_000L
        frieren.episodes[1].fillermark shouldBe true
        frieren.history.single().url shouldBe "/anime/frieren/ep-2"
        frieren.tracking.single().let {
            it.syncId shouldBe 2
            it.mediaId shouldBe 154_587L
            it.lastEpisodeSeen shouldBe 1F
            it.score shouldBe 9F
        }
        aniyomi.backupAnime[2].parentId shouldBe 1L
        aniyomi.backupAnime[2].favorite shouldBe false
    }

    @Test
    fun `the streaming reader gives what a full decode gives`() {
        val (manga, media) = MediaFixtureData.mangaAndMedia()
        val bytes = MediaFixtureData.encode(manga, media.first, media.second)
        val full = parser.decodeFromByteArray(Backup.serializer(), bytes)

        val reader = BackupReader(Buffer().write(bytes), parser)
        val mangaEntries = mutableListOf<BackupManga>()
        val animeEntries = mutableListOf<BackupAnime>()
        while (true) {
            when (reader.nextEntryKind() ?: break) {
                BackupReader.EntryKind.MANGA -> mangaEntries += reader.readEntry()
                BackupReader.EntryKind.ANIME -> animeEntries += reader.readAnimeEntry()
            }
        }
        val metadata = reader.readMetadata()

        mangaEntries.map(::encode) shouldContainExactly full.backupManga.map(::encode)
        animeEntries.map(::encode) shouldContainExactly full.backupAnime.map(::encode)
        metadata.backupAnime.shouldBeEmpty()
        encode(metadata) shouldBe encode(full.copy(backupManga = emptyList()).apply { backupAnime = emptyList() })
    }

    @Test
    fun `the manga-only reader skips anime entries and keeps them out of the metadata`() {
        val (manga, media) = MediaFixtureData.mangaAndMedia()
        val bytes = MediaFixtureData.encode(manga, media.first, media.second)
        val reader = BackupReader(Buffer().write(bytes), parser)

        val entries = buildList { while (reader.nextEntry()) add(reader.readEntry()) }
        val metadata = reader.readMetadata()

        entries.map { it.url } shouldContainExactly manga.map { it.url }
        metadata.backupAnime.shouldBeEmpty()
        metadata.backupAnimeCategories.map { it.name } shouldContainExactly listOf("Watching")
        metadata.shioriExtras!!.settings.size shouldBe 6
    }

    @Test
    fun `manga and media round trip through a backup`() = runTest {
        val source = MediaTestLibrary.create()
        source.seed()

        val bytes = writeBackup(MediaFixtureData.manga(), MediaFixtureData.mangaMetadata(), source)
        val target = MediaTestLibrary.create()
        val (manga, anime, metadata) = readAll(bytes)
        target.restorer.restore(
            flowOf(*anime.toTypedArray()),
            metadata.backupAnimeCategories,
            metadata.shioriExtras,
            onError = { _, e -> throw e },
            onProgress = {},
        )

        manga.map(::encode) shouldContainExactly MediaFixtureData.manga().map(::encode)
        metadata.isLegacy shouldBe false
        metadata.backupAnimeSources.map { it.sourceId }.toSet() shouldBe setOf(1L, MediaSources.STREMIO_ID)
        target.snapshot() shouldBe source.snapshot(onlyEpisodesWithState = true)
    }

    @Test
    fun `full episode lists keep untouched episodes too`() = runTest {
        val source = MediaTestLibrary.create()
        source.seed()

        val default = readAll(writeBackup(emptyList(), Backup(emptyList()), source)).second
        val full = readAll(
            writeBackup(emptyList(), Backup(emptyList()), source, BackupOptions(fullEpisodeLists = true)),
        ).second

        default.first { it.url == "/a" }.episodes.map { it.url } shouldContainExactly listOf("/a/1", "/a/2")
        full.first { it.url == "/a" }.episodes.map { it.url } shouldContainExactly listOf("/a/1", "/a/2", "/a/3")
    }

    @Test
    fun `an Aniyomi backup restores with Aniyomi's defaults`() = runTest {
        val bytes = parser.encodeToByteArray(
            AniyomiBackup.serializer(),
            AniyomiBackup(
                isLegacy = false,
                backupAnime = listOf(
                    AniyomiBackupAnime(
                        source = 5,
                        url = "/x",
                        title = "X",
                        episodes = listOf(AniyomiBackupEpisode("/x/1", "1", lastSecondSeen = 42_000)),
                        tracking = listOf(AniyomiBackupAnimeTracking(syncId = 1, libraryId = 0, mediaIdInt = 77)),
                    ),
                ),
            ),
        )
        val (_, anime, metadata) = readAll(bytes)
        val library = MediaTestLibrary.create()

        library.restorer.restore(flowOf(*anime.toTypedArray()), emptyList(), metadata.shioriExtras, { _, e ->
            throw e
        }) {}

        val media = library.media.getByUrlAndSourceId("/x", 5)!!
        media.kind shouldBe MediaKind.ANIME
        media.favorite shouldBe true
        media.seasonNumber shouldBe -1.0
        media.fetchType shouldBe Media.FETCH_TYPE_EPISODES
        library.episodes.getByMediaId(media.id).single().let {
            it.positionMs shouldBe 42_000
            it.seasonNumber shouldBe -1.0
        }
        library.tracks.getByMediaId(media.id).single().let {
            it.remoteId shouldBe 77
            it.libraryId.shouldBeNull()
        }
    }

    @Test
    fun `an old-layout Aniyomi backup restores its anime, categories and sources`() = runTest {
        val bytes = parser.encodeToByteArray(
            AniyomiLegacyBackup.serializer(),
            AniyomiLegacyBackup(
                backupManga = MediaFixtureData.manga(),
                backupAnime = listOf(
                    AniyomiBackupAnime(
                        source = 5,
                        url = "/old",
                        title = "Old",
                        categories = listOf(3),
                        episodes = listOf(AniyomiBackupEpisode("/old/1", "1", seen = true)),
                    ),
                ),
                backupAnimeCategories = listOf(BackupCategory(name = "Old category", order = 3)),
                backupAnimeSources = listOf(AniyomiBackupAnimeSource("Old source", 5)),
            ),
        )
        AniyomiBackupDetector.isLegacyBackup(bytes) shouldBe true

        val (manga, anime, metadata) = readAll(bytes)
        val library = MediaTestLibrary.create()
        library.restorer.restore(
            flowOf(*anime.toTypedArray()),
            metadata.backupAnimeCategories,
            metadata.shioriExtras,
            { _, e -> throw e },
        ) {}

        manga.map { it.url } shouldContainExactly MediaFixtureData.manga().map { it.url }
        metadata.backupAnimeSources.map { it.name to it.sourceId } shouldContainExactly listOf("Old source" to 5L)
        val media = library.media.getByUrlAndSourceId("/old", 5)!!
        library.categories.getByMediaIds(listOf(media.id))[media.id]!!.map { it.name } shouldContainExactly
            listOf("Old category")
        library.episodes.getByMediaId(media.id).single().seen shouldBe true
    }

    @Test
    fun `legacy categories are ignored when the backup says it is not legacy`() {
        val legacy = parser.encodeToByteArray(
            AniyomiLegacyBackup.serializer(),
            AniyomiLegacyBackup(backupAnimeCategories = listOf(BackupCategory(name = "Old", order = 0))),
        )
        val bytes =
            legacy + parser.encodeToByteArray(Backup.serializer(), Backup(emptyList()).apply { isLegacy = false })

        readAll(bytes).third.backupAnimeCategories.shouldBeEmpty()
    }

    private fun readAll(bytes: ByteArray): Triple<List<BackupManga>, List<BackupAnime>, Backup> {
        val reader = BackupReader(Buffer().write(bytes), parser)
        val manga = mutableListOf<BackupManga>()
        val anime = mutableListOf<BackupAnime>()
        while (true) {
            when (reader.nextEntryKind() ?: break) {
                BackupReader.EntryKind.MANGA -> manga += reader.readEntry()
                BackupReader.EntryKind.ANIME -> anime += reader.readAnimeEntry()
            }
        }
        return Triple(manga, anime, reader.readMetadata())
    }

    private suspend fun MediaTestLibrary.seed() {
        val watching = categories.insert("Watching", 0)
        categories.insert("Later", 0)
        val a = media.insert(
            Media.create(1, "/a", "A").copy(
                favorite = true,
                dateAdded = 10,
                genre = listOf("Action"),
                year = 2020,
                initialized = true,
            ),
        )
        val b = media.insert(Media.create(1, "/b", "B season 2").copy(favorite = true, seasonNumber = 2.0))
        media.setParent(b, a)
        val movie = media.insert(Media.create(MediaSources.STREMIO_ID, "tt1", "Movie").copy(kind = MediaKind.MOVIE))
        categories.setMediaCategories(a, listOf(watching))
        media.upsertExternalId(MediaExternalId(a, "anilist", "1"))
        media.upsertExternalId(MediaExternalId(movie, "stremio:movie", "tt1"))
        media.upsertExternalId(MediaExternalId(movie, "imdb", "tt1"))
        val base = MediaEpisode.create("", "")
        val (_, a2) = episodes.insert(
            listOf(
                base.copy(mediaId = a, url = "/a/1", name = "1", seen = true, sourceOrder = 0, seasonNumber = 1.0),
                base.copy(
                    mediaId = a,
                    url = "/a/2",
                    name = "2",
                    positionMs = 30_000,
                    durationMs = 60_000,
                    sourceOrder = 1,
                ),
                base.copy(mediaId = a, url = "/a/3", name = "3", sourceOrder = 2),
            ),
        )
        episodes.insert(listOf(base.copy(mediaId = movie, url = "tt1", name = "Movie", positionMs = 5_000)))
        episodes.upsertHistory(a2, lastSeen = 99, watchDurationMs = 30_000)
        tracks.upsert(MediaTrack(-1, a, 2, 1, null, "A", 1.0, 12, 1, 7.5, "https://anilist.co/anime/1", 5, 0, false))
        addons.upsert(StremioAddon("https://v3-cinemeta.strem.io/manifest.json", "{}", 0, true, 1))
        repos.upsert(MediaSourceRepo("https://example.invalid/media.json", "R", "media", null))
    }

    /** Everything a backup carries, keyed by url instead of database ids. */
    private suspend fun MediaTestLibrary.snapshot(onlyEpisodesWithState: Boolean = false): List<Any?> {
        val all = (media.getFavorites() + media.getWatchedNotInLibrary()).sortedBy { it.url }
        val ids = all.map { it.id }
        val urlsById = all.associate { it.id to it.url }
        val episodesById = episodes.getByMediaIds(ids)
        val historyById = episodes.getHistoryByMediaIds(ids)
        val categoriesById = categories.getByMediaIds(ids)
        val tracksById = tracks.getByMediaIds(ids)
        val externalIds = media.getExternalIdsByMediaIds(ids)
        return all.map { item ->
            val itemEpisodes = episodesById[item.id].orEmpty()
            val episodeUrls = itemEpisodes.associate { it.id to it.url }
            listOf(
                // Aniyomi's entry has no initialized flag, so a restored entry is refreshed again
                item.copy(id = 0, parentId = null, initialized = false),
                item.parentId?.let { urlsById[it] },
                itemEpisodes
                    .filter {
                        !onlyEpisodesWithState || it.hasState ||
                            historyById[item.id].orEmpty().any { h -> h.episodeId == it.id }
                    }
                    .map { it.copy(id = 0, mediaId = 0, dateFetch = 0) },
                historyById[item.id].orEmpty().map {
                    Triple(episodeUrls[it.episodeId], it.lastSeen, it.watchDurationMs)
                },
                categoriesById[item.id].orEmpty().map { it.name },
                tracksById[item.id].orEmpty().map { it.copy(id = 0, mediaId = 0) },
                externalIds[item.id].orEmpty().map { it.provider to it.externalId }.toSet(),
            )
        } + listOf(addons.getAll(), repos.getAll(), categories.getAll().map { it.name })
    }

    private fun Backup.toStock(manga: List<BackupManga>) = StockBackup(
        backupManga = manga,
        backupCategories = backupCategories,
        backupSources = backupSources,
        backupPreferences = backupPreferences,
        backupSourcePreferences = backupSourcePreferences,
        backupExtensionStores = backupExtensionStores,
    )

    private fun encode(manga: BackupManga) = parser.encodeToByteArray(BackupManga.serializer(), manga)

    private fun encode(anime: BackupAnime) = parser.encodeToByteArray(BackupAnime.serializer(), anime)

    private fun encode(backup: Backup) = parser.encodeToByteArray(Backup.serializer(), backup)
}
