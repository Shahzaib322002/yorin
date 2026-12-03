package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsOneOrNull
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import shiori.domain.media.model.RestoredMedia
import shiori.domain.media.model.RestoredMediaHistory
import shiori.domain.media.repository.MediaCategoryRepository
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaRestoreRepository
import shiori.domain.media.repository.MediaTrackRepository
import kotlin.math.max
import shiori.domain.media.model.Media as DomainMedia
import shiori.domain.media.model.MediaEpisode as DomainEpisode
import shiori.domain.media.model.MediaTrack as DomainTrack

/**
 * Merge rules shared with the iOS app (docs/media-backup-format.md): entries match on source and url; favorite is
 * ORed and date added, flags, update strategy, fetch type and season number come from the backup; seen, bookmark
 * and filler are ORed; the
 * later position wins unless the episode is seen; the latest history wins; tracks are upserted.
 */
@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class MediaRestoreRepositoryImpl(
    private val database: MediaDatabase,
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
    private val categoryRepository: MediaCategoryRepository,
    private val trackRepository: MediaTrackRepository,
) : MediaRestoreRepository {

    override suspend fun restore(entries: List<RestoredMedia>): List<Long> {
        return database.transactionWithResult {
            entries.map { entry ->
                // A cancelled restore stops between entries and rolls the whole batch back
                currentCoroutineContext().ensureActive()
                restore(entry)
            }
        }
    }

    private suspend fun restore(entry: RestoredMedia): Long {
        val dbMedia = mediaRepository.getByUrlAndSourceId(entry.media.url, entry.media.sourceId)
        val mediaId = if (dbMedia == null) {
            mediaRepository.insert(entry.media.copy(parentId = null))
        } else {
            mediaRepository.update(merge(entry.media, dbMedia))
            dbMedia.id
        }

        val knownProviders = mediaRepository.getExternalIdsByMediaIds(listOf(mediaId))[mediaId].orEmpty()
            .map { it.provider }
            .toSet()
        entry.externalIds
            .filter { it.provider !in knownProviders }
            .forEach { mediaRepository.upsertExternalId(it.copy(mediaId = mediaId)) }

        if (entry.categoryIds.isNotEmpty()) {
            val current = categoryRepository.getByMediaIds(listOf(mediaId))[mediaId].orEmpty().map { it.id }
            categoryRepository.setMediaCategories(mediaId, (current + entry.categoryIds).distinct())
        }

        restoreEpisodes(mediaId, entry.episodes)
        restoreHistory(mediaId, entry.history)
        restoreTracks(mediaId, entry.tracks)
        return mediaId
    }

    private fun merge(media: DomainMedia, dbMedia: DomainMedia): DomainMedia {
        val details = if (dbMedia.initialized || !media.initialized) dbMedia else media
        val favorite = dbMedia.favorite || media.favorite
        return dbMedia.copy(
            title = details.title.ifBlank { media.title },
            description = details.description ?: media.description,
            genre = details.genre.ifEmpty { media.genre },
            status = details.status,
            thumbnailUrl = details.thumbnailUrl ?: media.thumbnailUrl,
            backgroundUrl = details.backgroundUrl ?: media.backgroundUrl,
            updateStrategy = media.updateStrategy,
            year = dbMedia.year ?: media.year,
            favorite = favorite,
            dateAdded = media.dateAdded.takeIf { it > 0 } ?: dbMedia.dateAdded,
            episodeFlags = media.episodeFlags,
            viewerFlags = media.viewerFlags,
            fetchType = media.fetchType,
            seasonNumber = media.seasonNumber,
            initialized = dbMedia.initialized || media.initialized,
            notes = dbMedia.notes.ifBlank { media.notes },
        )
    }

    private suspend fun restoreEpisodes(mediaId: Long, episodes: List<DomainEpisode>) {
        if (episodes.isEmpty()) return
        val dbEpisodes = episodeRepository.getByMediaId(mediaId).associateBy { it.url }

        val toInsert = mutableListOf<DomainEpisode>()
        val now = System.currentTimeMillis()
        episodes.forEach { episode ->
            val dbEpisode = dbEpisodes[episode.url]
            if (dbEpisode == null) {
                toInsert += episode.copy(mediaId = mediaId, dateFetch = episode.dateFetch.takeIf { it > 0 } ?: now)
                return@forEach
            }
            val seen = dbEpisode.seen || episode.seen
            val merged = dbEpisode.copy(
                seen = seen,
                bookmark = dbEpisode.bookmark || episode.bookmark,
                filler = dbEpisode.filler || episode.filler,
                positionMs = if (seen) dbEpisode.positionMs else max(dbEpisode.positionMs, episode.positionMs),
                durationMs = max(dbEpisode.durationMs, episode.durationMs),
            )
            if (merged != dbEpisode) episodeRepository.update(merged)
        }
        episodeRepository.insert(toInsert)
    }

    private suspend fun restoreHistory(mediaId: Long, history: List<RestoredMediaHistory>) {
        if (history.isEmpty()) return
        val episodeIdsByUrl = episodeRepository.getByMediaId(mediaId).associate { it.url to it.id }
        history.forEach { item ->
            val episodeId = episodeIdsByUrl[item.episodeUrl] ?: return@forEach
            val dbHistory = database.media_historyQueries.getByEpisodeId(episodeId).awaitAsOneOrNull()
            episodeRepository.upsertHistory(
                episodeId = episodeId,
                lastSeen = max(item.lastSeen, dbHistory?.last_seen ?: 0),
                watchDurationMs = max(item.watchDurationMs, dbHistory?.watch_duration_ms ?: 0),
            )
        }
    }

    private suspend fun restoreTracks(mediaId: Long, tracks: List<DomainTrack>) {
        if (tracks.isEmpty()) return
        val dbTracks = trackRepository.getByMediaId(mediaId).associateBy { it.trackerId }
        tracks.forEach { track ->
            val dbTrack = dbTracks[track.trackerId]
            trackRepository.upsert(
                track.copy(
                    mediaId = mediaId,
                    libraryId = track.libraryId ?: dbTrack?.libraryId,
                    lastEpisodeSeen = max(track.lastEpisodeSeen, dbTrack?.lastEpisodeSeen ?: 0.0),
                ),
            )
        }
    }
}
