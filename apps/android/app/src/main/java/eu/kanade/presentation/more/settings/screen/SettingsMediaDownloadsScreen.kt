package eu.kanade.presentation.more.settings.screen

import android.text.format.Formatter
import android.widget.Toast
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.more.settings.Preference
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.download.DownloadStorage
import mihon.feature.media.download.MediaCacheSizes
import mihon.feature.media.download.MediaDownloadPreferences
import mihon.feature.media.download.ui.MediaDownloadsScreen
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** Settings › Anime, Movies & TV › Downloads and storage (see docs/media-offline.md). */
object SettingsMediaDownloadsScreen : SearchableSettings {

    @ReadOnlyComposable
    @Composable
    override fun getTitleRes() = MR.strings.pref_media_downloads_storage

    @Composable
    override fun getPreferences(): List<Preference> {
        val context = LocalContext.current
        val navigator = LocalNavigator.currentOrThrow
        val scope = rememberCoroutineScope()
        val graph = remember { context.appGraph }
        val prefs = remember { graph.mediaDownloadPreferences }
        val downloads = remember { graph.mediaDownloads }
        LaunchedEffect(Unit) { downloads.start() }
        val items by downloads.items.collectAsStateWithLifecycle()
        val used = DownloadStorage.total(items)
        var cacheSizes by remember { mutableStateOf<MediaCacheSizes?>(null) }
        LaunchedEffect(Unit) { cacheSizes = graph.mediaCaches.sizes() }
        var confirmRemoveAll by remember { mutableStateOf(false) }
        if (confirmRemoveAll) {
            AlertDialog(
                onDismissRequest = { confirmRemoveAll = false },
                text = { Text(stringResource(MR.strings.media_downloads_remove_all_confirm)) },
                confirmButton = {
                    TextButton(
                        onClick = {
                            confirmRemoveAll = false
                            downloads.removeAll()
                        },
                    ) { Text(stringResource(MR.strings.action_delete)) }
                },
                dismissButton = {
                    TextButton(onClick = {
                        confirmRemoveAll = false
                    }) { Text(stringResource(MR.strings.action_cancel)) }
                },
            )
        }
        val mb: @Composable (Int) -> String = { stringResource(MR.strings.pref_media_cache_mb, it) }

        return listOf(
            Preference.PreferenceGroup(
                title = stringResource(MR.strings.pref_media_download_group),
                preferenceItems = listOf(
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.media_downloads_title),
                        subtitle = if (used > 0) {
                            stringResource(
                                MR.strings.media_downloads_summary,
                                Formatter.formatShortFileSize(context, used),
                            )
                        } else {
                            stringResource(MR.strings.media_downloads_summary_none)
                        },
                        onClick = { navigator.push(MediaDownloadsScreen()) },
                    ),
                    Preference.PreferenceItem.SwitchPreference(
                        preference = prefs.wifiOnly,
                        title = stringResource(MR.strings.pref_media_download_wifi_only),
                    ),
                    Preference.PreferenceItem.ListPreference(
                        preference = prefs.concurrent,
                        entries = MediaDownloadPreferences.CONCURRENT_CHOICES.associateWith { it.toString() },
                        title = stringResource(MR.strings.pref_media_download_concurrent),
                    ),
                    Preference.PreferenceItem.ListPreference(
                        preference = prefs.quality,
                        entries = MediaDownloadPreferences.QUALITY_CHOICES.associateWith {
                            if (it == 0) stringResource(MR.strings.pref_media_download_quality_best) else "${it}p"
                        },
                        title = stringResource(MR.strings.pref_media_download_quality),
                    ),
                    Preference.PreferenceItem.SwitchPreference(
                        preference = prefs.subtitles,
                        title = stringResource(MR.strings.pref_media_download_subtitles),
                    ),
                    Preference.PreferenceItem.SwitchPreference(
                        preference = prefs.deleteAfterWatching,
                        title = stringResource(MR.strings.pref_media_download_delete_watched),
                        subtitle = stringResource(MR.strings.pref_media_download_delete_watched_summary),
                    ),
                ),
            ),
            Preference.PreferenceGroup(
                title = stringResource(MR.strings.pref_media_storage_group),
                preferenceItems = listOf(
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(
                            MR.strings.pref_media_storage_used,
                            Formatter.formatShortFileSize(context, used),
                        ),
                        subtitle = DownloadStorage.perMedia(items).entries
                            .sortedByDescending { it.value }
                            .take(3)
                            .joinToString(" · ") { (mediaId, bytes) ->
                                val title = items.first { it.info.mediaId == mediaId }.info.title
                                "$title ${Formatter.formatShortFileSize(context, bytes)}"
                            }
                            .ifEmpty { null },
                        onClick = { navigator.push(MediaDownloadsScreen()) },
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.media_downloads_remove_all),
                        onClick = { if (items.isNotEmpty()) confirmRemoveAll = true },
                    ),
                ),
            ),
            Preference.PreferenceGroup(
                title = stringResource(MR.strings.pref_media_cache_group),
                preferenceItems = listOf(
                    Preference.PreferenceItem.ListPreference(
                        preference = prefs.imageCacheMb,
                        entries = MediaDownloadPreferences.IMAGE_CACHE_CHOICES.associateWith { mb(it) },
                        title = stringResource(MR.strings.pref_media_cache_images),
                        subtitle = stringResource(MR.strings.pref_media_cache_images_summary),
                        subtitleProvider = { value, entries ->
                            "${entries[value]} · ${context.stringResource(MR.strings.pref_media_cache_images_summary)}"
                        },
                    ),
                    Preference.PreferenceItem.ListPreference(
                        preference = prefs.metadataCacheMb,
                        entries = MediaDownloadPreferences.METADATA_CACHE_CHOICES.associateWith { mb(it) },
                        title = stringResource(MR.strings.pref_media_cache_metadata),
                    ),
                    Preference.PreferenceItem.ListPreference(
                        preference = prefs.stremioCacheMb,
                        entries = MediaDownloadPreferences.STREMIO_CACHE_CHOICES.associateWith { mb(it) },
                        title = stringResource(MR.strings.pref_media_cache_stremio),
                    ),
                    Preference.PreferenceItem.TextPreference(
                        title = stringResource(MR.strings.pref_media_cache_clear),
                        subtitle = cacheSizes?.let {
                            stringResource(
                                MR.strings.pref_media_cache_clear_summary,
                                Formatter.formatShortFileSize(context, it.total),
                            )
                        },
                        onClick = {
                            scope.launch {
                                graph.mediaCaches.clear()
                                cacheSizes = graph.mediaCaches.sizes()
                                Toast.makeText(
                                    context,
                                    context.stringResource(MR.strings.pref_media_cache_cleared),
                                    Toast.LENGTH_SHORT,
                                ).show()
                            }
                        },
                    ),
                ),
            ),
        )
    }
}
