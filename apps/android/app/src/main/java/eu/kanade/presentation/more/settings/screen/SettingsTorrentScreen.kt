package eu.kanade.presentation.more.settings.screen

import android.text.format.Formatter
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import eu.kanade.presentation.more.settings.Preference
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.torrent.TorrentGate
import mihon.feature.media.torrent.TorrentPreferences
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/**
 * Settings › Anime, Movies & TV › Torrent streaming: the switch, "Only when a VPN is connected" (on by default), the
 * cache cap and clearing it. The P2P warning comes with the first torrent picked, not here.
 */
object SettingsTorrentScreen : SearchableSettings {

    @ReadOnlyComposable
    @Composable
    override fun getTitleRes() = MR.strings.torrent_streaming

    @Composable
    override fun getPreferences(): List<Preference> {
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val torrents = remember { context.appGraph.torrentStreaming }
        val prefs = remember { context.appGraph.torrentPreferences }
        val enabled by prefs.enabled.collectAsState()
        val requireVpn by prefs.requireVpn.collectAsState()
        var cacheBytes by remember { mutableStateOf<Long?>(null) }
        LaunchedEffect(Unit) { cacheBytes = torrents.cacheSize() }
        // Checked again whenever the switches change; a VPN connected meanwhile shows on the next visit.
        val gate = remember(enabled, requireVpn) { torrents.gate() }

        return listOf(
            Preference.PreferenceItem.SwitchPreference(
                preference = prefs.enabled,
                title = stringResource(MR.strings.torrent_streaming),
                // The summary carries the words settings search finds it by (torrent, magnet, P2P).
                subtitle = listOfNotNull(
                    stringResource(MR.strings.torrent_streaming_summary),
                    stringResource(MR.strings.torrent_unavailable).takeIf { gate == TorrentGate.UNAVAILABLE },
                ).joinToString("\n"),
            ),
            Preference.PreferenceItem.SwitchPreference(
                preference = prefs.requireVpn,
                title = stringResource(MR.strings.torrent_require_vpn),
                subtitle = when {
                    !enabled || !requireVpn -> null
                    gate == TorrentGate.NEEDS_VPN -> stringResource(MR.strings.torrent_vpn_none)
                    else -> stringResource(MR.strings.torrent_vpn_connected)
                },
            ),
            Preference.PreferenceItem.ListPreference(
                preference = prefs.cacheGb,
                entries = TorrentPreferences.CACHE_CHOICES.associateWith {
                    stringResource(MR.strings.torrent_cache_gb, it)
                },
                title = stringResource(MR.strings.torrent_cache_size),
            ),
            Preference.PreferenceItem.TextPreference(
                title = stringResource(MR.strings.torrent_cache_clear),
                subtitle = cacheBytes?.let {
                    stringResource(MR.strings.torrent_cache_clear_summary, Formatter.formatShortFileSize(context, it))
                },
                onClick = {
                    scope.launch {
                        torrents.clear()
                        cacheBytes = torrents.cacheSize()
                        Toast.makeText(
                            context,
                            context.stringResource(MR.strings.torrent_cache_cleared),
                            Toast.LENGTH_SHORT,
                        ).show()
                    }
                },
            ),
            Preference.PreferenceItem.InfoPreference(stringResource(MR.strings.torrent_about)),
        )
    }
}
