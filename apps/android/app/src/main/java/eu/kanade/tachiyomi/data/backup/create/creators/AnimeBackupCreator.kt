package eu.kanade.tachiyomi.data.backup.create.creators

import dev.zacsweers.metro.Inject
import eu.kanade.tachiyomi.data.backup.create.BackupOptions
import eu.kanade.tachiyomi.data.backup.models.Backup
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeHistory
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeSource
import eu.kanade.tachiyomi.data.backup.models.BackupAnimeTracking
import eu.kanade.tachiyomi.data.backup.models.BackupCategory
import eu.kanade.tachiyomi.data.backup.models.BackupEpisode
import eu.kanade.tachiyomi.data.backup.models.BackupExternalId
import eu.kanade.tachiyomi.data.backup.models.BackupMediaSourceRepo
import eu.kanade.tachiyomi.data.backup.models.BackupStremioAddon
import eu.kanade.tachiyomi.data.backup.models.BackupStremioRef
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields
import eu.kanade.tachiyomi.data.backup.models.ShioriExtras
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaSources
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaSourceRepoRepository
import shiori.domain.media.repository.MediaTrackRepository
import shiori.domain.media.repository.StremioAddonRepository

@Inject
class AnimeBackupCreator(
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val trackRepository: MediaTrackRepository,
    private val stremioAddonRepository: StremioAddonRepository,
    private val mediaSourceRepoRepository: MediaSourceRepoRepository,
) {

    /**
     * Streams the entries: the library a page of [CHUNK_SIZE] titles at a time (and their episodes), then the watched
     * titles outside it. Only one page is held at once, whatever the library's size; only the ids are kept throughout.
     */
    operator fun invoke(options: BackupOptions): Flow<BackupAnime> = flow {
        if (!options.libraryEntries) return@flow
        val ids = mediaRepository.getFavoriteIds().toHashSet()
        if (options.readEntries) ids += mediaRepository.getWatchedNotInLibraryIds()
        var afterTitle = ""
        var afterId = -1L
        while (true) {
            val page = mediaRepository.getFavoritesPage(afterTitle, afterId, CHUNK_SIZE.toLong())
            if (page.isEmpty()) break
            backupAnime(page, options, ids).forEach { emit(it) }
            afterTitle = page.last().title
            afterId = page.last().id
            if (page.size < CHUNK_SIZE) break
        }
        if (!options.readEntries) return@flow
        afterId = -1L
        while (true) {
            val page = mediaRepository.getWatchedNotInLibraryPage(afterId, CHUNK_SIZE.toLong())
            if (page.isEmpty()) break
            backupAnime(page, options, ids).forEach { emit(it) }
            afterId = page.last().id
            if (page.size < CHUNK_SIZE) break
        }
    }

    /**
     * Fills the media fields of the backup's [metadata], leaving them empty when there is no media so the backup is
     * byte for byte what it would be without media.
     */
    suspend fun fillMetadata(metadata: Backup, animeSourceIds: Set<Long>, options: BackupOptions) {
        if (options.categories) {
            metadata.backupAnimeCategories = categoryRepository.getAll().map {
                BackupCategory(name = it.name, order = it.order, id = it.id, flags = it.flags)
            }
        }
        metadata.backupAnimeSources = animeSourceIds.map { id ->
            BackupAnimeSource(name = if (id == MediaSources.STREMIO_ID) "Stremio" else "", sourceId = id)
        }
        metadata.shioriExtras = extras()
        // Only alongside 501-503, as the iOS app writes it
        if (animeSourceIds.isNotEmpty() || metadata.backupAnimeCategories.isNotEmpty()) {
            metadata.isLegacy = false
        }
    }

    private suspend fun extras(): ShioriExtras? {
        val addons = stremioAddonRepository.getAll().map {
            BackupStremioAddon(it.transportUrl, it.manifestJson, it.position, it.enabled, it.addedAt)
        }
        val repos = mediaSourceRepoRepository.getAll().map {
            BackupMediaSourceRepo(it.url, it.name, it.kind, it.signingKey)
        }
        if (addons.isEmpty() && repos.isEmpty()) return null
        return ShioriExtras(
            formatVersion = MediaBackupFields.EXTRAS_CURRENT_FORMAT_VERSION,
            appId = APP_ID,
            stremioAddons = addons,
            mediaSourceRepos = repos,
        )
    }

    /** @param backedUpIds every entry in the backup, since a season may only point at a parent that is in it */
    private suspend fun backupAnime(
        media: List<Media>,
        options: BackupOptions,
        backedUpIds: Set<Long>,
    ): List<BackupAnime> {
        val ids = media.map { it.id }
        val episodesById = if (options.chapters || options.history) episodeRepository.getByMediaIds(ids) else emptyMap()
        val historyById = if (options.history) episodeRepository.getHistoryByMediaIds(ids) else emptyMap()
        val categoriesById = if (options.categories) categoryRepository.getByMediaIds(ids) else emptyMap()
        val tracksById = if (options.tracking) trackRepository.getByMediaIds(ids) else emptyMap()
        val externalIdsById = mediaRepository.getExternalIdsByMediaIds(ids)

        return media.map { item ->
            val episodes = episodesById[item.id].orEmpty()
            val history = historyById[item.id].orEmpty()
            val urlsById = episodes.associate { it.id to it.url }
            val watchedIds = history.mapTo(mutableSetOf()) { it.episodeId }
            val (stremioIds, externalIds) = externalIdsById[item.id].orEmpty()
                .partition { it.provider.startsWith(MediaExternalId.STREMIO_PREFIX) }

            item.toBackupAnime().apply {
                parentId = item.parentId?.takeIf { it in backedUpIds }
                if (options.chapters) {
                    this.episodes = episodes
                        .filter { options.fullEpisodeLists || it.hasState || it.id in watchedIds }
                        .map { it.toBackupEpisode() }
                }
                this.history = history.mapNotNull { entry ->
                    // An episode removed since it was watched takes its history with it
                    val url = urlsById[entry.episodeId] ?: return@mapNotNull null
                    BackupAnimeHistory(url, entry.lastSeen, entry.watchDurationMs)
                }
                categories = categoriesById[item.id].orEmpty().map { it.order }
                tracking = tracksById[item.id].orEmpty().map { it.toBackupTracking() }
                this.externalIds =
                    externalIds.sortedBy { it.provider }.map { BackupExternalId(it.provider, it.externalId) }
                stremioRef = stremioIds.firstOrNull()?.let {
                    BackupStremioRef(it.provider.removePrefix(MediaExternalId.STREMIO_PREFIX), it.externalId)
                }
            }
        }
    }

    private fun Media.toBackupAnime() = BackupAnime(
        source = sourceId,
        url = url,
        title = title,
        description = description,
        genre = genre,
        status = status.toInt(),
        thumbnailUrl = thumbnailUrl,
        dateAdded = dateAdded,
        favorite = favorite,
        episodeFlags = episodeFlags.toInt(),
        viewer_flags = viewerFlags.toInt(),
        updateStrategy = updateStrategy.toInt(),
        backgroundUrl = backgroundUrl,
        id = id,
        seasonNumber = seasonNumber,
        fetchType = fetchType.toInt(),
        kind = kind.value.toInt(),
        year = year,
    )

    private fun MediaEpisode.toBackupEpisode() = BackupEpisode(
        url = url,
        name = name,
        scanlator = scanlator,
        seen = seen,
        bookmark = bookmark,
        lastSecondSeen = positionMs,
        dateFetch = dateFetch,
        dateUpload = dateUpload,
        episodeNumber = episodeNumber.toFloat(),
        sourceOrder = sourceOrder,
        totalSeconds = durationMs,
        fillermark = filler,
        summary = summary,
        previewUrl = previewUrl,
        seasonNumber = seasonNumber,
    )

    private fun MediaTrack.toBackupTracking() = BackupAnimeTracking(
        syncId = trackerId.toInt(),
        libraryId = libraryId ?: 0,
        trackingUrl = remoteUrl,
        title = title,
        lastEpisodeSeen = lastEpisodeSeen.toFloat(),
        totalEpisodes = totalEpisodes.toInt(),
        score = score.toFloat(),
        status = status.toInt(),
        startedWatchingDate = startDate,
        finishedWatchingDate = finishDate,
        private = private,
        mediaId = remoteId,
    )

    companion object {
        const val CHUNK_SIZE = 100

        /** The iOS app writes `shiori-ios`. */
        const val APP_ID = "shiori-android"
    }
}
