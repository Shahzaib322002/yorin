package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitAsList
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesBinding
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import shiori.domain.media.model.MediaTrack
import shiori.domain.media.repository.MediaTrackRepository

@Inject
@SingleIn(AppScope::class)
@ContributesBinding(AppScope::class)
class MediaTrackRepositoryImpl(
    private val database: MediaDatabase,
) : MediaTrackRepository {

    override suspend fun getByMediaId(mediaId: Long): List<MediaTrack> {
        return database.media_trackQueries.getByMediaId(mediaId).awaitAsList().map { it.toDomain() }
    }

    override suspend fun getByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaTrack>> {
        return database.media_trackQueries.getByMediaIds(mediaIds)
            .awaitAsList()
            .map { it.toDomain() }
            .groupBy { it.mediaId }
    }

    override suspend fun upsert(track: MediaTrack) {
        database.media_trackQueries.upsert(
            mediaId = track.mediaId,
            trackerId = track.trackerId,
            remoteId = track.remoteId,
            libraryId = track.libraryId,
            title = track.title,
            lastEpisodeSeen = track.lastEpisodeSeen,
            totalEpisodes = track.totalEpisodes,
            status = track.status,
            score = track.score,
            remoteUrl = track.remoteUrl,
            startDate = track.startDate,
            finishDate = track.finishDate,
            `private` = track.private,
        )
    }

    override suspend fun delete(mediaId: Long, trackerId: Long) {
        database.media_trackQueries.delete(mediaId, trackerId)
    }
}
