package eu.kanade.tachiyomi.ui.player

import androidx.compose.runtime.Immutable
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import mihon.feature.media.core.SkipMode
import mihon.feature.media.core.SkipModes
import mihon.feature.media.core.SkipToggles
import mihon.feature.media.core.WatchProgressPolicy
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.core.common.preference.getEnum

enum class ResumeBehaviour {
    /** Resume and show "Resumed at … · Start over". */
    RESUME_WITH_PILL,

    /** Resume without the pill. */
    RESUME,

    /** Always start from the beginning. */
    START_OVER,
}

/** The pre-style-sheet setting, read once to seed the new style values. */
enum class SubtitleBackground { NONE, SHADOW, BOX }

enum class SubtitleWeight { REGULAR, MEDIUM, BOLD }

enum class SubtitleOutline { NONE, SOFT, OUTLINE, SHADOW }

enum class CellularStreaming { ASK, ALWAYS, NEVER }

/** What Play on a title page or a Continue watching card does (`PlayPress.decide`). */
enum class PlayButton {
    /** Plays from the source the title was last watched on; asks like [ASK] while it has none. */
    LAST_SOURCE,

    /** Opens Where to watch, with Play best match and Continue with the title's source on top. */
    ASK,

    /** Plays the best stream right away. */
    BEST,
}

/** How subtitles are drawn, the same values as the iOS style sheet. */
@Immutable
data class SubtitleStyle(
    /** Percent of the default size (50–200). */
    val sizePercent: Int = 100,
    val weight: SubtitleWeight = SubtitleWeight.MEDIUM,
    /** ARGB. */
    val color: Int = SUBTITLE_COLORS.first(),
    /** Percent (0–100) of the box behind each line. */
    val backgroundOpacity: Int = 0,
    val outline: SubtitleOutline = SubtitleOutline.SOFT,
    /** Extra lift from the bottom, in percent of the video height (0–40). */
    val verticalPercent: Int = 0,
) {
    companion object {
        /** White, yellow, cyan, green, magenta, light grey. */
        val SUBTITLE_COLORS = listOf(
            0xFFFFFFFF.toInt(),
            0xFFFFE14D.toInt(),
            0xFF5CE1E6.toInt(),
            0xFF7CFC8A.toInt(),
            0xFFFF7AD9.toInt(),
            0xFFC7C7CC.toInt(),
        )
    }
}

@Inject
@SingleIn(AppScope::class)
class PlayerPreferences(
    preferenceStore: PreferenceStore,
) {
    /** Seconds per double tap: 5, 10, 15 or 30. */
    val doubleTapSeconds: Preference<Int> = preferenceStore.getInt("pref_player_double_tap_seconds", 10)

    val autoplay: Preference<Boolean> = preferenceStore.getBoolean("pref_player_autoplay", true)

    val skipFiller: Preference<Boolean> = preferenceStore.getBoolean("pref_player_skip_filler", false)

    private val legacyAutoSkipOpening = preferenceStore.getBoolean("pref_player_auto_skip_op", false)
    private val legacyAutoSkipEnding = preferenceStore.getBoolean("pref_player_auto_skip_ed", false)
    private val legacyAutoSkipRecap = preferenceStore.getBoolean("pref_player_auto_skip_recap", false)

    val skipIntro: Preference<SkipMode> =
        preferenceStore.getEnum("pref_player_skip_intro", legacyMode(legacyAutoSkipOpening))

    val skipOutro: Preference<SkipMode> =
        preferenceStore.getEnum("pref_player_skip_outro", legacyMode(legacyAutoSkipEnding))

    val skipRecap: Preference<SkipMode> =
        preferenceStore.getEnum("pref_player_skip_recap", legacyMode(legacyAutoSkipRecap))

    val resumeBehaviour: Preference<ResumeBehaviour> =
        preferenceStore.getEnum("pref_player_resume", ResumeBehaviour.RESUME_WITH_PILL)

    /**
     * "When I press Play". The default moved from Ask to Continue with last source under the same key: the key is
     * stored only once someone picks a value (backups and Transfer copy stored keys only, nothing writes the
     * default), so untouched installs get the new default while an explicit Always ask or Play the best stream stays.
     */
    val playButton: Preference<PlayButton> =
        preferenceStore.getEnum("pref_player_play_button", PlayButton.LAST_SOURCE)

    /** Preferred height in pixels on Wi-Fi (and other unmetered networks), 0 for Auto. */
    val defaultQuality: Preference<Int> = preferenceStore.getInt("pref_player_default_quality", 0)

    /** Preferred height in pixels on metered networks, 0 for Auto. */
    val defaultQualityCellular: Preference<Int> = preferenceStore.getInt("pref_player_default_quality_cellular", 0)

    val cellularStreaming: Preference<CellularStreaming> =
        preferenceStore.getEnum("pref_player_cellular_streaming", CellularStreaming.ALWAYS)

    private val legacySubtitleBackground: Preference<SubtitleBackground> =
        preferenceStore.getEnum("pref_player_subtitle_background", SubtitleBackground.SHADOW)

    /** Percent of the default size (50–200). */
    val subtitleSize: Preference<Int> = preferenceStore.getInt("pref_player_subtitle_size", 100)

    val subtitleWeight: Preference<SubtitleWeight> =
        preferenceStore.getEnum("pref_player_subtitle_weight", SubtitleWeight.MEDIUM)

    val subtitleColor: Preference<Int> =
        preferenceStore.getInt("pref_player_subtitle_color", SubtitleStyle.SUBTITLE_COLORS.first())

    val subtitleBackgroundOpacity: Preference<Int> = preferenceStore.getInt(
        "pref_player_subtitle_bg_opacity",
        if (legacySubtitleBackground.get() == SubtitleBackground.BOX) 60 else 0,
    )

    val subtitleOutline: Preference<SubtitleOutline> = preferenceStore.getEnum(
        "pref_player_subtitle_outline",
        if (legacySubtitleBackground.get() == SubtitleBackground.SHADOW) SubtitleOutline.SOFT else SubtitleOutline.NONE,
    )

    val subtitleVerticalPercent: Preference<Int> = preferenceStore.getInt("pref_player_subtitle_vertical", 0)

    /**
     * "Subtitle languages": codes tried in [SUBTITLE_LANGUAGES] order, and the languages online results are shown
     * in. Empty means no preference. Starts as the device's language and English.
     */
    val preferredSubtitleLanguages: Preference<Set<String>> =
        preferenceStore.getStringSet("pref_player_subtitle_languages", defaultSubtitleLanguages())

    /** A language code, or empty for the stream's default audio. */
    val preferredAudio: Preference<String> = preferenceStore.getString("pref_player_audio_language", "")

    /** Watched threshold in percent: 75, 85 or 90. */
    val watchedPercent: Preference<Int> =
        preferenceStore.getInt(
            "pref_player_watched_percent",
            (WatchProgressPolicy.DEFAULT_WATCHED_THRESHOLD * 100).toInt(),
        )

    /** Allow the volume gesture past 100% through a loudness boost. */
    val volumeBoost: Preference<Boolean> = preferenceStore.getBoolean("pref_player_volume_boost", true)

    val defaultFit: Preference<PlayerFit> = preferenceStore.getEnum("pref_player_fit", PlayerFit.FIT)

    /** Go to picture in picture when leaving the app while playing. */
    val pipOnLeave: Preference<Boolean> = preferenceStore.getBoolean("pref_player_pip_on_leave", true)

    /** Keep playing (sound only) when leaving the app without picture in picture. */
    val backgroundPlay: Preference<Boolean> = preferenceStore.getBoolean("pref_player_background_play", false)

    fun subtitleStyle() = SubtitleStyle(
        sizePercent = subtitleSize.get(),
        weight = subtitleWeight.get(),
        color = subtitleColor.get(),
        backgroundOpacity = subtitleBackgroundOpacity.get(),
        outline = subtitleOutline.get(),
        verticalPercent = subtitleVerticalPercent.get(),
    )

    /** [metered] picks the cellular default quality. */
    fun snapshot(metered: Boolean = false) = PlayerSettings(
        doubleTapSeconds = doubleTapSeconds.get(),
        autoplay = autoplay.get(),
        skipFiller = skipFiller.get(),
        skipModes = SkipModes(intro = skipIntro.get(), outro = skipOutro.get(), recap = skipRecap.get()),
        resumeBehaviour = resumeBehaviour.get(),
        defaultQuality = (if (metered) defaultQualityCellular else defaultQuality).get().takeIf { it > 0 },
        watchedThreshold = watchedPercent.get() / 100.0,
        defaultFit = defaultFit.get(),
        preferredSubtitleLanguages = orderedLanguages(preferredSubtitleLanguages.get()),
        subtitleLanguagesChosen = preferredSubtitleLanguages.isSet(),
        preferredAudio = preferredAudio.get().ifBlank { null },
    )

    companion object {
        /** The languages the settings offer, most common first; also the priority order of the preferred set. */
        val SUBTITLE_LANGUAGES = listOf(
            "en", "es", "pt", "fr", "de", "it", "ar", "ru", "pl", "tr", "id", "vi", "th", "ja", "ko", "zh", "nl", "sv",
            "et", "fi", "uk", "cs", "hu", "ro", "el", "he", "hi",
        )

        /** The device's language (when the settings offer it) and English. */
        fun defaultSubtitleLanguages(device: String = java.util.Locale.getDefault().language): Set<String> =
            setOfNotNull(device.takeIf { it in SUBTITLE_LANGUAGES }, "en")

        fun orderedLanguages(selected: Set<String>): List<String> =
            SUBTITLE_LANGUAGES.filter { it in selected } + selected.filter { it !in SUBTITLE_LANGUAGES }.sorted()

        private fun legacyMode(autoSkip: Preference<Boolean>) = if (autoSkip.get()) SkipMode.AUTO else SkipMode.BUTTON
    }
}

/** The settings the view model reads, as plain values so tests can build them. */
data class PlayerSettings(
    val doubleTapSeconds: Int = 10,
    val autoplay: Boolean = true,
    val skipFiller: Boolean = false,
    val skipModes: SkipModes = SkipModes(),
    val resumeBehaviour: ResumeBehaviour = ResumeBehaviour.RESUME_WITH_PILL,
    val defaultQuality: Int? = null,
    val watchedThreshold: Double = WatchProgressPolicy.DEFAULT_WATCHED_THRESHOLD,
    val defaultFit: PlayerFit = PlayerFit.FIT,
    val preferredSubtitleLanguages: List<String> = listOf("en"),
    /** The user saved "Subtitle languages": they then filter embedded and stream tracks too. */
    val subtitleLanguagesChosen: Boolean = false,
    val preferredAudio: String? = null,
) {
    /** The languages the subtitle panel lists every section in; empty = all (docs/subtitle-languages.md). */
    val subtitleLanguagesShown: List<String> get() = preferredSubtitleLanguages.takeIf {
        subtitleLanguagesChosen
    }.orEmpty()

    val skipToggles: SkipToggles get() = skipModes.toggles
}
