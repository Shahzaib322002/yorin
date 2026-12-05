package eu.kanade.presentation.more.settings.screen

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.more.settings.Preference
import mihon.app.di.appGraph
import mihon.feature.media.discover.DiscoverLayout
import mihon.feature.media.discover.DiscoverViewModel
import mihon.feature.media.discover.ui.EditDiscoverSheet
import mihon.feature.media.discover.ui.rowTitles
import mihon.feature.media.ui.ManageModesSheet
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/** Settings › Anime, Movies & TV: the switch, and everything media in one place (modes, Watching, sources, tracking). */
object SettingsMediaScreen : SearchableSettings {

    @ReadOnlyComposable
    @Composable
    override fun getTitleRes() = MR.strings.pref_media_enabled

    @Composable
    override fun getPreferences(): List<Preference> {
        val context = LocalContext.current
        val navigator = LocalNavigator.currentOrThrow
        val preferences = remember { context.appGraph.mediaPreferences }
        val enabled by preferences.enabled.collectAsState()
        val torrentsOn by remember { context.appGraph.torrentPreferences.enabled }.collectAsState()
        val torBoxOn by remember { context.appGraph.torBox.connected }.collectAsState()
        var manageModes by remember { mutableStateOf(false) }
        if (manageModes) ManageModesSheet(onDismissRequest = { manageModes = false })
        val discoverPreferences = remember { context.appGraph.discoverPreferences }
        var editDiscover by remember { mutableStateOf(false) }
        if (editDiscover) {
            val installed by context.appGraph.mediaSourceManager.installed.collectAsState()
            val sources = installed.orEmpty().values.filter { source ->
                source.entry.type.isEmpty() || source.entry.type.any { it.equals("anime", true) }
            }
            val order by discoverPreferences.order.collectAsState()
            val available = DiscoverLayout.ordered(
                DiscoverLayout.decode(order),
                DiscoverLayout.defaultOrder + sources.map { DiscoverLayout.sourceRowId(it.id) },
            )
            val titles = rowTitles(DiscoverViewModel.State(sourceNames = sources.associate { it.id to it.entry.name }))
            EditDiscoverSheet(available, titles, onDismissRequest = { editDiscover = false })
        }
        return listOfNotNull(
            Preference.PreferenceItem.SwitchPreference(
                preference = preferences.enabled,
                title = stringResource(MR.strings.pref_media_enabled),
                subtitle = stringResource(MR.strings.pref_media_enabled_summary),
            ),
            Preference.PreferenceGroup(
                title = stringResource(MR.strings.pref_media_hub_group),
                preferenceItems = listOf(
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.media_manage_modes_title),
                        onClick = { manageModes = true },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.pref_category_watching),
                        subtitle = stringResource(MR.strings.pref_watching_summary),
                        onClick = { navigator.push(SettingsWatchingScreen) },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.pref_media_downloads_storage),
                        subtitle = stringResource(MR.strings.pref_media_downloads_storage_summary),
                        onClick = { navigator.push(SettingsMediaDownloadsScreen) },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.torrent_streaming),
                        subtitle = stringResource(if (torrentsOn) MR.strings.on else MR.strings.off),
                        onClick = { navigator.push(SettingsTorrentScreen) },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.torbox_debrid),
                        subtitle = if (torBoxOn) {
                            stringResource(MR.strings.torbox_title)
                        } else {
                            stringResource(MR.strings.torbox_summary)
                        },
                        onClick = { navigator.push(SettingsTorBoxScreen) },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.pref_media_sources),
                        onClick = { navigator.push(MediaExtensionsScreen()) },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.pref_category_tracking),
                        onClick = { navigator.push(SettingsTrackingScreen) },
                    ),
                ),
            ).takeIf { enabled },
            Preference.PreferenceGroup(
                title = stringResource(MR.strings.discover_title),
                preferenceItems = listOf(
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.discover_edit),
                        subtitle = stringResource(MR.strings.discover_edit_summary),
                        onClick = { editDiscover = true },
                    ),
                    Preference.PreferenceItem.SwitchPreference(
                        preference = discoverPreferences.adult,
                        title = stringResource(MR.strings.discover_adult),
                        subtitle = stringResource(MR.strings.discover_adult_summary),
                    ),
                ),
            ).takeIf { enabled },
        )
    }
}
