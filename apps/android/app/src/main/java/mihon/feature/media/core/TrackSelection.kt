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
