package eu.kanade.tachiyomi.data.backup.models

/**
 * Every protobuf field number the media backup uses, shared with the iOS app. Aniyomi's numbers come from its
 * backup models, so Aniyomi restores the anime; ours start at 7700. See docs/media-backup-format.md.
 *
 * Aniyomi treats a backup as legacy when 500 is absent or true and 103 has entries, so 500 is written false and
 * the legacy fields 3, 4, 103, 504 and 506 of [Backup] are never written.
 */
object MediaBackupFields {
    const val BACKUP_IS_LEGACY = 500
    const val BACKUP_ANIME = 501
    const val BACKUP_ANIME_CATEGORIES = 502
    const val BACKUP_ANIME_SOURCES = 503
    const val BACKUP_SHIORI_EXTRAS = 7700

    /** Aniyomi's old layout, read on import and never written. */
    const val LEGACY_ANIME = 3
    const val LEGACY_ANIME_CATEGORIES = 4
    const val LEGACY_ANIME_SOURCES = 103

    const val ANIME_SOURCE = 1
    const val ANIME_URL = 2
    const val ANIME_TITLE = 3
    const val ANIME_ARTIST = 4
    const val ANIME_AUTHOR = 5
    const val ANIME_DESCRIPTION = 6
    const val ANIME_GENRE = 7
    const val ANIME_STATUS = 8
    const val ANIME_THUMBNAIL_URL = 9
    const val ANIME_DATE_ADDED = 13
    const val ANIME_EPISODES = 16
    const val ANIME_CATEGORIES = 17
    const val ANIME_TRACKING = 18
    const val ANIME_FAVORITE = 100
    const val ANIME_EPISODE_FLAGS = 101
    const val ANIME_VIEWER_FLAGS = 103
    const val ANIME_HISTORY = 104
    const val ANIME_UPDATE_STRATEGY = 105
    const val ANIME_LAST_MODIFIED_AT = 106
    const val ANIME_FAVORITE_MODIFIED_AT = 107
    const val ANIME_VERSION = 109
    const val ANIME_MEMO = 112
    const val ANIME_BACKGROUND_URL = 500

    // 501 is a broken field in Aniyomi and is never used
    const val ANIME_PARENT_ID = 502
    const val ANIME_ID = 503
    const val ANIME_SEASON_FLAGS = 504
    const val ANIME_SEASON_NUMBER = 505
    const val ANIME_SEASON_SOURCE_ORDER = 506
    const val ANIME_FETCH_TYPE = 507
    const val ANIME_KIND = 7700
    const val ANIME_EXTERNAL_IDS = 7701
    const val ANIME_YEAR = 7702
    const val ANIME_STREMIO_REF = 7703

    const val EPISODE_URL = 1
    const val EPISODE_NAME = 2
    const val EPISODE_SCANLATOR = 3
    const val EPISODE_SEEN = 4
    const val EPISODE_BOOKMARK = 5

    /** Milliseconds, despite the name: Aniyomi stores the player position times 1000. */
    const val EPISODE_LAST_SECOND_SEEN = 6
    const val EPISODE_DATE_FETCH = 7
    const val EPISODE_DATE_UPLOAD = 8
    const val EPISODE_NUMBER = 9
    const val EPISODE_SOURCE_ORDER = 10
    const val EPISODE_LAST_MODIFIED_AT = 11
    const val EPISODE_VERSION = 12
    const val EPISODE_MEMO = 13

    /** Milliseconds, like [EPISODE_LAST_SECOND_SEEN]. */
    const val EPISODE_TOTAL_SECONDS = 16
    const val EPISODE_FILLERMARK = 501
    const val EPISODE_SUMMARY = 502
    const val EPISODE_PREVIEW_URL = 503
    const val EPISODE_SEASON_NUMBER = 7700

    const val HISTORY_URL = 1
    const val HISTORY_LAST_READ = 2
    const val HISTORY_READ_DURATION = 3

    const val TRACKING_SYNC_ID = 1
    const val TRACKING_LIBRARY_ID = 2
    const val TRACKING_MEDIA_ID_INT = 3
    const val TRACKING_URL = 4
    const val TRACKING_TITLE = 5
    const val TRACKING_LAST_EPISODE_SEEN = 6
    const val TRACKING_TOTAL_EPISODES = 7
    const val TRACKING_SCORE = 8
    const val TRACKING_STATUS = 9
    const val TRACKING_STARTED = 10
    const val TRACKING_FINISHED = 11
    const val TRACKING_PRIVATE = 12
    const val TRACKING_MEDIA_ID = 100

    const val SOURCE_NAME = 1
    const val SOURCE_ID = 2

    const val EXTERNAL_ID_PROVIDER = 1
    const val EXTERNAL_ID_VALUE = 2

    const val STREMIO_REF_TYPE = 1
    const val STREMIO_REF_ID = 2

    const val EXTRAS_FORMAT_VERSION = 1
    const val EXTRAS_APP_ID = 2
    const val EXTRAS_STREMIO_ADDONS = 3
    const val EXTRAS_MEDIA_SOURCE_REPOS = 4
    const val EXTRAS_SETTINGS = 5

    const val ADDON_TRANSPORT_URL = 1
    const val ADDON_MANIFEST_JSON = 2
    const val ADDON_POSITION = 3
    const val ADDON_ENABLED = 4
    const val ADDON_ADDED_AT = 5

    const val REPO_URL = 1
    const val REPO_NAME = 2
    const val REPO_KIND = 3
    const val REPO_SIGNING_KEY = 4

    const val SETTING_KEY = 1
    const val SETTING_BOOL = 2
    const val SETTING_SINT64 = 3
    const val SETTING_DOUBLE = 4
    const val SETTING_STRING = 5
    const val SETTING_STRINGS = 6

    /** Aniyomi's tracker ids, which the anime trackers keep. */
    const val TRACKER_MAL = 1
    const val TRACKER_ANILIST = 2
    const val TRACKER_KITSU = 3
    const val TRACKER_SIMKL = 101

    /** Ours, as Aniyomi has no Trakt. */
    const val TRACKER_TRAKT = 7701

    const val EXTRAS_CURRENT_FORMAT_VERSION = 1
}
