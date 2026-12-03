package mihon.feature.media.stremio

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

@Inject
@SingleIn(AppScope::class)
class StremioPreferences(private val preferenceStore: PreferenceStore) {

    /** "Use for anime" (Anime › Sources › Add-ons), per manifest id; unset until the user changes it. */
    fun animeSwitch(manifestId: String): Preference<Boolean> =
        preferenceStore.getBoolean(AnimeStremio.prefKey(manifestId), false)

    /** Whether the add-on is asked for anime episodes: the user's switch, else on for add-ons that take Kitsu ids. */
    fun usesForAnime(manifest: StremioManifest): Boolean {
        val switch = animeSwitch(manifest.id)
        return AnimeStremio.useForAnime(manifest, if (switch.isSet()) switch.get() else null)
    }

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
