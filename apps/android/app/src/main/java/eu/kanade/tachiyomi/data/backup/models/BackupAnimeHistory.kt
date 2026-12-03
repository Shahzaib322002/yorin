// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoNumber
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields as F

/**
 * @property lastRead when the episode was last watched, in epoch milliseconds.
 * @property readDuration milliseconds watched.
 */
@Serializable
data class BackupAnimeHistory(
    @ProtoNumber(F.HISTORY_URL) var url: String,
    @ProtoNumber(F.HISTORY_LAST_READ) var lastRead: Long,
    @ProtoNumber(F.HISTORY_READ_DURATION) var readDuration: Long = 0,
)
