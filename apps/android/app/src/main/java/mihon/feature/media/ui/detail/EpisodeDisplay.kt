package mihon.feature.media.ui.detail

import mihon.feature.media.ui.MediaPreferences

/** The Episodes tab's display options. Extras are opt-in: air dates start hidden, ratings show when known. */
data class EpisodeDisplay(
    val descending: Boolean = false,
    val grid: Boolean = false,
    val showAirDates: Boolean = false,
    val showRatings: Boolean = true,
    val hideWatched: Boolean = false,
    val hideFiller: Boolean = false,
) {
    fun encode(): String = listOf(
        "d" to descending,
        "g" to grid,
        "a" to showAirDates,
        "r" to showRatings,
        "w" to hideWatched,
        "f" to hideFiller,
    ).joinToString(";") { (key, value) -> "$key=${if (value) 1 else 0}" }

    companion object {
        /** Unknown or missing keys keep their defaults, so older or newer values still read. */
        fun decode(raw: String?): EpisodeDisplay? {
            if (raw.isNullOrBlank()) return null
            val values = raw.split(';').mapNotNull { part ->
                val key = part.substringBefore('=', "").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                key to (part.substringAfter('=') == "1")
            }.toMap()
            val defaults = EpisodeDisplay()
            return EpisodeDisplay(
                descending = values["d"] ?: defaults.descending,
                grid = values["g"] ?: defaults.grid,
                showAirDates = values["a"] ?: defaults.showAirDates,
                showRatings = values["r"] ?: defaults.showRatings,
                hideWatched = values["w"] ?: defaults.hideWatched,
                hideFiller = values["f"] ?: defaults.hideFiller,
            )
        }

        /**
         * The rows to show: [query] matches an episode number ("5", "E5", "ep 5") or part of the title; the hide
         * options drop rows; the order is season then number, flipped when descending.
         */
        fun apply(rows: List<EpisodeRow>, display: EpisodeDisplay, query: String): List<EpisodeRow> {
            val needle = query.trim()
            val number = Regex("^(?:e|ep|episode)?\\s*\\.?\\s*(\\d+(?:\\.\\d+)?)$", RegexOption.IGNORE_CASE)
                .find(needle)?.groupValues?.get(1)?.toDoubleOrNull()
            val filtered = rows.filter { row ->
                (!display.hideWatched || !row.seen) &&
                    (!display.hideFiller || !row.filler) &&
                    (
                        needle.isEmpty() ||
                            (number != null && row.number == number) ||
                            row.title?.contains(needle, ignoreCase = true) == true
                        )
            }
            val ordered = filtered.sortedWith(compareBy({ it.season }, { it.number }))
            return if (display.descending) ordered.reversed() else ordered
        }
    }
}

/** Per-title display options that fall back to the user's default for every title. */
class EpisodeDisplayStore(private val preferences: MediaPreferences) {

    fun get(mediaKey: String): EpisodeDisplay =
        EpisodeDisplay.decode(preferences.episodeDisplay(mediaKey).get())
            ?: EpisodeDisplay.decode(preferences.episodeDisplayDefault.get())
            ?: EpisodeDisplay()

    fun set(mediaKey: String, display: EpisodeDisplay) = preferences.episodeDisplay(mediaKey).set(display.encode())

    /** Makes [display] the default and drops this title's own options so it follows the default from now on. */
    fun setDefault(mediaKey: String, display: EpisodeDisplay) {
        preferences.episodeDisplayDefault.set(display.encode())
        preferences.episodeDisplay(mediaKey).delete()
    }

    fun hasOwn(mediaKey: String): Boolean = preferences.episodeDisplay(mediaKey).isSet()
}
