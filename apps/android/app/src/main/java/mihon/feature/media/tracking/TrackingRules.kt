package mihon.feature.media.tracking

import eu.kanade.tachiyomi.data.track.anime.AnimeListEntry
import eu.kanade.tachiyomi.data.track.anime.AnimeStatus
import mihon.feature.media.core.EpisodeMapper
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaTrack
import kotlin.math.floor
import kotlin.math.roundToInt

/** What a watched episode does to a list entry. Shared with the iOS app; keep both in step. */
object TrackingRules {

    /**
     * The entry after [episode] (relative to the tracker's entry) was watched, or null when nothing changes because
     * trackers only ever move forward.
     *
     * - Watching after Completed starts a rewatch at [episode].
     * - The first episode moves Plan to watch / On hold / Dropped to Watching and sets the start date.
     * - The last episode of a show with a known count sets Completed and the finish date.
     */
    fun onEpisodeWatched(track: MediaTrack, episode: Int, now: Long): MediaTrack? {
        if (episode < 1) return null
        val status = AnimeStatus.from(track.status)
        val total = track.totalEpisodes.toInt()
        val last = total in 1..episode

        if (status == AnimeStatus.COMPLETED) {
            if (last && track.lastEpisodeSeen >= total) {
                // A rewatch of the finale alone isn't worth a status flip.
                return null
            }
            return track.copy(status = AnimeStatus.REWATCHING.value, lastEpisodeSeen = episode.toDouble())
        }
        if (episode <= track.lastEpisodeSeen) return null

        val rewatching = status == AnimeStatus.REWATCHING
        val next = track.copy(
            lastEpisodeSeen = episode.toDouble(),
            status = if (rewatching) track.status else AnimeStatus.WATCHING.value,
            startDate = if (track.startDate == 0L && !rewatching) now else track.startDate,
        )
        return if (last) {
            next.copy(status = AnimeStatus.COMPLETED.value, finishDate = if (rewatching) track.finishDate else now)
        } else {
            next
        }
    }

    /** A status picked in the tracking sheet: Completed fills the count and finish date, Watching the start. */
    fun withStatus(track: MediaTrack, status: AnimeStatus, now: Long): MediaTrack = when (status) {
        AnimeStatus.COMPLETED -> track.copy(
            status = status.value,
            lastEpisodeSeen = track.totalEpisodes.takeIf { it > 0 }?.toDouble() ?: track.lastEpisodeSeen,
            finishDate = track.finishDate.takeIf { it > 0 } ?: now,
            startDate = track.startDate.takeIf { it > 0 } ?: now,
        )
        AnimeStatus.WATCHING -> track.copy(status = status.value, startDate = track.startDate.takeIf { it > 0 } ?: now)
        AnimeStatus.REWATCHING -> track.copy(status = status.value, lastEpisodeSeen = 0.0)
        else -> track.copy(status = status.value)
    }

    /** An episode count set by hand in the tracking sheet, with the same status rules as watching. */
    fun withProgress(track: MediaTrack, episode: Int, now: Long): MediaTrack {
        val clamped = episode.coerceAtLeast(0)
        if (clamped > track.lastEpisodeSeen) onEpisodeWatched(track, clamped, now)?.let { return it }
        return track.copy(lastEpisodeSeen = clamped.toDouble())
    }

    /**
     * The tracker's episode number for a source episode: kept when it is a whole number within the entry, mapped
     * through ani.zip when the source numbers absolutely. Specials (season 0, half episodes, non-entry numbers) give
     * null and are never sent.
     */
    fun trackerEpisode(number: Double, season: Double, mapper: EpisodeMapper?): Int? {
        if (number < 1 || number != floor(number) || season == 0.0) return null
        val whole = number.toInt()
        return if (mapper == null) whole else mapper.resolveSourceNumber(whole)
    }

    /** [trackerEpisode] for an entry of [kind]: Movies & TV use [TvEpisodeCode]. */
    fun trackerEpisode(kind: MediaKind, number: Double, season: Double, mapper: EpisodeMapper?): Int? = when (kind) {
        MediaKind.TV, MediaKind.MOVIE -> TvEpisodeCode.of(kind, number, season)
        else -> trackerEpisode(number, season, mapper)
    }

    /** The highest tracker episode the user has watched locally. */
    fun localProgress(
        episodes: List<MediaEpisode>,
        mapper: EpisodeMapper?,
        kind: MediaKind = MediaKind.ANIME,
    ): Int =
        episodes.filter { it.seen }
            .mapNotNull { trackerEpisode(kind, it.episodeNumber, it.seasonNumber, mapper) }
            .maxOrNull() ?: 0

    /** The unwatched local episodes up to [remoteProgress], which a "tracker is ahead" catch-up marks watched. */
    fun catchUpEpisodes(
        episodes: List<MediaEpisode>,
        remoteProgress: Int,
        mapper: EpisodeMapper?,
        kind: MediaKind = MediaKind.ANIME,
    ): List<MediaEpisode> =
        episodes.filter { episode ->
            if (episode.seen) return@filter false
            val number = trackerEpisode(kind, episode.episodeNumber, episode.seasonNumber, mapper)
                ?: return@filter false
            number <= remoteProgress
        }

    /** A remote entry as the local track, keeping the local ids. */
    fun fromRemote(local: MediaTrack, remote: AnimeListEntry): MediaTrack = local.copy(
        remoteId = remote.remoteId,
        libraryId = remote.libraryId ?: local.libraryId,
        title = remote.title.ifBlank { local.title },
        lastEpisodeSeen = remote.progress.toDouble(),
        totalEpisodes = remote.totalEpisodes.toLong().takeIf { it > 0 } ?: local.totalEpisodes,
        status = keptStatus(local, remote).value,
        score = if (remote.score < 0) local.score else remote.score,
        remoteUrl = remote.remoteUrl.ifBlank { local.remoteUrl },
        startDate = if (remote.startDate < 0) local.startDate else remote.startDate,
        finishDate = if (remote.finishDate < 0) local.finishDate else remote.finishDate,
        private = remote.private,
    )

    /** Trakt's history-derived status can't say On hold, Dropped or Rewatching; a local one of those stays. */
    private fun keptStatus(local: MediaTrack, remote: AnimeListEntry): AnimeStatus {
        if (!remote.statusDerived) return remote.status
        val mine = AnimeStatus.from(local.status) ?: return remote.status
        return when {
            mine == AnimeStatus.ON_HOLD || mine == AnimeStatus.DROPPED ->
                if (remote.status == AnimeStatus.COMPLETED) remote.status else mine
            mine == AnimeStatus.REWATCHING && remote.status == AnimeStatus.COMPLETED -> mine
            else -> remote.status
        }
    }

    /** Whether the fields both sides keep differ. */
    fun differs(a: MediaTrack, b: MediaTrack): Boolean =
        a.status != b.status || a.lastEpisodeSeen != b.lastEpisodeSeen || a.score != b.score ||
            a.startDate != b.startDate || a.finishDate != b.finishDate

    sealed interface Merge {
        /** Nothing differs. */
        data object Same : Merge

        /** The remote entry wins; store it locally. */
        data class TakeRemote(val track: MediaTrack) : Merge

        /** The local change wins; send it. */
        data object PushLocal : Merge
    }

    /**
     * Two-way sync: with no unsent local change the tracker is the truth; with one, the newer `updatedAt` wins.
     * [localUpdatedAt] is when the user last changed the entry here.
     */
    fun merge(local: MediaTrack, remote: AnimeListEntry, pendingLocal: Boolean, localUpdatedAt: Long): Merge {
        val incoming = fromRemote(local, remote)
        if (!differs(local, incoming)) return if (pendingLocal) Merge.PushLocal else Merge.Same
        if (!pendingLocal) return Merge.TakeRemote(incoming)
        // History trackers (Trakt) only move forward: plays made elsewhere are never removed by an older change.
        if (remote.statusDerived && remote.progress > local.lastEpisodeSeen) return Merge.TakeRemote(incoming)
        return if (remote.updatedAt > localUpdatedAt) Merge.TakeRemote(incoming) else Merge.PushLocal
    }

    /** The 1–10 personal score for a 0–10 tracker score, or null when unscored. */
    fun personalScore(trackScore: Double): Int? =
        trackScore.takeIf { it > 0 }?.roundToInt()?.coerceIn(1, 10)

    /** `media_track.score` (0–10) for a personal 1–10 score; each tracker converts it at its own boundary. */
    fun trackScore(personal: Int?): Double = personal?.coerceIn(1, 10)?.toDouble() ?: 0.0
}
