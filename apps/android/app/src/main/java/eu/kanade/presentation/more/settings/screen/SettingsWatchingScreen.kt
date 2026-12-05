package eu.kanade.presentation.more.settings.screen

import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.more.settings.Preference
import eu.kanade.presentation.player.SubtitleStyleEditor
import eu.kanade.tachiyomi.ui.player.CellularStreaming
import eu.kanade.tachiyomi.ui.player.PlayButton
import eu.kanade.tachiyomi.ui.player.PlayerFit
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import eu.kanade.tachiyomi.ui.player.ResumeBehaviour
import mihon.app.di.appGraph
import mihon.feature.media.core.MediaLanguage
import mihon.feature.media.core.SkipMode
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** Settings › Watching: player defaults, playback flow, audio and subtitles, quality and data. Media only. */
object SettingsWatchingScreen : SearchableSettings {

    @ReadOnlyComposable
    @Composable
    override fun getTitleRes() = MR.strings.pref_category_watching

    @Composable
    override fun getPreferences(): List<Preference> {
        val context = LocalContext.current
        val prefs = remember { context.appGraph.playerPreferences }
        return listOf(
            playerGroup(prefs),
            flowGroup(prefs),
            subtitlesGroup(prefs),
            dataGroup(prefs),
        )
    }

    @Composable
    private fun playerGroup(prefs: PlayerPreferences) = Preference.PreferenceGroup(
        title = stringResource(MR.strings.pref_watching_player),
        preferenceItems = listOf(
            Preference.PreferenceItem.ListPreference(
                preference = prefs.defaultFit,
                entries = mapOf(
                    PlayerFit.FIT to stringResource(MR.strings.player_fit_fit),
                    PlayerFit.FILL to stringResource(MR.strings.player_fit_fill),
                    PlayerFit.STRETCH to stringResource(MR.strings.player_fit_stretch),
                ),
                title = stringResource(MR.strings.player_default_fit),
            ),
            Preference.PreferenceItem.ListPreference(
                preference = prefs.doubleTapSeconds,
                entries = listOf(5, 10, 15, 30).associateWith { stringResource(MR.strings.player_seconds, it) },
                title = stringResource(MR.strings.player_double_tap_step),
            ),
            Preference.PreferenceItem.ListPreference(
                preference = prefs.resumeBehaviour,
                entries = mapOf(
                    ResumeBehaviour.RESUME_WITH_PILL to stringResource(MR.strings.player_resume_pill),
                    ResumeBehaviour.RESUME to stringResource(MR.strings.player_resume_silent),
                    ResumeBehaviour.START_OVER to stringResource(MR.strings.player_resume_start_over),
                ),
                title = stringResource(MR.strings.player_resume),
            ),
            Preference.PreferenceItem.SwitchPreference(
                preference = prefs.volumeBoost,
                title = stringResource(MR.strings.player_volume_boost),
            ),
            Preference.PreferenceItem.SwitchPreference(
                preference = prefs.pipOnLeave,
                title = stringResource(MR.strings.player_pip_on_leave),
            ),
            Preference.PreferenceItem.SwitchPreference(
                preference = prefs.backgroundPlay,
                title = stringResource(MR.strings.player_background_play),
                subtitle = stringResource(MR.strings.player_background_play_summary),
            ),
        ),
    )

    @Composable
    private fun flowGroup(prefs: PlayerPreferences): Preference.PreferenceGroup {
        val modes = mapOf(
            SkipMode.OFF to stringResource(MR.strings.player_skip_mode_off),
            SkipMode.BUTTON to stringResource(MR.strings.player_skip_mode_button),
            SkipMode.AUTO to stringResource(MR.strings.player_skip_mode_auto),
        )
        return Preference.PreferenceGroup(
            title = stringResource(MR.strings.pref_watching_flow),
            preferenceItems = listOf(
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.playButton,
                    entries = mapOf(
                        PlayButton.LAST_SOURCE to stringResource(MR.strings.player_play_button_last_source),
                        PlayButton.ASK to stringResource(MR.strings.player_play_button_ask),
                        PlayButton.BEST to stringResource(MR.strings.player_play_button_best),
                    ),
                    title = stringResource(MR.strings.player_play_button),
                    subtitleProvider = { value, entries ->
                        val summary = when (value) {
                            PlayButton.LAST_SOURCE -> MR.strings.player_play_button_last_source_summary
                            PlayButton.ASK -> MR.strings.player_play_button_ask_summary
                            PlayButton.BEST -> MR.strings.player_play_button_best_summary
                        }
                        "${entries[value]}\n${stringResource(summary)}"
                    },
                ),
                Preference.PreferenceItem.SwitchPreference(
                    preference = prefs.autoplay,
                    title = stringResource(MR.strings.player_autoplay),
                ),
                Preference.PreferenceItem.SwitchPreference(
                    preference = prefs.skipFiller,
                    title = stringResource(MR.strings.player_skip_filler),
                ),
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.skipIntro,
                    entries = modes,
                    title = stringResource(MR.strings.player_skip_intro_mode),
                ),
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.skipOutro,
                    entries = modes,
                    title = stringResource(MR.strings.player_skip_outro_mode),
                ),
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.skipRecap,
                    entries = modes,
                    title = stringResource(MR.strings.player_skip_recap_mode),
                ),
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.watchedPercent,
                    entries = listOf(75, 85, 90).associateWith { "$it%" },
                    title = stringResource(MR.strings.player_mark_watched),
                ),
            ),
        )
    }

    @Composable
    private fun subtitlesGroup(prefs: PlayerPreferences): Preference.PreferenceGroup {
        val languages = PlayerPreferences.SUBTITLE_LANGUAGES.associateWith { MediaLanguage.displayName(it) }
        return Preference.PreferenceGroup(
            title = stringResource(MR.strings.pref_watching_subtitles),
            preferenceItems = listOf(
                Preference.PreferenceItem.CustomPreference(
                    title = stringResource(MR.strings.player_preferred_subtitles),
                ) {
                    SubtitleLanguagesPreference(prefs.preferredSubtitleLanguages)
                },
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.preferredAudio,
                    entries = (mapOf("" to stringResource(MR.strings.player_audio_default)) + languages),
                    title = stringResource(MR.strings.player_preferred_audio),
                ),
                Preference.PreferenceItem.CustomPreference(
                    title = stringResource(MR.strings.player_subtitle_style),
                ) {
                    SubtitleStyleEditor(prefs, Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
                },
            ),
        )
    }

    @Composable
    private fun dataGroup(prefs: PlayerPreferences): Preference.PreferenceGroup {
        val qualities = listOf(0, 360, 480, 720, 1080)
            .associateWith { if (it == 0) stringResource(MR.strings.player_auto) else "${it}p" }
        return Preference.PreferenceGroup(
            title = stringResource(MR.strings.pref_watching_data),
            preferenceItems = listOf(
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.defaultQuality,
                    entries = qualities,
                    title = stringResource(MR.strings.player_quality_wifi),
                ),
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.defaultQualityCellular,
                    entries = qualities,
                    title = stringResource(MR.strings.player_quality_cellular),
                ),
                Preference.PreferenceItem.ListPreference(
                    preference = prefs.cellularStreaming,
                    entries = mapOf(
                        CellularStreaming.ASK to stringResource(MR.strings.player_cellular_ask_short),
                        CellularStreaming.ALWAYS to stringResource(MR.strings.player_cellular_always),
                        CellularStreaming.NEVER to stringResource(MR.strings.player_cellular_never),
                    ),
                    title = stringResource(MR.strings.player_cellular_streaming),
                ),
            ),
        )
    }
}
