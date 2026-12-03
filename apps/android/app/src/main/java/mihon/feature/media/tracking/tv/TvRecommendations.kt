package mihon.feature.media.tracking.tv

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.data.track.trakt.TraktItem
import kotlinx.coroutines.CancellationException
import logcat.LogPriority
import shiori.domain.media.model.MediaKind
import tachiyomi.core.common.util.system.logcat

/** A recommended movie or show, opened through Cinemeta by its IMDb id. */
data class TvRec(
    val kind: MediaKind,
    val title: String,
    val year: Int?,
    val imdbId: String?,
    val tmdbId: Long?,
    val traktId: Long?,
    val poster: String?,
) {
    /** The Stremio item url (`series/tt…` / `movie/tt…`) once the IMDb id is known. */
    val stremioUrl: String? get() = imdbId?.let { "${if (kind == MediaKind.MOVIE) "movie" else "series"}/$it" }

    companion object {
        /** Cinemeta's poster for an IMDb id, when the source gave none. */
        fun posterFor(imdbId: String) = "https://images.metahub.space/poster/medium/$imdbId/img"

        fun from(item: TraktItem) = TvRec(
            kind = item.kind,
            title = item.title,
            year = item.year,
            imdbId = item.ids["imdb"],
            tmdbId = item.ids["tmdb"]?.toLongOrNull(),
            traktId = item.traktId,
            poster = item.ids["imdb"]?.let(::posterFor),
        )
    }
}

/**
 * "More like this" for a movie or show (TMDB recommendations when the build has a TMDB token, else Trakt's related
 * titles) and Discover's "Recommended for you" (Trakt recommendations, when logged in).
 */
@Inject
@SingleIn(AppScope::class)
class TvRecommendations(private val trackers: TvTrackers) {

    suspend fun moreLikeThis(kind: MediaKind, ids: Map<String, String>): List<TvRec> = listOrEmpty {
        val tmdb = trackers.tmdb
        val tmdbId = ids["tmdb"]?.toLongOrNull()
            ?: ids["imdb"]?.takeIf { tmdb.enabled }?.let { attempt { tmdb.findByImdb(kind, it) } }
        if (tmdb.enabled && tmdbId != null) {
            val recs = tmdb.recommendations(kind, tmdbId)
            if (recs.isNotEmpty()) return@listOrEmpty recs
        }
        val traktId = ids["trakt"]?.toLongOrNull()
            ?: trackers.trakt.lookup(kind, ids.filterKeys { it in setOf("imdb", "tmdb", "tvdb") })?.remoteId
            ?: return@listOrEmpty emptyList()
        trackers.trakt.related(kind, traktId).map(TvRec::from)
    }

    /** Shows and movies interleaved; empty when not logged in to Trakt. */
    suspend fun recommendedForYou(): List<TvRec> = listOrEmpty {
        if (!trackers.traktAccount.isLoggedIn) return@listOrEmpty emptyList()
        val shows = trackers.trakt.recommendations(MediaKind.TV).map(TvRec::from)
        val movies = trackers.trakt.recommendations(MediaKind.MOVIE).map(TvRec::from)
        interleave(shows, movies)
    }

    /** Resolves the IMDb id of a TMDB-only recommendation before opening it. */
    suspend fun withImdb(rec: TvRec): TvRec {
        if (rec.imdbId != null || rec.tmdbId == null || !trackers.tmdb.enabled) return rec
        val imdb = attempt { trackers.tmdb.imdbId(rec.kind, rec.tmdbId) } ?: return rec
        return rec.copy(imdbId = imdb)
    }

    private inline fun <T> attempt(block: () -> T): T? = try {
        block()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        logcat(LogPriority.WARN, e) { "Movies & TV recommendations failed" }
        null
    }

    private inline fun listOrEmpty(block: () -> List<TvRec>): List<TvRec> = attempt(block).orEmpty()

    companion object {
        fun <T> interleave(a: List<T>, b: List<T>): List<T> = buildList {
            val max = maxOf(a.size, b.size)
            for (i in 0 until max) {
                a.getOrNull(i)?.let(::add)
                b.getOrNull(i)?.let(::add)
            }
        }
    }
}
