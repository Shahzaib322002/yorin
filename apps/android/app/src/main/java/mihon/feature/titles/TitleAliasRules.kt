package mihon.feature.titles

import shiori.domain.media.model.TitleAlias
import java.text.Normalizer
import java.util.Locale

/** The kinds of series AniList and MyAnimeList know; movies and TV have no English title to look up. */
enum class TitleKind(val value: String) {
    MANGA("manga"),
    ANIME("anime"),
}

/** Where a title alias came from, as stored in `title_alias.source`. */
object TitleAliasSource {
    const val ANILIST = "anilist"
    const val MAL = "mal"
    const val SEARCH = "search"
    const val NONE = "none"
}

/** Where a series' English title should come from now. */
sealed interface WantedSource {
    data class AniList(val id: Long) : WantedSource
    data class MyAnimeList(val id: Long) : WantedSource
    data object Search : WantedSource
}

/**
 * The English-titles rules shared with the iOS and desktop apps (`docs/english-titles.md` in the monorepo):
 * normalising, the strict search match, the refresh policy and the title shown.
 */
object TitleAliasRules {

    /** A row this old is fetched again. */
    const val LIFETIME_MS = 7L * 24 * 3600 * 1000

    /** NFKC, lowercase, everything but letters and digits to spaces, spaces collapsed. */
    fun normalise(title: String): String {
        val folded = Normalizer.normalize(title, Normalizer.Form.NFKC).lowercase(Locale.ROOT)
        val out = StringBuilder(folded.length)
        var pendingSpace = false
        var i = 0
        while (i < folded.length) {
            val cp = folded.codePointAt(i)
            if (isLetterOrNumber(cp)) {
                if (pendingSpace && out.isNotEmpty()) out.append(' ')
                pendingSpace = false
                out.appendCodePoint(cp)
            } else {
                pendingSpace = true
            }
            i += Character.charCount(cp)
        }
        return out.toString()
    }

    private fun isLetterOrNumber(cp: Int): Boolean {
        if (Character.isLetter(cp)) return true
        return when (Character.getType(cp).toByte()) {
            Character.DECIMAL_DIGIT_NUMBER, Character.LETTER_NUMBER, Character.OTHER_NUMBER -> true
            else -> false
        }
    }

    /** An AniList search result the matching rule looks at. */
    data class Candidate(
        val id: Long,
        val kind: TitleKind,
        val romaji: String? = null,
        val native: String? = null,
        val english: String? = null,
        val synonyms: List<String> = emptyList(),
    ) {
        val names: List<String> get() = listOfNotNull(romaji, native, english) + synonyms
    }

    data class Match(val id: Long, val english: String?)

    /**
     * The strict rule: candidates of the same kind with a name equal to the title after normalising. One match, or
     * several agreeing on the English title, gives its English title; otherwise null. Never a fuzzy guess.
     */
    fun match(title: String, kind: TitleKind, candidates: List<Candidate>): Match? {
        val key = normalise(title)
        if (key.isEmpty()) return null
        val matches = candidates
            .filter { it.kind == kind }
            .distinctBy { it.id }
            .filter { candidate -> candidate.names.any { normalise(it) == key } }
        val first = matches.firstOrNull() ?: return null
        val englishKeys = matches.map { cleaned(it.english)?.let(::normalise).orEmpty() }.toSet()
        if (englishKeys.size != 1) return null
        return Match(first.id, cleaned(first.english))
    }

    /** No row, a row a week old, or a row from another source or id than wanted. */
    fun isDue(row: TitleAlias?, wanted: WantedSource, now: Long): Boolean {
        if (row == null) return true
        if (now - row.fetchedAt >= LIFETIME_MS || row.fetchedAt > now) return true
        return when (wanted) {
            is WantedSource.AniList -> !(row.source == TitleAliasSource.ANILIST && row.remoteId == wanted.id)
            is WantedSource.MyAnimeList -> !(row.source == TitleAliasSource.MAL && row.remoteId == wanted.id)
            // A row from a link that's gone stays until it ages out
            WantedSource.Search -> false
        }
    }

    /** The English title when the switch is on, the kind has them, and it differs from the title. */
    fun display(title: String, kind: TitleKind?, englishOn: Boolean, english: String?): String {
        if (!englishOn || kind == null) return title
        val en = cleaned(english) ?: return title
        return if (normalise(en) == normalise(title)) title else en
    }

    /** A series page's second line: the original while English is shown, else the English one when known. */
    fun otherName(title: String, kind: TitleKind?, englishOn: Boolean, english: String?): String? {
        if (kind == null) return null
        val en = cleaned(english) ?: return null
        if (normalise(en) == normalise(title)) return null
        return if (englishOn) title else en
    }

    fun wanted(aniListId: Long?, malId: Long?): WantedSource = when {
        aniListId != null && aniListId > 0 -> WantedSource.AniList(aniListId)
        malId != null && malId > 0 -> WantedSource.MyAnimeList(malId)
        else -> WantedSource.Search
    }

    internal fun cleaned(value: String?): String? = value?.trim()?.takeIf { it.isNotEmpty() }
}
