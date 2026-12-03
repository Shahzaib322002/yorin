// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoNumber
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields as F

@Serializable
data class BackupAnimeSource(
    @ProtoNumber(F.SOURCE_NAME) var name: String = "",
    @ProtoNumber(F.SOURCE_ID) var sourceId: Long,
)
