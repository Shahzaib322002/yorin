package mihon.feature.browse.modern

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import mihon.feature.media.ui.MediaMode
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

/** The Browse style, each mode's Modern layout and the one-time hint, under the keys of docs/browse-modern.md. */
@Inject
@SingleIn(AppScope::class)
class BrowseStylePreferences(preferenceStore: PreferenceStore) {

    private val styleKey: Preference<String> = preferenceStore.getString(
        "pref_browse_style",
        BrowseStyle.TRADITIONAL.key,
    )

    val hintDismissed: Preference<Boolean> = preferenceStore.getBoolean("pref_browse_modern_hint_dismissed", false)

    /** Launches in which Browse was opened, counted once per launch, up to 100. */
    val visits: Preference<Int> = preferenceStore.getInt("pref_browse_visits", 0)

    /** The visit the hint first showed in; 0 before it has. */
    val hintShownAt: Preference<Int> = preferenceStore.getInt("pref_browse_hint_shown_at", 0)

    private val layouts: Map<MediaMode, Preference<String>> = MediaMode.entries.associateWith {
        preferenceStore.getString("pref_browse_layout_${it.layoutKey}", "")
    }

    private val recentSearches: Map<MediaMode, Preference<String>> = MediaMode.entries.associateWith {
        preferenceStore.getString(Preference.appStateKey("browse_recent_searches_${it.layoutKey}"), "")
    }

    private var countedThisLaunch = false

    fun style(): BrowseStyle = BrowseStyle.of(styleKey.get())

    fun styleChanges(): Flow<BrowseStyle> = styleKey.changes().map(BrowseStyle::of).distinctUntilChanged()

    fun setStyle(style: BrowseStyle) {
        styleKey.set(style.key)
        if (style == BrowseStyle.MODERN) hintDismissed.set(true)
    }

    fun layout(mode: MediaMode): BrowseLayout = read(layouts.getValue(mode).get())

    fun layoutChanges(mode: MediaMode): Flow<BrowseLayout> =
        layouts.getValue(mode).changes().map(::read).distinctUntilChanged()

    fun update(mode: MediaMode, change: (BrowseLayout) -> BrowseLayout) {
        val current = layout(mode)
        val next = change(current)
        if (next != current) layouts.getValue(mode).set(next.encode())
    }

    /** Back to the default sections and look for [mode]; manga pins stay, they belong to Traditional too. */
    fun reset(mode: MediaMode) = layouts.getValue(mode).delete()

    /** Counts a Browse visit, once per launch. The launch after the hint showed ends it. */
    fun recordVisit() {
        if (countedThisLaunch) return
        countedThisLaunch = true
        val shownAt = hintShownAt.get()
        val visits = visits.get()
        if (shownAt in 1..visits) hintDismissed.set(true)
        this.visits.set((visits + 1).coerceAtMost(100))
    }

    fun showsHint(installedAtMs: Long?, nowMs: Long): Boolean = BrowseLayoutLogic.showsHint(
        style = style(),
        dismissed = hintDismissed.get(),
        visits = visits.get(),
        shownAtVisit = hintShownAt.get(),
        installedAtMs = installedAtMs,
        nowMs = nowMs,
    )

    /** The hint is on screen: it shows during this visit only. */
    fun hintShown() {
        if (hintShownAt.get() == 0) hintShownAt.set(visits.get())
    }

    fun recentSearches(mode: MediaMode): Flow<List<String>> = recentSearches.getValue(mode).changes()
        .map { raw -> raw.split('\n').filter(String::isNotBlank) }

    fun addRecentSearch(mode: MediaMode, query: String) {
        val trimmed = query.trim().ifEmpty { return }
        val preference = recentSearches.getValue(mode)
        val previous = preference.get().split('\n').filter { it.isNotBlank() && !it.equals(trimmed, true) }
        preference.set((listOf(trimmed) + previous).take(RECENT_LIMIT).joinToString("\n"))
    }

    fun clearRecentSearches(mode: MediaMode) = recentSearches.getValue(mode).delete()

    private fun read(raw: String): BrowseLayout =
        if (raw.isBlank()) BrowseLayout.Default else BrowseLayoutLogic.migrated(BrowseLayout.decode(raw))

    private companion object {
        const val RECENT_LIMIT = 8
    }
}
