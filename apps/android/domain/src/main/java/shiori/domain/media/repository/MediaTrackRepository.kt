package shiori.domain.media.repository

import shiori.domain.media.model.MediaTrack

interface MediaTrackRepository {

    suspend fun getByMediaId(mediaId: Long): List<MediaTrack>

    suspend fun getByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaTrack>>

    /** Inserts or replaces the track of the same media and tracker. */
    suspend fun upsert(track: MediaTrack)

    suspend fun delete(mediaId: Long, trackerId: Long)
}
