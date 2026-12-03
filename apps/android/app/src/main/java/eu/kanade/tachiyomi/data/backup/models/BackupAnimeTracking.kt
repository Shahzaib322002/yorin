// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoNumber
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields as F

/**
 * @property syncId Aniyomi's tracker id: MAL 1, AniList 2, Kitsu 3, Simkl 101.
 */
@Serializable
data class BackupAnimeTracking(
    @ProtoNumber(F.TRACKING_SYNC_ID) var syncId: Int,
    @ProtoNumber(F.TRACKING_LIBRARY_ID) var libraryId: Long,
    // Read for old backups, never written
    @ProtoNumber(F.TRACKING_MEDIA_ID_INT) var mediaIdInt: Int = 0,
    @ProtoNumber(F.TRACKING_URL) var trackingUrl: String = "",
    @ProtoNumber(F.TRACKING_TITLE) var title: String = "",
    @ProtoNumber(F.TRACKING_LAST_EPISODE_SEEN) var lastEpisodeSeen: Float = 0F,
    @ProtoNumber(F.TRACKING_TOTAL_EPISODES) var totalEpisodes: Int = 0,
    @ProtoNumber(F.TRACKING_SCORE) var score: Float = 0F,
    @ProtoNumber(F.TRACKING_STATUS) var status: Int = 0,
    @ProtoNumber(F.TRACKING_STARTED) var startedWatchingDate: Long = 0,
    @ProtoNumber(F.TRACKING_FINISHED) var finishedWatchingDate: Long = 0,
    @ProtoNumber(F.TRACKING_PRIVATE) var private: Boolean = false,
    @ProtoNumber(F.TRACKING_MEDIA_ID) var mediaId: Long = 0,
)
