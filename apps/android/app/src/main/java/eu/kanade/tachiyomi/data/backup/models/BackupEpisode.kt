// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoNumber
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields as F

@Serializable
class BackupEpisode(
    @ProtoNumber(F.EPISODE_URL) var url: String,
    @ProtoNumber(F.EPISODE_NAME) var name: String,
    @ProtoNumber(F.EPISODE_SCANLATOR) var scanlator: String? = null,
    @ProtoNumber(F.EPISODE_SEEN) var seen: Boolean = false,
    @ProtoNumber(F.EPISODE_BOOKMARK) var bookmark: Boolean = false,
    // Milliseconds in Aniyomi, whatever the name says
    @ProtoNumber(F.EPISODE_LAST_SECOND_SEEN) var lastSecondSeen: Long = 0,
    @ProtoNumber(F.EPISODE_DATE_FETCH) var dateFetch: Long = 0,
    @ProtoNumber(F.EPISODE_DATE_UPLOAD) var dateUpload: Long = 0,
    @ProtoNumber(F.EPISODE_NUMBER) var episodeNumber: Float = 0F,
    @ProtoNumber(F.EPISODE_SOURCE_ORDER) var sourceOrder: Long = 0,
    @ProtoNumber(F.EPISODE_LAST_MODIFIED_AT) var lastModifiedAt: Long = 0,
    @ProtoNumber(F.EPISODE_VERSION) var version: Long = 0,
    @ProtoNumber(F.EPISODE_MEMO) var memo: ByteArray? = null,
    @ProtoNumber(F.EPISODE_TOTAL_SECONDS) var totalSeconds: Long = 0,
    @ProtoNumber(F.EPISODE_FILLERMARK) var fillermark: Boolean = false,
    @ProtoNumber(F.EPISODE_SUMMARY) var summary: String? = null,
    @ProtoNumber(F.EPISODE_PREVIEW_URL) var previewUrl: String? = null,
    @ProtoNumber(F.EPISODE_SEASON_NUMBER) var seasonNumber: Double = -1.0,
)
