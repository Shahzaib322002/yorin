package eu.kanade.tachiyomi.data.backup.restore.restorers

import dev.zacsweers.metro.Inject
import eu.kanade.tachiyomi.data.backup.models.BackupAnime
import eu.kanade.tachiyomi.data.backup.models.BackupCategory
import eu.kanade.tachiyomi.data.backup.models.ShioriExtras
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.chunked
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSourceRepo
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.model.RestoredMedia
import shiori.domain.media.model.RestoredMediaHistory
import shiori.domain.media.model.StremioAddon
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaRestoreRepository
import shiori.domain.media.repository.MediaSourceRepoRepository
import shiori.domain.media.repository.StremioAddonRepository

@Inject
class AnimeRestorer(
    private val restoreRepository: MediaRestoreRepository,
    private val mediaRepository: MediaRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val stremioAddonRepository: StremioAddonRepository,
    private val mediaSourceRepoRepository: MediaSourceRepoRepository,
) {

    /**
     * Restores the categories, then [entries] in chunks, then [extras]. A chunk that fails is retried entry by
     * entry, and each entry that still fails goes to [onError].
     */
    suspend fun restore(
        entries: Flow<BackupAnime>,
        backupCategories: List<BackupCategory>,
        extras: ShioriExtras?,
        onError: (BackupAnime, Exception) -> Unit,
        onProgress: (BackupAnime) -> Unit,
    ) {
        val categoryIdsByOrder = restoreCategories(backupCategories)
        // Seasons point at their parent by its id in the backup, which may sit in any chunk
        val idsByBackupId = mutableMapOf<Long, Long>()
        val parentsByChildId = mutableMapOf<Long, Long>()

        entries.chunked(CHUNK_SIZE).collect { chunk ->
            val restored = try {
                currentCoroutineContext().ensureActive()
                chunk.zip(restoreRepository.restore(chunk.map { it.toRestoredMedia(categoryIdsByOrder) }))
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                chunk.mapNotNull { entry ->
                    try {
                        entry to restoreRepository.restore(listOf(entry.toRestoredMedia(categoryIdsByOrder))).single()
                    } catch (e: Exception) {
                        currentCoroutineContext().ensureActive()
                        onError(entry, e)
                        null
                    }
                }
            }
            restored.forEach { (entry, id) ->
                entry.id?.let { idsByBackupId[it] = id }
                entry.parentId?.let { parentsByChildId[id] = it }
            }
            chunk.forEach(onProgress)
        }

        parentsByChildId.forEach { (childId, backupParentId) ->
            idsByBackupId[backupParentId]?.let { mediaRepository.setParent(childId, it) }
        }
        extras?.let { restoreExtras(it) }
    }

    /** @return the library id of each backup category, by its order in the backup. */
    private suspend fun restoreCategories(backupCategories: List<BackupCategory>): Map<Long, Long> {
        // Matched case-insensitively, as the iOS app does
        val idsByName = categoryRepository.getAll().associate { it.name.lowercase() to it.id }.toMutableMap()
        return backupCategories.sortedBy { it.order }.associate { category ->
            val id = idsByName.getOrPut(category.name.lowercase()) {
                categoryRepository.insert(category.name, category.flags)
            }
            category.order to id
        }
    }

    private suspend fun restoreExtras(extras: ShioriExtras) {
        extras.stremioAddons.forEach {
            stremioAddonRepository.insertIfAbsent(
                StremioAddon(it.transportUrl, it.manifestJson, it.position, it.enabled, it.addedAt),
            )
        }
        extras.mediaSourceRepos.forEach {
            mediaSourceRepoRepository.insertIfAbsent(MediaSourceRepo(it.url, it.name, it.kind, it.signingKey))
        }
    }

    private fun BackupAnime.toRestoredMedia(categoryIdsByOrder: Map<Long, Long>) = RestoredMedia(
        media = Media.create(sourceId = source, url = url, title = title).copy(
            kind = MediaKind.from(kind.toLong()),
            description = description,
            genre = genre,
            status = status.toLong(),
            thumbnailUrl = thumbnailUrl,
            backgroundUrl = backgroundUrl,
            year = year,
            favorite = favorite,
            dateAdded = dateAdded,
            episodeFlags = episodeFlags.toLong(),
            viewerFlags = viewer_flags.toLong(),
            updateStrategy = updateStrategy.toLong(),
            seasonNumber = seasonNumber,
            fetchType = fetchType.toLong(),
        ),
        externalIds = externalIds.map { MediaExternalId(-1, it.provider, it.value) } +
            listOfNotNull(
                stremioRef?.let { MediaExternalId(-1, MediaExternalId.STREMIO_PREFIX + it.type, it.id) },
            ),
        episodes = episodes.map {
            MediaEpisode.create(url = it.url, name = it.name).copy(
                scanlator = it.scanlator,
                episodeNumber = it.episodeNumber.toDouble(),
                seasonNumber = it.seasonNumber,
                sourceOrder = it.sourceOrder,
                dateUpload = it.dateUpload,
                dateFetch = it.dateFetch,
                seen = it.seen,
                bookmark = it.bookmark,
                filler = it.fillermark,
                positionMs = it.lastSecondSeen,
                durationMs = it.totalSeconds,
                summary = it.summary,
                previewUrl = it.previewUrl,
            )
        },
        categoryIds = categories.mapNotNull { categoryIdsByOrder[it] },
        history = history.map { RestoredMediaHistory(it.url, it.lastRead, it.readDuration) },
        tracks = tracking.map {
            MediaTrack(
                id = -1,
                mediaId = -1,
                trackerId = it.syncId.toLong(),
                remoteId = if (it.mediaIdInt != 0) it.mediaIdInt.toLong() else it.mediaId,
                libraryId = it.libraryId.takeIf { id -> id != 0L },
                title = it.title,
                lastEpisodeSeen = it.lastEpisodeSeen.toDouble(),
                totalEpisodes = it.totalEpisodes.toLong(),
                status = it.status.toLong(),
                score = it.score.toDouble(),
                remoteUrl = it.trackingUrl,
                startDate = it.startedWatchingDate,
                finishDate = it.finishedWatchingDate,
                private = it.private,
            )
        },
    )

    companion object {
        private const val CHUNK_SIZE = 100
    }
}
