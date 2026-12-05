package mihon.feature.media.stremio

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

@Inject
@SingleIn(AppScope::class)
class StremioPreferences(private val preferenceStore: PreferenceStore) {

    /** Whether Cinemeta and OpenSubtitles were seeded; a user who removes them doesn't get them back. */
    val seeded: Preference<Boolean> = preferenceStore.getBoolean(Preference.appStateKey("stremio_seeded"), false)

    val lastRefresh: Preference<Long> = preferenceStore.getLong(Preference.appStateKey("stremio_refreshed"), 0)

    /** Movies & TV Discover rows, as in Anime's Edit Discover: order (comma-separated ids) and hidden ids. */
    val discoverOrder: Preference<String> = preferenceStore.getString("pref_tv_discover_order", "")
    val discoverHidden: Preference<Set<String>> = preferenceStore.getStringSet("pref_tv_discover_hidden", emptySet())

    fun resetDiscover() {
        discoverOrder.delete()
        discoverHidden.delete()
    }
}
