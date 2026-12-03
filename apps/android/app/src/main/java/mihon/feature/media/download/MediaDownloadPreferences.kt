package mihon.feature.media.download

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

/** Settings › Anime, Movies & TV › Downloads and storage. */
@Inject
@SingleIn(AppScope::class)
class MediaDownloadPreferences(preferenceStore: PreferenceStore) {

    val wifiOnly: Preference<Boolean> = preferenceStore.getBoolean("pref_media_download_wifi_only", true)

    /** How many episodes download at once. */
    val concurrent: Preference<Int> = preferenceStore.getInt("pref_media_download_concurrent", 2)

    /** Preferred height of a downloaded video; 0 takes the best there is. */
    val quality: Preference<Int> = preferenceStore.getInt("pref_media_download_quality", 720)

    val subtitles: Preference<Boolean> = preferenceStore.getBoolean("pref_media_download_subtitles", true)

    /** Removes an episode's download once it is watched and the player closes. */
    val deleteAfterWatching: Preference<Boolean> =
        preferenceStore.getBoolean("pref_media_download_delete_watched", false)

    /** Coil's disk cache (covers, banners, stills), in MB; applies from the next start. */
    val imageCacheMb: Preference<Int> = preferenceStore.getInt("pref_media_cache_images_mb", 250)

    /** AniList and ani.zip answers, in MB. */
    val metadataCacheMb: Preference<Int> = preferenceStore.getInt("pref_media_cache_metadata_mb", 50)

    /** Stremio add-on answers (catalogs, meta, streams), in MB. */
    val stremioCacheMb: Preference<Int> = preferenceStore.getInt("pref_media_cache_stremio_mb", 25)

    companion object {
        val CONCURRENT_CHOICES = listOf(1, 2, 3)
        val QUALITY_CHOICES = listOf(0, 1080, 720, 480, 360)
        val IMAGE_CACHE_CHOICES = listOf(100, 250, 500, 1000)
        val METADATA_CACHE_CHOICES = listOf(25, 50, 100, 200)
        val STREMIO_CACHE_CHOICES = listOf(10, 25, 50, 100)
    }
}
