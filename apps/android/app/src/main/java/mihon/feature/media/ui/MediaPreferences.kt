package mihon.feature.media.ui

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import shiori.domain.media.model.MediaKind
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.core.common.preference.getEnum

/** The app-wide mode picked from the mode chip. Anime is never mixed with Movies & TV. */
enum class MediaMode(val kinds: Set<MediaKind>) {
    MANGA(emptySet()),
    ANIME(setOf(MediaKind.ANIME)),
    MOVIES_TV(setOf(MediaKind.TV, MediaKind.MOVIE)),
    ;

    val isMedia: Boolean get() = this != MANGA
}

/** The Shows / Movies chip of the Movies & TV library. */
enum class TvFilter { ALL, SHOWS, MOVIES }

object MediaModes {

    /** The modes the chip offers; at least one always stays, so hiding everything keeps Manga. */
    fun visible(hidden: Set<String>): List<MediaMode> =
        MediaMode.entries.filterNot { it.name in hidden }.ifEmpty { listOf(MediaMode.MANGA) }

    /** The mode screens show: Manga while the feature is off, else the remembered one unless it was hidden. */
    fun effective(enabled: Boolean, remembered: MediaMode, hidden: Set<String>): MediaMode {
        if (!enabled) return MediaMode.MANGA
        val visible = visible(hidden)
        return if (remembered in visible) remembered else visible.first()
    }

    /** Hides or shows [mode]; the last visible mode can't be hidden. */
    fun toggleHidden(hidden: Set<String>, mode: MediaMode): Set<String> {
        if (mode.name in hidden) return hidden - mode.name
        val next = hidden + mode.name
        return if (MediaMode.entries.all { it.name in next }) hidden else next
    }
}

@Inject
@SingleIn(AppScope::class)
class MediaPreferences(
    private val preferenceStore: PreferenceStore,
) {
    /**
     * The "Anime, Movies & TV" feature switch. Off means the manga app, unchanged. On unless the user turned it off
     * (an unset preference reads as the default, so existing installs get it too).
     */
    val enabled: Preference<Boolean> = preferenceStore.getBoolean("pref_media_enabled", true)

    val mode: Preference<MediaMode> = preferenceStore.getEnum("pref_media_mode", MediaMode.MANGA)

    val hiddenModes: Preference<Set<String>> = preferenceStore.getStringSet("pref_media_hidden_modes", emptySet())

    val tvFilter: Preference<TvFilter> = preferenceStore.getEnum("pref_media_tv_filter", TvFilter.ALL)

    /** `status=categoryId` for the seeded Watching / Plan to watch / Completed / On hold / Dropped categories. */
    val statusCategories: Preference<Set<String>> =
        preferenceStore.getStringSet("pref_media_status_categories", emptySet())

    fun libraryTab(mode: MediaMode): Preference<Int> = preferenceStore.getInt("pref_media_library_tab_${mode.name}", 0)

    /** "sub" or "dub" for a title, from the detail page's toggle. */
    fun preferredCategory(mediaKey: String): Preference<String> =
        preferenceStore.getString("pref_media_category_${mediaKey.hashCode()}", "")

    /** "Watching from: Stremio add-ons" on an AniList-backed title: its streams come from the add-ons only. */
    fun addonsOnly(mediaKey: String): Preference<Boolean> =
        preferenceStore.getBoolean("pref_media_addons_only_${mediaKey.hashCode()}", false)

    /** The stream label (server) the user last ended up on for a title. */
    fun rememberedLabel(mediaKey: String): Preference<String> =
        preferenceStore.getString("pref_media_label_${mediaKey.hashCode()}", "")

    /** The subtitle language (or "off") the user picked for a title; empty when never picked. */
    fun subtitleLanguage(mediaKey: String): Preference<String> =
        preferenceStore.getString("pref_media_sub_lang_${mediaKey.hashCode()}", "")

    /** The audio language the user picked for a title; empty when never picked. */
    fun audioLanguage(mediaKey: String): Preference<String> =
        preferenceStore.getString("pref_media_audio_lang_${mediaKey.hashCode()}", "")

    /** A title's own Episodes tab options (`EpisodeDisplay.encode`); empty follows [episodeDisplayDefault]. */
    fun episodeDisplay(mediaKey: String): Preference<String> =
        preferenceStore.getString("pref_media_episode_display_${mediaKey.hashCode()}", "")

    val episodeDisplayDefault: Preference<String> = preferenceStore.getString("pref_media_episode_display", "")

    val librarySort: Preference<MediaLibrarySort> =
        preferenceStore.getEnum("pref_media_library_sort", MediaLibrarySort.TITLE)

    val librarySortDescending: Preference<Boolean> =
        preferenceStore.getBoolean("pref_media_library_sort_desc", false)

    val libraryShowCounts: Preference<Boolean> = preferenceStore.getBoolean("pref_media_library_counts", true)

    val libraryShowContinue: Preference<Boolean> = preferenceStore.getBoolean("pref_media_library_continue", true)

    /** One card per anime franchise in the library (docs/anime-seasons.md, section 5). */
    val libraryGroupSeasons: Preference<Boolean> = preferenceStore.getBoolean("pref_media_library_group_seasons", false)

    /** Whether the anime season row shows the movies and specials, app-wide. */
    val animeSeasonExtras: Preference<Boolean> = preferenceStore.getBoolean("pref_media_anime_season_extras", false)
}

/** How a media library category orders its titles. */
enum class MediaLibrarySort { TITLE, LAST_WATCHED, DATE_ADDED, NEW_EPISODES }
