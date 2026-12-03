package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOne
import app.cash.sqldelight.coroutines.asFlow
import app.cash.sqldelight.coroutines.mapToList
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory
import shiori.domain.media.repository.MediaEpisodeRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class MediaEpisodeRepositoryImpl(
    private val database: MediaDatabase,
) : MediaEpisodeRepository {

    override suspend fun getByMediaId(mediaId: Long): List<MediaEpisode> {
        return database.media_episodeQueries.getByMediaId(mediaId).awaitAsList().map { it.toDomain() }
    }

    override fun getByMediaIdAsFlow(mediaId: Long): Flow<List<MediaEpisode>> {
        return database.media_episodeQueries.getByMediaId(mediaId).asFlow().mapToList(Dispatchers.IO)
            .map { rows -> rows.map { it.toDomain() } }
    }

    override suspend fun getByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaEpisode>> {
        return database.media_episodeQueries.getByMediaIds(mediaIds)
            .awaitAsList()
            .map { it.toDomain() }
            .groupBy { it.mediaId }
    }

    override suspend fun insert(episodes: List<MediaEpisode>): List<Long> {
        return database.transactionWithResult {
            episodes.map { episode ->
                database.media_episodeQueries.insert(
                    mediaId = episode.mediaId,
                    url = episode.url,
                    name = episode.name,
                    scanlator = episode.scanlator,
                    episodeNumber = episode.episodeNumber,
                    seasonNumber = episode.seasonNumber,
                    sourceOrder = episode.sourceOrder,
                    dateUpload = episode.dateUpload,
                    dateFetch = episode.dateFetch,
                    seen = episode.seen,
                    bookmark = episode.bookmark,
                    filler = episode.filler,
                    positionMs = episode.positionMs,
                    durationMs = episode.durationMs,
                    summary = episode.summary,
                    previewUrl = episode.previewUrl,
                ).awaitAsOne()
            }
        }
    }

    override suspend fun update(episode: MediaEpisode) {
        database.media_episodeQueries.update(
            name = episode.name,
            scanlator = episode.scanlator,
            episodeNumber = episode.episodeNumber,
            seasonNumber = episode.seasonNumber,
            sourceOrder = episode.sourceOrder,
            dateUpload = episode.dateUpload,
            dateFetch = episode.dateFetch,
            seen = episode.seen,
            bookmark = episode.bookmark,
            filler = episode.filler,
            positionMs = episode.positionMs,
            durationMs = episode.durationMs,
            summary = episode.summary,
            previewUrl = episode.previewUrl,
            id = episode.id,
        )
    }

    override suspend fun delete(ids: List<Long>) {
        if (ids.isNotEmpty()) database.media_episodeQueries.deleteByIds(ids)
    }

    override suspend fun updateUrl(id: Long, url: String) {
        database.media_episodeQueries.updateUrl(url = url, id = id)
    }

    override suspend fun updateProgress(id: Long, seen: Boolean, positionMs: Long, durationMs: Long) {
        database.media_episodeQueries.updateProgress(
            seen = seen,
            positionMs = positionMs,
            durationMs = durationMs,
            id = id,
        )
    }

    override suspend fun getHistoryByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaHistory>> {
        return database.media_historyQueries.getHistoryByMediaIds(mediaIds) { mediaId, id, episodeId, lastSeen, ms ->
            mediaId to MediaHistory(id, episodeId, lastSeen, ms)
        }
            .awaitAsList()
            .groupBy({ it.first }, { it.second })
    }

    override suspend fun upsertHistory(episodeId: Long, lastSeen: Long, watchDurationMs: Long) {
        database.media_historyQueries.upsert(
            episodeId = episodeId,
            lastSeen = lastSeen,
            watchDurationMs = watchDurationMs,
        )
    }
}
