package mihon.feature.media.discover

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import mihon.feature.media.runtime.InstalledMediaSource
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.tracklibrary.TitleMatcher
import shiori.domain.media.model.MediaMapping
import shiori.domain.media.repository.MediaRepository
import kotlin.math.abs

/** A catalog title found on an installed source. [verified] means the source's MAL id agreed with AniList's. */
data class CatalogMatch(
    val sourceId: Long,
    val sourceName: String,
    val url: String,
    val title: String,
    val cover: String?,
    val verified: Boolean,
)

/** One source as the matcher sees it, so tests can stand in for the media runtime. */
interface MatchableSource {
    val id: Long
    val name: String
    suspend fun search(query: String): List<MediaItem>

    /** The MAL id the source's detail page reports, if any. */
    suspend fun malId(url: String): Long?
}

/**
 * Scores a source's search result against an AniList entry: the [TitleMatcher] score over all of AniList's titles
 * (romaji, English, synonyms), then the year and season numbers. 0–100.
 */
object CatalogMatchScoring {

    /** A match good enough without a MAL id to confirm it. */
    const val ACCEPT = 88

    /** Worth a detail call to compare MAL ids. */
    const val VERIFY_FLOOR = 60

    private val seasonPatterns = listOf(
        Regex("""(?i)\bseason\s*(\d+)\b"""),
        Regex("""(?i)\b(\d+)(?:st|nd|rd|th)\s+season\b"""),
        Regex("""(?i)\bpart\s*(\d+)\b"""),
        Regex("""(?i)\bcour\s*(\d+)\b"""),
        Regex("""(?i)\bs(\d+)\b"""),
    )
    private val romanSuffix = Regex("""\s(II|III|IV|V|VI)$""")
    private val roman = mapOf("II" to 2, "III" to 3, "IV" to 4, "V" to 5, "VI" to 6)

    /** The season or part number a title names ("Season 2", "2nd Season", "Part 2", a trailing "II"). */
    fun seasonNumber(title: String): Int? {
        seasonPatterns.forEach { pattern -> pattern.find(title)?.let { return it.groupValues[1].toIntOrNull() } }
        return romanSuffix.find(title.trim())?.let { roman[it.groupValues[1]] }
    }

    fun score(media: CatalogMedia, item: MediaItem): Int = score(
        ours = media.titles.ifEmpty { listOf(media.title) },
        startYear = media.startYear,
        format = media.format,
        theirs = listOfNotNull(item.title, item.englishTitle).filter(String::isNotBlank),
        theirYear = item.year,
        type = item.type,
    )

    /** [ours] main title first; [theirs] the result's title, then its English title. */
    fun score(
        ours: List<String>,
        startYear: Int?,
        format: String?,
        theirs: List<String>,
        theirYear: Int?,
        type: String?,
    ): Int {
        if (ours.isEmpty() || theirs.isEmpty()) return 0
        var score = TitleMatcher.score(ours, theirs)
        if (startYear != null && theirYear != null) {
            val diff = abs(startYear - theirYear)
            score += when {
                diff == 0 -> 4
                diff == 1 -> 0
                else -> -35
            }
        }
        val ourSeason = ours.firstNotNullOfOrNull(::seasonNumber)
        val theirSeason = theirs.firstNotNullOfOrNull(::seasonNumber)
        score -= when {
            ourSeason != null && theirSeason != null && ourSeason != theirSeason -> 40
            (ourSeason ?: 1) > 1 && theirSeason == null -> 15
            (theirSeason ?: 1) > 1 && ourSeason == null -> 15
            else -> 0
        }
        if (!type.isNullOrBlank() && (format == "MOVIE") != type.contains("movie", ignoreCase = true)) score -= 10
        return score.coerceIn(0, 100)
    }

    /** What to search each source for: romaji, English, then synonyms, without repeats. */
    fun queries(media: CatalogMedia, max: Int = 3): List<String> =
        (listOfNotNull(media.romaji, media.english, media.userPreferred) + media.synonyms)
            .filter { it.isNotBlank() && TitleMatcher.tokens(it).isNotEmpty() }
            .distinctBy { TitleMatcher.tokens(it) }
            .take(max)

    /**
     * The verdict once the detail page answered: matching MAL ids accept anything worth verifying, different ones
     * reject even a perfect title, and without ids on both sides only a strong title match counts.
     */
    fun accept(media: CatalogMedia, score: Int, sourceMalId: Long?): Boolean = when {
        media.idMal != null && sourceMalId != null -> media.idMal == sourceMalId && score >= VERIFY_FLOOR
        else -> score >= ACCEPT
    }
}

/** Finds AniList titles on the installed anime sources, remembering each match in `media_mapping`. */
@Inject
@SingleIn(AppScope::class)
class CatalogMatcher(
    private val manager: MediaSourceManager,
    private val repository: MediaRepository,
) {

    /** The saved match, if its source is still installed. */
    suspend fun stored(media: CatalogMedia): CatalogMatch? {
        manager.start()
        val installed = manager.installed.value.orEmpty()
        val mapping = repository.getMappings(PROVIDER, media.id.toString())
            .firstOrNull { it.sourceId in installed } ?: return null
        val source = installed.getValue(mapping.sourceId)
        return CatalogMatch(
            sourceId = mapping.sourceId,
            sourceName = source.entry.name,
            url = mapping.url,
            title = media.title,
            cover = media.cover,
            verified = false,
        )
    }

    /** The saved match, else a fresh search of every anime source; null when none has it. */
    suspend fun match(media: CatalogMedia): CatalogMatch? {
        stored(media)?.let { return it }
        val found = findBest(media, animeSources().map(::matchable)) ?: return null
        remember(media, found.sourceId, found.url)
        return found
    }

    /**
     * Every anime source's strict match for [media] (the saved pick first), for the AniList-backed title page, which
     * lists the streams of all of them. Nothing is remembered.
     */
    suspend fun matchAll(media: CatalogMedia): List<CatalogMatch> = coroutineScope {
        val saved = stored(media)
        val found = animeSources().filter { it.id != saved?.sourceId }
            .map { source -> async { bestOn(media, matchable(source))?.first } }
            .awaitAll()
            .filterNotNull()
        listOfNotNull(saved) + found
    }

    /** [sourceId]'s strict match for [media], searched fresh; null when that source doesn't have it. */
    suspend fun matchOn(media: CatalogMedia, sourceId: Long): CatalogMatch? {
        val source = animeSources().firstOrNull { it.id == sourceId } ?: return null
        return bestOn(media, matchable(source))?.first
    }

    /** The remembered match for AniList title [anilistId] on [sourceId], if any. */
    suspend fun storedOn(anilistId: Int, sourceId: Long): MediaMapping? =
        repository.getMappings(PROVIDER, anilistId.toString()).firstOrNull { it.sourceId == sourceId }

    /** [sourceId]'s search results for [query], best match for [media] first (the source's order without it). */
    suspend fun searchOn(media: CatalogMedia?, sourceId: Long, query: String): List<MediaItem> {
        val source = animeSources().firstOrNull { it.id == sourceId } ?: return emptyList()
        val items = source.host.search(query)
        val identity = media?.let(AnimeIdentity::from) ?: return items
        return items.sortedByDescending { AnimeMatch.score(identity, AnimeCandidate.from(it)) }
    }

    /** "Change": the user's pick replaces every earlier match for this title. */
    suspend fun choose(media: CatalogMedia, sourceId: Long, url: String) = remember(media, sourceId, url)

    /** Search results for the manual sheet, per source, best-scoring first. */
    suspend fun searchAll(media: CatalogMedia, query: String): List<Pair<InstalledMediaSource, List<MediaItem>>> =
        coroutineScope {
            animeSources().map { source ->
                async {
                    val items = try {
                        source.host.search(query)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        emptyList()
                    }
                    val identity = AnimeIdentity.from(media)
                    source to items.sortedByDescending { AnimeMatch.score(identity, AnimeCandidate.from(it)) }
                }
            }.awaitAll().filter { it.second.isNotEmpty() }
        }

    suspend fun animeSources(): List<InstalledMediaSource> {
        manager.start()
        return animeOnly(manager.installed.value.orEmpty().values)
    }

    suspend fun remember(media: CatalogMedia, sourceId: Long, url: String) {
        val now = System.currentTimeMillis()
        repository.getMappings(PROVIDER, media.id.toString())
            .filter { it.sourceId != sourceId }
            .forEach { repository.upsertMapping(it.copy(updatedAt = 0)) }
        repository.upsertMapping(MediaMapping(PROVIDER, media.id.toString(), sourceId, url, now))
    }

    private fun matchable(source: InstalledMediaSource) = object : MatchableSource {
        override val id = source.id
        override val name = source.entry.name
        override suspend fun search(query: String) = source.host.search(query)
        override suspend fun malId(url: String) = source.host.getDetail(url).malId
    }

    companion object {
        const val PROVIDER = "anilist"

        /** Sources that offer anime (or don't say), by name. */
        fun animeOnly(sources: Collection<InstalledMediaSource>): List<InstalledMediaSource> = sources
            .filter { source -> source.entry.type.isEmpty() || source.entry.type.any { it.equals("anime", true) } }
            .sortedBy { it.entry.name.lowercase() }

        /**
         * Searches every source with AniList's titles (stopping per source at the first strong hit), then checks the
         * best candidates' MAL ids. Verified matches beat unverified ones; then the higher score wins.
         */
        suspend fun findBest(media: CatalogMedia, sources: List<MatchableSource>): CatalogMatch? = coroutineScope {
            sources.map { source -> async { bestOn(media, source) } }.awaitAll()
                .filterNotNull()
                .maxWithOrNull(compareBy<Pair<CatalogMatch, Int>>({ it.first.verified }, { it.second }))
                ?.first
        }

        /** [source]'s match for [media] by the AniList rules ([AnimeMatch], docs/anime-match.md), with its score. */
        internal suspend fun bestOn(media: CatalogMedia, source: MatchableSource): Pair<CatalogMatch, Int>? {
            val identity = AnimeIdentity.from(media)
            val found = mutableListOf<AnimeCandidate>()
            for (query in identity.queries()) {
                val results = try {
                    source.search(query)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    emptyList()
                }
                found += results.take(8).map(AnimeCandidate::from)
                if (found.any { AnimeMatch.score(identity, it) >= CatalogMatchScoring.ACCEPT }) break
            }
            val match = AnimeMatch.pick(identity, found) { candidate ->
                try {
                    source.malId(candidate.url)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    null
                }
            } ?: return null
            val c = match.candidate
            return CatalogMatch(source.id, source.name, c.url, c.title, c.cover, match.verified) to match.score
        }
    }
}
