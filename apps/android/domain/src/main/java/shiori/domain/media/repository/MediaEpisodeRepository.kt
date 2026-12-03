package shiori.domain.media.repository

import kotlinx.coroutines.flow.Flow
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaHistory

interface MediaEpisodeRepository {

    suspend fun getByMediaId(mediaId: Long): List<MediaEpisode>

    fun getByMediaIdAsFlow(mediaId: Long): Flow<List<MediaEpisode>>

    suspend fun getByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaEpisode>>

    /** @return the new ids, in order. */
    suspend fun insert(episodes: List<MediaEpisode>): List<Long>

    suspend fun update(episode: MediaEpisode)

    /** Removes episode rows (duplicates merged by sync). */
    suspend fun delete(ids: List<Long>) {}

    suspend fun updateUrl(id: Long, url: String): Unit = throw UnsupportedOperationException()

    suspend fun updateProgress(id: Long, seen: Boolean, positionMs: Long, durationMs: Long)

    suspend fun getHistoryByMediaIds(mediaIds: List<Long>): Map<Long, List<MediaHistory>>

    suspend fun upsertHistory(episodeId: Long, lastSeen: Long, watchDurationMs: Long)
}
