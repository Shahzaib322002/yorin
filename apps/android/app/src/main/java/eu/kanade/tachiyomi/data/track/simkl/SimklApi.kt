package eu.kanade.tachiyomi.data.track.simkl

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeSearchResult
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackerAuthException
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.data.track.anime.ExternalIdTracker
import eu.kanade.tachiyomi.data.track.anime.SavedEntry
import eu.kanade.tachiyomi.data.track.anime.ScrobbleAction
import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import mihon.feature.media.tracking.TrackingRules
import mihon.feature.media.tracking.TvTrackingRules
import okhttp3.OkHttpClient
import okhttp3.Request
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack

/**
 * Simkl for Movies & TV (and anime when the user turns it on): OAuth 2.0 device login, history, lists, ratings and scrobbling.
 * Items are matched by IMDb / TMDB / TVDB / MAL ids, which Simkl resolves itself.
 */
class SimklApi(
    private val clientId: String,
    appVersion: String,
    private val account: SimklAccount,
    baseClient: OkHttpClient,
    private val clock: () -> Long = System::currentTimeMillis,
) : ExternalIdTracker {

    private val client = baseClient.newBuilder()
        .addInterceptor(SimklInterceptor(clientId, appVersion, account))
        .build()

    override val trackerId: Long = AnimeTrackers.SIMKL
    override val name: String = "Simkl"
    override val isLoggedIn: Boolean get() = account.isLoggedIn
    override val canImport: Boolean = true
    override val kinds: Set<MediaKind> = setOf(MediaKind.TV, MediaKind.MOVIE)

    // region Login

    suspend fun requestDeviceCode(): SimklDeviceCode =
        SimklRequests.parseDeviceCode(rawCall(SimklRequests.deviceCode(clientId)).first)

    /** One poll; on a token the login is stored. Tokens from the old PIN login stay valid. */
    suspend fun pollDeviceCode(deviceCode: String): SimklRequests.PollResult {
        val (body, code) = rawCall(SimklRequests.pollToken(clientId, deviceCode))
        val result = SimklRequests.parsePoll(body, code)
        if (result is SimklRequests.PollResult.Token) {
            account.setToken(result.accessToken)
            runCatching { SimklRequests.parseUsername(call(SimklRequests.settings())) }.getOrNull()
                ?.let(account.username::set)
        }
        return result
    }

    fun logout() = account.logout()

    // endregion

    override suspend fun search(query: String): List<AnimeSearchResult> =
        listOf(MediaKind.TV, MediaKind.MOVIE).flatMap { kind ->
            runCatching { SimklRequests.parseSearch(call(SimklRequests.search(kind, query)), kind) }.getOrDefault(
                emptyList(),
            )
        }

    override suspend fun lookup(kind: MediaKind, ids: Map<String, String>): AnimeSearchResult? {
        requireLogin()
        ids["simkl"]?.toLongOrNull()?.let { id ->
            return AnimeSearchResult(id, "", emptyList(), null, 0, null, null, SimklRequests.webUrl(kind, id))
        }
        val usable = ids.filterKeys { it in LOOKUP_KEYS }.filterValues { it.isNotBlank() }
        if (usable.isEmpty()) return null
        val found = SimklRequests.parseWatched(call(SimklRequests.watched(usable, episodes = false)), kind)
            ?: return null
        return AnimeSearchResult(
            found.simklId,
            "",
            emptyList(),
            null,
            found.total,
            null,
            null,
            SimklRequests.webUrl(kind, found.simklId),
        )
    }

    override suspend fun getEntry(remoteId: Long): AnimeListEntry? = getEntry(remoteId, MediaKind.TV)

    override suspend fun getEntry(remoteId: Long, kind: MediaKind): AnimeListEntry? {
        requireLogin()
        val watched = remote(remoteId, kind) ?: return null
        val entry = SimklRequests.entry(watched, kind, "") ?: return null
        val previous = account.synced(remoteId)
        account.setSynced(remoteId, SimklSynced(entry.progress, watched.list, previous?.rating))
        return entry
    }

    override suspend fun save(track: MediaTrack): SavedEntry {
        requireLogin()
        val kind = SimklRequests.kindOfUrl(track.remoteUrl)
        val id = track.remoteId
        val status = AnimeStatus.from(track.status) ?: AnimeStatus.WATCHING
        val list = SimklRequests.listName(status, kind)
        val synced = account.synced(id)
        val target = track.lastEpisodeSeen.toInt()
        var serverList = synced?.list

        if (kind == MediaKind.MOVIE) {
            val watched = target >= 1
            if (watched && synced?.progress != 1) {
                call(SimklRequests.addHistory(kind, id, emptyList(), null, clock()))
                serverList = "completed"
            } else if (!watched && synced?.progress == 1) {
                // A movie's history is the item itself: removing it takes it off the list too.
                call(SimklRequests.removeHistory(kind, id, emptyList()))
                serverList = null
            }
        } else {
            val remote = remote(id, kind) ?: throw HttpException(404)
            serverList = remote.list
            val diff = TvTrackingRules.historyDiff(
                aired = remote.aired,
                watched = remote.watched,
                previous = synced?.progress?.takeIf { status != AnimeStatus.REWATCHING },
                target = target,
            )
            if (diff.add.isNotEmpty()) {
                call(SimklRequests.addHistory(kind, id, diff.add, null, clock()))
                val finished = track.totalEpisodes > 0 && target >= track.totalEpisodes
                serverList = if (finished) "completed" else "watching"
            }
            if (diff.remove.isNotEmpty()) call(SimklRequests.removeHistory(kind, id, diff.remove))
        }
        if (serverList != list) call(SimklRequests.addToList(kind, id, list))

        val rating = TrackingRules.personalScore(track.score)
        if (rating != synced?.rating) {
            if (rating != null) {
                call(SimklRequests.rate(kind, id, rating))
            } else if (synced?.rating != null) {
                call(SimklRequests.removeRating(kind, id))
            }
        }
        account.setSynced(id, SimklSynced(target, list, rating))
        return SavedEntry(libraryId = null, updatedAt = clock())
    }

    override suspend fun delete(track: MediaTrack) {
        call(SimklRequests.removeAll(SimklRequests.kindOfUrl(track.remoteUrl), track.remoteId))
    }

    override suspend fun scrobble(track: MediaTrack, action: ScrobbleAction, episode: Int, progress: Float) {
        val kind = SimklRequests.kindOfUrl(track.remoteUrl)
        try {
            call(SimklRequests.scrobble(action, kind, track.remoteId, episode, progress))
        } catch (e: HttpException) {
            // 400 is Simkl's 20-second per-user scrobble lock; 409 a duplicate. Scrobbles are best effort.
            if (e.code != 400 && e.code != 409) throw e
        }
    }

    /** Simkl keeps one watch per movie (separate rewatches need Pro); a rewatch refreshes the watch date. */
    override suspend fun addPlay(track: MediaTrack) {
        call(SimklRequests.addHistory(MediaKind.MOVIE, track.remoteId, emptyList(), null, clock()))
    }

    /** Nothing to take back: [addPlay] only moved the watch date. */
    override suspend fun removeLastPlay(track: MediaTrack) = Unit

    override suspend fun hasRemoteChanges(): Boolean {
        val latest = runCatching { SimklRequests.parseActivity(call(SimklRequests.activities())) }.getOrNull()
            ?: return true
        if (latest == account.lastActivityValue) return false
        account.lastActivityValue = latest
        return true
    }

    /** Watching and Plan to watch, for "Track your library" (an explicit, one-off import). */
    override suspend fun list(): List<AnimeListEntry> {
        requireLogin()
        val buckets = listOf(
            MediaKind.TV to "watching",
            MediaKind.TV to "plantowatch",
            MediaKind.MOVIE to "plantowatch",
        )
        return buckets.flatMap { (kind, status) ->
            SimklRequests.parseAllItems(call(SimklRequests.allItems(kind, status)), kind)
        }
    }

    private suspend fun remote(id: Long, kind: MediaKind): SimklWatched? = SimklRequests.parseWatched(
        call(SimklRequests.watched(mapOf("simkl" to id.toString()), episodes = kind != MediaKind.MOVIE)),
        kind,
    )

    private fun requireLogin() {
        if (!account.isLoggedIn) throw AnimeTrackerAuthException("Not authenticated with Simkl")
    }

    /** The body and status, for the login calls that answer errors with a JSON body. */
    private suspend fun rawCall(request: Request): Pair<String, Int> = withContext(Dispatchers.IO) {
        client.newCall(request).await().use { response -> response.body.string().ifBlank { "{}" } to response.code }
    }

    private suspend fun call(request: Request): String = withContext(Dispatchers.IO) {
        client.newCall(request).await().use { response ->
            if (response.code == 401) throw AnimeTrackerAuthException("Simkl: login expired")
            if (!response.isSuccessful) throw HttpException(response.code)
            response.body.string().ifBlank { "{}" }
        }
    }

    companion object {
        private val LOOKUP_KEYS = setOf("imdb", "tmdb", "tvdb", "mal", "anilist", "kitsu", "anidb")
    }
}
