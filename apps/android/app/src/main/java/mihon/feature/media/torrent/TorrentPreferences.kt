package mihon.feature.media.torrent

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

/** Settings › Anime, Movies & TV › Torrent streaming. */
@Inject
@SingleIn(AppScope::class)
class TorrentPreferences(preferenceStore: PreferenceStore) {

    /**
     * On by default; with [requireVpn] (opt-in) torrents stay hidden until a VPN is connected. The
     * first torrent picked shows the P2P warning ([warningSeen]).
     */
    val enabled: Preference<Boolean> = preferenceStore.getBoolean("pref_torrent_streaming", true)

    /** "Only when a VPN is connected" (off by default). */
    val requireVpn: Preference<Boolean> = preferenceStore.getBoolean("pref_torrent_require_vpn", false)

    val cacheGb: Preference<Int> = preferenceStore.getInt("pref_torrent_cache_gb", 2)

    val warningSeen: Preference<Boolean> =
        preferenceStore.getBoolean(Preference.appStateKey("torrent_warning_seen"), false)

    companion object {
        val CACHE_CHOICES = listOf(1, 2, 5, 10)
    }
}
