package mihon.feature.media.core

/**
 * Which subtitle and audio track a title starts with. Memory is per title and holds a language code (or the label
 * when the track has no code), [OFF] when the user turned subtitles off, or null when nothing was chosen yet.
 * Preferences are the global preferred languages, in priority order.
 */
object TrackSelection {
    const val OFF = "off"

    data class Candidate(val label: String, val lang: String?)

    /** [index] -1 is off; [missingPreferred] means no track is in a preferred language (OpenSubtitles may have one). */
    data class SubtitlePick(val index: Int, val missingPreferred: Boolean)

    /** What memory stores for a track the user picked. */
    fun memoryKey(candidate: Candidate): String = candidate.lang?.takeIf { it.isNotBlank() } ?: candidate.label

    /** Whether [candidate] is in [language] (a code such as `en`/`eng`, or a remembered label). */
    fun matches(candidate: Candidate, language: String): Boolean {
        if (language.isBlank()) return false
        if (MediaLanguage.matches(candidate.lang, language)) return true
        if (candidate.label.equals(language, ignoreCase = true)) return true
        val name = MediaLanguage.displayName(language)
        // An unknown code comes back uppercased; only real names are searched for in labels.
        return name != language.uppercase() && candidate.label.contains(name, ignoreCase = true)
    }

    /**
     * Remembered choice first, then the preferred languages in order, then the first track. Dubs start without
     * subtitles and ignore memory, which is only written for subbed streams.
     */
    fun pickSubtitle(
        candidates: List<Candidate>,
        remembered: String?,
        preferred: List<String>,
        dub: Boolean,
    ): SubtitlePick {
        if (dub || remembered == OFF) return SubtitlePick(-1, false)
        if (remembered != null) {
            val index = candidates.indexOfFirst { matches(it, remembered) }
            if (index >= 0) return SubtitlePick(index, false)
        }
        for (language in preferred) {
            val index = candidates.indexOfFirst { matches(it, language) }
            if (index >= 0) return SubtitlePick(index, false)
        }
        return SubtitlePick(if (candidates.isEmpty()) -1 else 0, preferred.isNotEmpty())
    }

    /** The index of the best track in a preferred language, or -1. */
    fun preferredIndex(candidates: List<Candidate>, preferred: List<String>): Int {
        for (language in preferred) {
            val index = candidates.indexOfFirst { matches(it, language) }
            if (index >= 0) return index
        }
        return -1
    }

    /**
     * The audio track to switch to, or null to keep the stream's default: the remembered language, else the
     * preferred one. Only when there is a choice.
     */
    fun pickAudio(tracks: List<Pair<String, Candidate>>, remembered: String?, preferred: String?): String? {
        if (tracks.size <= 1) return null
        for (language in listOfNotNull(remembered, preferred?.takeIf { it.isNotBlank() })) {
            tracks.firstOrNull { matches(it.second, language) }?.let { return it.first }
        }
        return null
    }
}

/** Which online subtitle results the panel lists: the "Subtitle languages" only, unless "All languages" is on. */
object OnlineSubtitleFilter {
    /** A result without a language code is always kept: nothing says it is in the wrong one. */
    fun keep(lang: String?, languages: List<String>, all: Boolean): Boolean =
        all || languages.isEmpty() || lang.isNullOrBlank() || languages.any { matches(lang, it) }

    /** `pt-BR` is Portuguese too; `en` and `eng` are one language. */
    fun matches(lang: String, wanted: String): Boolean =
        MediaLanguage.matches(lang, wanted) ||
            MediaLanguage.matches(lang.replace('_', '-').substringBefore('-'), wanted.substringBefore('-'))
}

/**
 * Which tracks the subtitle panel lists once "Subtitle languages" is chosen (docs/subtitle-languages.md): those in the
 * languages, the selected one, and those without a known language (listed under Other). Auto-selection still picks
 * from every track; this is only what the panel shows.
 */
object SubtitleLanguageFilter {
    /** The indexes of [langs] the panel hides. [chosen]: the user saved a list; [all]: "Show all languages" is on. */
    fun hidden(langs: List<String?>, selected: Int, languages: List<String>, chosen: Boolean, all: Boolean): Set<Int> {
        if (!chosen || all || languages.isEmpty()) return emptySet()
        return langs.indices.filterTo(mutableSetOf()) { index ->
            val lang = langs[index]
            index != selected && isLanguage(lang) && languages.none { OnlineSubtitleFilter.matches(lang!!, it) }
        }
    }

    /** A track with a known language; the others are listed under Other. */
    fun isLanguage(lang: String?): Boolean = MediaLanguage.isKnown(lang)
}
