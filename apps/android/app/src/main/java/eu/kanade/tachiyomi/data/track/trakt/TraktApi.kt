package eu.kanade.tachiyomi.data.track.trakt

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerAuthException
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.anime.ExternalIdTracker
import eu.kanade.tachiyomi.data.track.anime.SavedEntry
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import eu.kanade.tachiyomi.data.track.trakt.TraktRequests.toSearchResult
import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.network.await
import eu.kanade.tachiyomi.util.PkceUtil
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import logcat.LogPriority
import mihon.feature.media.tracking.TrackingRules
import mihon.feature.media.tracking.TvTrackingRules
import okhttp3.OkHttpClient
import okhttp3.Request
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack
import tachiyomi.core.common.util.system.logcat
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Trakt for Movies & TV: PKCE login, history sync, watchlist ↔ Plan to watch, ratings ↔ score, per-show progress and
 * scrobbling. Trakt has no list status of its own, so it is worked out from history ([TraktRequests.status]).
 */
class TraktApi(
    private val clientId: String,
    private val account: TraktAccount,
    baseClient: OkHttpClient,
    private val clock: () -> Long = System::currentTimeMillis,
) : ExternalIdTracker {

    private val client = baseClient.newBuilder().addInterceptor(TraktInterceptor(clientId, account, baseClient)).build()

    override val trackerId: Long = AnimeTrackers.TRAKT
    override val name: String = "Trakt"
    override val isLoggedIn: Boolean get() = account.isLoggedIn
    override val canImport: Boolean = true
    override val kinds: Set<MediaKind> = setOf(MediaKind.TV, MediaKind.MOVIE)

    /** Trakt asks for at most one write a second. */
    private val writeLock = Mutex()
    private var lastWrite = 0L

    private class Cached<T>(val value: T, val at: Long)

    private val watchlists = ConcurrentHashMap<MediaKind, Cached<Set<Long>>>()
    private val ratings = ConcurrentHashMap<MediaKind, Cached<Map<Long, Int>>>()
    private val ended = ConcurrentHashMap<Long, Cached<Boolean>>()

    /** `kind:traktId:code` → when a scrobble stop ≥ 80% already added that play on Trakt's side. */
    private val scrobbled = ConcurrentHashMap<String, Long>()

    // region Login

    /** Starts a PKCE login; the browser comes back to `mihon://trakt-auth` (or shows a code to paste with [oob]). */
    fun authorizeUrl(oob: Boolean = false): String {
        val codes = PkceUtil.generateS256Codes()
        val state = UUID.randomUUID().toString()
        val redirect = if (oob) TraktRequests.REDIRECT_OOB else TraktRequests.REDIRECT
        account.startLogin(codes.codeVerifier, state, redirect)
        return TraktRequests.authorizeUrl(clientId, codes.codeChallenge, state, redirect)
    }

    /** Finishes the login with the code from the redirect ([state] given) or pasted by hand. */
    suspend fun login(code: String, state: String?) {
        val (verifier, redirect) = account.takeLogin(state) ?: throw IllegalStateException("Trakt: no login pending")
        val body = call(TraktRequests.exchange(clientId, code.trim(), verifier, redirect))
        account.setToken(TraktRequests.parseToken(body, clock()))
        account.loginRedirect.set(redirect)
        runCatching { TraktRequests.parseUsername(call(TraktRequests.settings())) }.getOrNull()
            ?.let(account.username::set)
    }

    suspend fun logout() {
        account.token()?.let { token -> runCatching { call(TraktRequests.revoke(clientId, token.accessToken)) } }
        account.logout()
        watchlists.clear()
        ratings.clear()
    }

    // endregion

    override suspend fun search(query: String): List<AnimeSearchResult> =
        TraktRequests.parseSearch(call(TraktRequests.search(query))).map { it.toSearchResult() }

    override suspend fun lookup(kind: MediaKind, ids: Map<String, String>): AnimeSearchResult? {
        ids["trakt"]?.toLongOrNull()?.let { id ->
            return AnimeSearchResult(id, "", emptyList(), null, 0, null, null, TraktRequests.webUrl(kind, "$id"))
        }
        for (provider in listOf("imdb", "tmdb", "tvdb")) {
            val id = ids[provider]?.takeIf { it.isNotBlank() } ?: continue
            val found = TraktRequests.parseSearch(call(TraktRequests.lookup(provider, id, kind)))
                .firstOrNull { it.kind == kind }
            if (found != null) return found.toSearchResult()
        }
        return null
    }

    override suspend fun getEntry(remoteId: Long): AnimeListEntry? = getEntry(remoteId, MediaKind.TV)

    override suspend fun getEntry(remoteId: Long, kind: MediaKind): AnimeListEntry? {
        requireLogin()
        val onWatchlist = remoteId in watchlist(kind)
        val rating = ratingsOf(kind)?.let { it[remoteId] ?: 0 }
        if (kind == MediaKind.MOVIE) {
            val plays = TraktRequests.parsePlays(call(TraktRequests.movieHistory(remoteId)))
            val status = TraktRequests.status(kind, plays.size, 1, true, onWatchlist) ?: return null
            val progress = if (plays.isEmpty()) 0 else 1
            account.setSyncedProgress(key(kind, remoteId), progress)
            return TraktRequests.entry(
                null,
                remoteId,
                kind,
                status,
                progress,
                1,
                rating,
                plays.firstOrNull()?.watchedAt ?: 0,
            )
        }
        val progress = TraktRequests.parseProgress(call(TraktRequests.showProgress(remoteId)))
        val ended = ended(remoteId)
        val status = TraktRequests.status(kind, progress.watched.size, progress.aired.size, ended, onWatchlist)
            ?: return null
        val last = progress.watched.maxOrNull() ?: 0
        account.setSyncedProgress(key(kind, remoteId), last)
        val total = if (ended) progress.aired.maxOrNull() ?: 0 else 0
        return TraktRequests.entry(null, remoteId, kind, status, last, total, rating, progress.lastWatchedAt)
    }

    /** The next episode to watch on a show (code and air time), for Updates; null when caught up or unknown. */
    suspend fun nextEpisode(traktId: Long): Pair<Int, Long>? {
        val progress = TraktRequests.parseProgress(call(TraktRequests.showProgress(traktId)))
        return progress.next?.let { it to progress.nextAiredAt }
    }

    override suspend fun save(track: MediaTrack): SavedEntry {
        requireLogin()
        val kind = TraktRequests.kindOfUrl(track.remoteUrl)
        val id = track.remoteId
        val status = AnimeStatus.from(track.status)
        syncRating(kind, id, TrackingRules.personalScore(track.score))
        syncWatchlist(kind, id, wanted = status == AnimeStatus.PLAN_TO_WATCH && track.lastEpisodeSeen < 1)
        if (kind == MediaKind.MOVIE) syncMovie(track) else syncShow(track)
        return SavedEntry(libraryId = null, updatedAt = clock())
    }

    private suspend fun syncShow(track: MediaTrack) {
        val id = track.remoteId
        val target = track.lastEpisodeSeen.toInt()
        val progress = TraktRequests.parseProgress(call(TraktRequests.showProgress(id)))
        val alreadyPlayed = recentlyScrobbled(MediaKind.TV, id)
        val diff = TvTrackingRules.historyDiff(
            aired = progress.aired,
            watched = progress.watched + alreadyPlayed,
            // A rewatch starts over locally; the plays on Trakt stay.
            previous = account.syncedProgress(key(MediaKind.TV, id))
                .takeIf { AnimeStatus.from(track.status) != AnimeStatus.REWATCHING },
            target = target,
        )
        if (diff.add.isNotEmpty()) write(TraktRequests.addHistory(MediaKind.TV, id, diff.add, clock()))
        if (diff.remove.isNotEmpty()) write(TraktRequests.removeHistory(MediaKind.TV, id, diff.remove))
        account.setSyncedProgress(key(MediaKind.TV, id), target)
    }

    private suspend fun syncMovie(track: MediaTrack) {
        val id = track.remoteId
        val watched = track.lastEpisodeSeen >= 1
        val previous = account.syncedProgress(key(MediaKind.MOVIE, id))
        if (watched && previous != 1 && recentlyScrobbled(MediaKind.MOVIE, id).isEmpty()) {
            val plays = TraktRequests.parsePlays(call(TraktRequests.movieHistory(id)))
            if (plays.isEmpty()) write(TraktRequests.addHistory(MediaKind.MOVIE, id, emptyList(), clock()))
        } else if (!watched && previous == 1) {
            removeLastPlay(track)
        }
        account.setSyncedProgress(key(MediaKind.MOVIE, id), if (watched) 1 else 0)
    }

    override suspend fun delete(track: MediaTrack) {
        val kind = TraktRequests.kindOfUrl(track.remoteUrl)
        write(TraktRequests.removeAll(kind, track.remoteId))
        runCatching { write(TraktRequests.removeWatchlist(kind, track.remoteId)) }
        runCatching { write(TraktRequests.removeRating(kind, track.remoteId)) }
        watchlists.remove(kind)
        ratings.remove(kind)
    }

    override suspend fun scrobble(track: MediaTrack, action: ScrobbleAction, episode: Int, progress: Float) {
        val kind = TraktRequests.kindOfUrl(track.remoteUrl)
        // Scrobbles are "watching now"; Trakt answers a duplicate within the hour with 409, which is fine.
        try {
            call(TraktRequests.scrobble(action, kind, track.remoteId, episode, progress))
        } catch (e: HttpException) {
            if (e.code != 409) throw e
        }
        if (action == ScrobbleAction.STOP && progress >= TraktRequests.WATCHED_PROGRESS) {
            scrobbled["${key(kind, track.remoteId)}:$episode"] = clock()
        }
    }

    override suspend fun addPlay(track: MediaTrack) {
        if (recentlyScrobbled(MediaKind.MOVIE, track.remoteId).isNotEmpty()) return
        write(TraktRequests.addHistory(MediaKind.MOVIE, track.remoteId, emptyList(), clock()))
    }

    override suspend fun removeLastPlay(track: MediaTrack) {
        val play = TraktRequests.parsePlays(call(TraktRequests.movieHistory(track.remoteId))).firstOrNull() ?: return
        write(TraktRequests.removePlays(listOf(play.historyId)))
        scrobbled.keys.removeAll { it.startsWith(key(MediaKind.MOVIE, track.remoteId)) }
    }

    override suspend fun hasRemoteChanges(): Boolean {
        val latest = runCatching { TraktRequests.parseLastActivity(call(TraktRequests.lastActivities())) }
            .getOrNull() ?: return true
        if (latest == account.lastActivityValue) return false
        account.lastActivityValue = latest
        watchlists.clear()
        ratings.clear()
        return true
    }

    /** The watchlist and the shows the user is watching, for "Track your library". */
    override suspend fun list(): List<AnimeListEntry> {
        requireLogin()
        val watching = TraktRequests.parseWatchedShows(call(TraktRequests.watchedShows())).map {
            TraktRequests.entry(it, it.traktId, MediaKind.TV, AnimeStatus.WATCHING, 0, 0, null, it.listedAt)
        }
        val planned = listOf(MediaKind.TV, MediaKind.MOVIE).flatMap { kind ->
            TraktRequests.parseList(call(TraktRequests.watchlist(kind)), kind).map {
                TraktRequests.entry(it, it.traktId, kind, AnimeStatus.PLAN_TO_WATCH, 0, 0, null, it.listedAt)
            }
        }
        val seen = watching.map { it.remoteId }.toSet()
        return watching + planned.filterNot { it.kind == MediaKind.TV && it.remoteId in seen }
    }

    suspend fun related(kind: MediaKind, traktId: Long): List<TraktItem> =
        TraktRequests.parseItems(call(TraktRequests.related(kind, traktId)), kind)

    suspend fun recommendations(kind: MediaKind): List<TraktItem> =
        TraktRequests.parseItems(call(TraktRequests.recommendations(kind)), kind)

    // region Helpers

    private suspend fun syncRating(kind: MediaKind, id: Long, wanted: Int?) {
        val current = ratingsOf(kind)?.get(id)
        if (current == wanted) return
        if (wanted != null) {
            write(TraktRequests.rate(kind, id, wanted))
        } else if (current != null) {
            write(TraktRequests.removeRating(kind, id))
        }
        ratings[kind]?.let { cached ->
            val next = if (wanted == null) cached.value - id else cached.value + (id to wanted)
            ratings[kind] = Cached(next, cached.at)
        }
    }

    /** Free accounts have a watchlist limit (HTTP 420): Plan to watch then stays local, best effort. */
    private suspend fun syncWatchlist(kind: MediaKind, id: Long, wanted: Boolean) {
        val listed = id in watchlist(kind)
        if (listed == wanted) return
        try {
            write(if (wanted) TraktRequests.addWatchlist(kind, id) else TraktRequests.removeWatchlist(kind, id))
            watchlists[kind]?.let { cached ->
                watchlists[kind] = Cached(if (wanted) cached.value + id else cached.value - id, cached.at)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (e is HttpException && e.code == 420) {
                logcat(LogPriority.INFO) { "Trakt: watchlist limit reached; Plan to watch stays local" }
            } else if (e is AnimeTrackerAuthException) {
                throw e
            } else {
                logcat(LogPriority.WARN, e) { "Trakt: watchlist update failed" }
            }
        }
    }

    private suspend fun watchlist(kind: MediaKind): Set<Long> {
        watchlists[kind]?.takeIf { clock() - it.at < CACHE_MS }?.let { return it.value }
        val ids = runCatching {
            TraktRequests.parseList(call(TraktRequests.watchlist(kind)), kind).map { it.traktId }.toSet()
        }.getOrElse { if (it is AnimeTrackerAuthException) throw it else emptySet() }
        watchlists[kind] = Cached(ids, clock())
        return ids
    }

    /** null when the ratings couldn't be read, so the local score is kept. */
    private suspend fun ratingsOf(kind: MediaKind): Map<Long, Int>? {
        ratings[kind]?.takeIf { clock() - it.at < CACHE_MS }?.let { return it.value }
        val map = try {
            TraktRequests.parseRatings(call(TraktRequests.ratings(kind)), kind)
        } catch (e: CancellationException) {
            throw e
        } catch (e: AnimeTrackerAuthException) {
            throw e
        } catch (_: Exception) {
            return null
        }
        ratings[kind] = Cached(map, clock())
        return map
    }

    private suspend fun ended(traktId: Long): Boolean {
        ended[traktId]?.takeIf { clock() - it.at < ENDED_CACHE_MS }?.let { return it.value }
        val value = runCatching { TraktRequests.parseEnded(call(TraktRequests.show(traktId))) }.getOrDefault(false)
        ended[traktId] = Cached(value, clock())
        return value
    }

    private fun recentlyScrobbled(kind: MediaKind, id: Long): Set<Int> {
        val prefix = "${key(kind, id)}:"
        val now = clock()
        scrobbled.entries.removeAll { now - it.value > SCROBBLE_MEMORY_MS }
        return scrobbled.keys.filter { it.startsWith(prefix) }.mapNotNull { it.removePrefix(prefix).toIntOrNull() }
            .toSet()
    }

    private fun key(kind: MediaKind, id: Long) = "${TraktRequests.type(kind)}:$id"

    private fun requireLogin() {
        if (!account.isLoggedIn) throw AnimeTrackerAuthException("Not authenticated with Trakt")
    }

    private suspend fun write(request: Request): String = writeLock.withLock {
        val wait = WRITE_SPACING_MS - (clock() - lastWrite)
        if (wait > 0) delay(wait)
        try {
            call(request)
        } finally {
            lastWrite = clock()
        }
    }

    private suspend fun call(request: Request): String = withContext(Dispatchers.IO) {
        client.newCall(request).await().use { response ->
            if (response.code == 401) {
                if (request.url.host == "api.trakt.tv") throw AnimeTrackerAuthException("Trakt: login expired")
                throw HttpException(401)
            }
            if (!response.isSuccessful) throw HttpException(response.code)
            response.body.string()
        }
    }

    // endregion

    companion object {
        private const val CACHE_MS = 2 * 60 * 1000L
        private const val ENDED_CACHE_MS = 24 * 60 * 60 * 1000L
        private const val SCROBBLE_MEMORY_MS = 30 * 60 * 1000L
        private const val WRITE_SPACING_MS = 1_000L
    }
}
