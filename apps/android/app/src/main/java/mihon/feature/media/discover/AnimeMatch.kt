package mihon.feature.media.discover

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import mihon.feature.media.anilist.AniListMatchRanking
import mihon.feature.media.runtime.MediaItem
import mihon.feature.tracklibrary.TitleMatcher

/** The title as AniList knows it (`docs/anime-match.md`). */
data class AnimeIdentity(
    val anilistId: Int,
    val malId: Long? = null,
    val romaji: String? = null,
    val english: String? = null,
    val native: String? = null,
    val synonyms: List<String> = emptyList(),
    val year: Int? = null,
    val format: String? = null,
    val episodes: Int? = null,
) {
    /** Romaji, English, native, then synonyms; trimmed, empty ones and case-insensitive repeats dropped. */
    val titles: List<String>
        get() = (listOfNotNull(romaji, english, native) + synonyms)
            .map(String::trim)
            .filter(String::isNotEmpty)
            .distinctBy(String::lowercase)

    /** What to search a source for: romaji, English, then synonyms, skipping ones with the same words. */
    fun queries(max: Int = 3): List<String> = (listOfNotNull(romaji, english) + synonyms)
        .filter { TitleMatcher.tokens(it).isNotEmpty() }
        .distinctBy { TitleMatcher.tokens(it) }
        .take(max)

    companion object {
        fun from(media: CatalogMedia) = AnimeIdentity(
            anilistId = media.id,
            malId = media.idMal,
            romaji = media.romaji ?: media.userPreferred,
            english = media.english,
            native = media.native,
            synonyms = media.synonyms,
            year = media.startYear,
            format = media.format,
            episodes = media.episodes,
        )
    }
}

/** One search result of a source. */
data class AnimeCandidate(
    val url: String,
    val title: String,
    val englishTitle: String? = null,
    val year: Int? = null,
    val type: String? = null,
    val episodes: Int? = null,
    val cover: String? = null,
) {
    companion object {
        /**
         * The episode count is only the result's own `episodes`: sub and dub counts number from the series' start on
         * some sources, which would cost later seasons the episode penalty.
         */
        fun from(item: MediaItem) = AnimeCandidate(
            url = item.url,
            title = item.title,
            englishTitle = item.englishTitle,
            year = item.year,
            type = item.type,
            episodes = (item.raw["episodes"] as? JsonPrimitive)?.intOrNull,
            cover = item.cover,
        )
    }
}

/** The result the pick settled on; [verified] when the source's MAL id agreed with AniList's. */
data class AnimeMatchResult(val candidate: AnimeCandidate, val score: Int, val verified: Boolean)

/**
 * Picks a source's result for the title AniList identified (`docs/anime-match.md`; desktop `anime_match.rs`, iOS
 * `AnimeMatch`, checked against `contracts/fixtures/anime-match`).
 */
object AnimeMatch {

    /** Episodes beyond AniList's count that still count as the same show (a recap or a special). */
    const val EPISODE_SLACK = 1
    const val EPISODE_PENALTY = 15

    /** Results whose MAL id is checked, best first. */
    const val VERIFY_COUNT = 2

    fun score(identity: AnimeIdentity, candidate: AnimeCandidate): Int {
        var score = CatalogMatchScoring.score(
            ours = identity.titles,
            startYear = identity.year,
            format = identity.format,
            theirs = listOfNotNull(candidate.title, candidate.englishTitle).filter(String::isNotBlank),
            theirYear = candidate.year,
            type = candidate.type,
        )
        val ours = identity.episodes?.takeIf { it > 0 }
        val theirs = candidate.episodes?.takeIf { it > 0 }
        if (ours != null && theirs != null && theirs > ours + EPISODE_SLACK) score -= EPISODE_PENALTY
        return score.coerceIn(0, 100)
    }

    /** The results with their scores, best first (ties keep the source's order); a repeated URL counts once. */
    fun rank(identity: AnimeIdentity, candidates: List<AnimeCandidate>): List<Pair<AnimeCandidate, Int>> =
        candidates.distinctBy { it.url }
            .map { it to score(identity, it) }
            .sortedByDescending { it.second }

    /** The results worth a MAL-id check (the detail call), best first. */
    fun toVerify(ranked: List<Pair<AnimeCandidate, Int>>): List<Pair<AnimeCandidate, Int>> =
        ranked.filter { it.second >= CatalogMatchScoring.VERIFY_FLOOR }.take(VERIFY_COUNT)

    /**
     * Matching MAL ids accept anything worth verifying, different ones reject even a perfect title, and without ids
     * on both sides only a strong title match counts.
     */
    fun accepts(identity: AnimeIdentity, score: Int, sourceMalId: Long?): Boolean =
        if (identity.malId != null && sourceMalId != null) {
            identity.malId == sourceMalId && score >= CatalogMatchScoring.VERIFY_FLOOR
        } else {
            score >= CatalogMatchScoring.ACCEPT
        }

    /** The match among [candidates]; [malId] is asked only for [toVerify]'s results and only when AniList has one. */
    suspend fun pick(
        identity: AnimeIdentity,
        candidates: List<AnimeCandidate>,
        malId: suspend (AnimeCandidate) -> Long?,
    ): AnimeMatchResult? {
        for ((candidate, score) in toVerify(rank(identity, candidates))) {
            val theirs = if (identity.malId != null) malId(candidate) else null
            if (accepts(identity, score, theirs)) {
                return AnimeMatchResult(candidate, score, theirs != null && theirs == identity.malId)
            }
        }
        return null
    }
}

/** What AniList said about a title before a source is matched (`docs/anime-match.md` section 1). */
sealed interface AnimeLookup {
    data class Found(val media: CatalogMedia) : AnimeLookup

    /** The request failed or timed out: the source's own search is shown instead. */
    data object Unavailable : AnimeLookup

    /** No id and no confident search result: the source's own search is shown instead. */
    data object Unknown : AnimeLookup

    companion object {
        const val TIMEOUT_MS = 10_000L

        /**
         * The entry by [anilistId], else AniList's best search result for [titles] (the first is searched) when it
         * scores at least [CatalogMatchScoring.ACCEPT].
         */
        suspend fun resolve(
            anilistId: Long?,
            titles: List<String>,
            byId: suspend (Int) -> CatalogMedia?,
            search: suspend (String) -> List<CatalogMedia>,
        ): AnimeLookup = try {
            withTimeout(TIMEOUT_MS) {
                anilistId?.let { byId(it.toInt()) }?.let(::Found)
                    ?: titles.firstOrNull { it.isNotBlank() }?.let { title ->
                        AniListMatchRanking.ranked(search(title), titles).firstOrNull()
                            ?.takeIf { AniListMatchRanking.isConfident(it.second) }
                            ?.let { Found(it.first) }
                    }
                    ?: Unknown
            }
        } catch (_: TimeoutCancellationException) {
            Unavailable
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            Unavailable
        }
    }
}
