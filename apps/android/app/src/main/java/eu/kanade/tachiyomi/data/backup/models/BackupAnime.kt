// Adapted from https://github.com/aniyomiorg/aniyomi
// Copyright The Aniyomi Open Source Project, Apache-2.0
package eu.kanade.tachiyomi.data.backup.models

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.protobuf.ProtoNumber
import eu.kanade.tachiyomi.data.backup.models.MediaBackupFields as F

/**
 * Aniyomi's anime entry, field for field, plus our extras from 7700. Fields without a default are always written,
 * because Aniyomi requires them.
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
class BackupAnime(
    @ProtoNumber(F.ANIME_SOURCE) var source: Long,
    @ProtoNumber(F.ANIME_URL) var url: String,
    @ProtoNumber(F.ANIME_TITLE) var title: String = "",
    @ProtoNumber(F.ANIME_ARTIST) var artist: String? = null,
    @ProtoNumber(F.ANIME_AUTHOR) var author: String? = null,
    @ProtoNumber(F.ANIME_DESCRIPTION) var description: String? = null,
    @ProtoNumber(F.ANIME_GENRE) var genre: List<String> = emptyList(),
    @ProtoNumber(F.ANIME_STATUS) var status: Int = 0,
    @ProtoNumber(F.ANIME_THUMBNAIL_URL) var thumbnailUrl: String? = null,
    @ProtoNumber(F.ANIME_DATE_ADDED) var dateAdded: Long = 0,
    @ProtoNumber(F.ANIME_EPISODES) var episodes: List<BackupEpisode> = emptyList(),
    // The order of each category, as for manga
    @ProtoNumber(F.ANIME_CATEGORIES) var categories: List<Long> = emptyList(),
    @ProtoNumber(F.ANIME_TRACKING) var tracking: List<BackupAnimeTracking> = emptyList(),
    // Always written, as the iOS app does, though Aniyomi reads absent as true
    @EncodeDefault @ProtoNumber(F.ANIME_FAVORITE) var favorite: Boolean = true,
    @ProtoNumber(F.ANIME_EPISODE_FLAGS) var episodeFlags: Int = 0,
    @ProtoNumber(F.ANIME_VIEWER_FLAGS) var viewer_flags: Int = 0,
    @ProtoNumber(F.ANIME_HISTORY) var history: List<BackupAnimeHistory> = emptyList(),
    // Aniyomi's AnimeUpdateStrategy ordinal: 0 always update, 1 only fetch once
    @ProtoNumber(F.ANIME_UPDATE_STRATEGY) var updateStrategy: Int = 0,
    @ProtoNumber(F.ANIME_LAST_MODIFIED_AT) var lastModifiedAt: Long = 0,
    @ProtoNumber(F.ANIME_FAVORITE_MODIFIED_AT) var favoriteModifiedAt: Long? = null,
    @ProtoNumber(F.ANIME_VERSION) var version: Long = 0,
    @ProtoNumber(F.ANIME_MEMO) var memo: ByteArray? = null,
    @ProtoNumber(F.ANIME_BACKGROUND_URL) var backgroundUrl: String? = null,
    @ProtoNumber(F.ANIME_PARENT_ID) var parentId: Long? = null,
    // Only links seasons to their parent within one backup
    @ProtoNumber(F.ANIME_ID) var id: Long? = null,
    @ProtoNumber(F.ANIME_SEASON_FLAGS) var seasonFlags: Long = 0,
    @ProtoNumber(F.ANIME_SEASON_NUMBER) var seasonNumber: Double = -1.0,
    @ProtoNumber(F.ANIME_SEASON_SOURCE_ORDER) var seasonSourceOrder: Long = 0,
    // Aniyomi's FetchType ordinal: 0 seasons, 1 episodes
    @ProtoNumber(F.ANIME_FETCH_TYPE) var fetchType: Int = 1,
    @ProtoNumber(F.ANIME_KIND) var kind: Int = 0,
    @ProtoNumber(F.ANIME_EXTERNAL_IDS) var externalIds: List<BackupExternalId> = emptyList(),
    @ProtoNumber(F.ANIME_YEAR) var year: Int? = null,
    @ProtoNumber(F.ANIME_STREMIO_REF) var stremioRef: BackupStremioRef? = null,
)

@Serializable
data class BackupExternalId(
    @ProtoNumber(F.EXTERNAL_ID_PROVIDER) val provider: String = "",
    @ProtoNumber(F.EXTERNAL_ID_VALUE) val value: String = "",
)

/** @property type the Stremio type, e.g. `series` or `movie`. */
@Serializable
data class BackupStremioRef(
    @ProtoNumber(F.STREMIO_REF_TYPE) val type: String = "",
    @ProtoNumber(F.STREMIO_REF_ID) val id: String = "",
)
