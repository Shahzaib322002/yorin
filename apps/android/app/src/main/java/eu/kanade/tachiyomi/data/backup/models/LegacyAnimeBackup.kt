// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoNumber

/**
 * The anime categories and sources of Aniyomi's old layout, read on import only. Its anime (field 3) stream as
 * entries like those at 501.
 */
@Serializable
class LegacyAnimeBackup(
    @ProtoNumber(MediaBackupFields.LEGACY_ANIME_CATEGORIES) val backupAnimeCategories: List<BackupCategory> =
        emptyList(),
    @ProtoNumber(MediaBackupFields.LEGACY_ANIME_SOURCES) val backupAnimeSources: List<BackupAnimeSource> =
        emptyList(),
)
