package mihon.feature.media.ui.detail

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubDubChoice
import mihon.feature.media.jellyfin.JellyfinProvider
import mihon.feature.media.jellyfin.JellyfinRules
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.runtime.MediaSourceInfo
import mihon.feature.media.stremio.StremioRef
import mihon.feature.media.ui.recents.MediaUpdates
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaKind
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import mihon.feature.media.runtime.MediaEpisode as RemoteEpisode

/** Writes what a source returned into the media database, keeping the user's progress. */
@Inject
@SingleIn(AppScope::class)
class MediaSync(
    private val mediaRepository: MediaRepository,
    private val episodeRepository: MediaEpisodeRepository,
) {

    /**
     * Inserts or refreshes the entry and its episodes. [favorite] null keeps the stored value. [kind] overrides the
     * source's kind; a Stremio title stored as anime (docs/stremio-anime-detect.md) stays anime.
     * @return the stored entry.
     */
    suspend fun store(
        sourceId: Long,
        url: String,
        detail: MediaDetail,
        info: MediaSourceInfo?,
        episodes: List<RemoteEpisode>,
        favorite: Boolean? = null,
        now: Long = System.currentTimeMillis(),
        kind: MediaKind? = null,
    ): Media {
        val existing = mediaRepository.getByUrlAndSourceId(url, sourceId)
        val base = existing ?: Media.create(sourceId, url, detail.item.title.ifBlank { url })
        val updated = base.copy(
            kind = kind
                ?: existing?.kind?.takeIf { it == MediaKind.ANIME && sourceId == MediaSources.STREMIO_ID }
                ?: kindOf(info, detail.item.type),
            title = detail.item.title.ifBlank { base.title },
            description = detail.description ?: base.description,
            genre = detail.genres.ifEmpty { detail.item.genres }.ifEmpty { base.genre },
            thumbnailUrl = detail.item.cover ?: base.thumbnailUrl,
            backgroundUrl = detail.raw.string("banner") ?: detail.raw.string("backdrop") ?: base.backgroundUrl,
            year = detail.item.year ?: base.year,
            favorite = favorite ?: base.favorite,
            dateAdded = if (favorite == true && !base.favorite) now else base.dateAdded,
            initialized = true,
            lastUpdate = now,
        )
        val media = if (existing == null) {
            updated.copy(id = mediaRepository.insert(updated))
        } else {
            mediaRepository.update(updated)
            updated
        }
        syncEpisodes(media.id, episodes, now)
        mergeServerState(media.id, episodes)
        listOfNotNull(
            detail.malId?.let { "mal" to it.toString() },
            detail.anilistId?.let { "anilist" to it.toString() },
            detail.tmdbId?.let { "tmdb" to it.toString() },
            detail.raw.string("imdbId")?.let { "imdb" to it },
            detail.raw.string("tvdbId")?.let { "tvdb" to it },
            StremioRef.parse(url)?.takeIf { sourceId == MediaSources.STREMIO_ID }
                ?.let { MediaExternalId.STREMIO_PREFIX + it.type to it.id },
        ).forEach { (provider, id) -> mediaRepository.upsertExternalId(MediaExternalId(media.id, provider, id)) }
        return media
    }

    /** A media server keeps the watch state: its positions and watched marks are merged in (seen is never undone). */
    private suspend fun mergeServerState(mediaId: Long, remote: List<RemoteEpisode>) {
        val server = remote.filter { it.raw.containsKey(JellyfinProvider.SERVER_PLAYED) }.associateBy { it.url }
        if (server.isEmpty()) return
        episodeRepository.getByMediaId(mediaId).forEach { stored ->
            val episode = server[stored.url] ?: return@forEach
            val played = (episode.raw[JellyfinProvider.SERVER_PLAYED] as? JsonPrimitive)?.booleanOrNull ?: false
            val position = (episode.raw[JellyfinProvider.SERVER_POSITION] as? JsonPrimitive)?.longOrNull ?: 0
            val (seen, merged) = JellyfinRules.mergeWatchState(stored.seen, stored.positionMs, played, position)
            if (seen != stored.seen || merged != stored.positionMs) {
                episodeRepository.updateProgress(stored.id, seen, merged, stored.durationMs)
            }
        }
    }

    /**
     * "Watching from": moves [media] to [url] on [sourceId] with the new source's [episodes], keeping progress per
     * episode number (not per address), and the entry's tracks, history and library state. A row the user left on
     * the target before (browsed, never kept) gives its progress and makes way.
     */
    suspend fun moveTo(
        media: Media,
        sourceId: Long,
        url: String,
        detail: MediaDetail,
        episodes: List<RemoteEpisode>,
        now: Long = System.currentTimeMillis(),
    ): Media {
        var stored = episodeRepository.getByMediaId(media.id)
        mediaRepository.getByUrlAndSourceId(url, sourceId)?.takeIf { it.id != media.id }?.let { other ->
            val theirs = episodeRepository.getByMediaId(other.id).filter { it.seen || it.positionMs > 0 }
            val mine = stored.associateBy { it.episodeNumber }
            theirs.forEach { episode ->
                val own = mine[episode.episodeNumber] ?: return@forEach
                if (!own.seen && (episode.seen || episode.positionMs > own.positionMs)) {
                    episodeRepository.updateProgress(own.id, episode.seen, episode.positionMs, episode.durationMs)
                }
            }
            mediaRepository.delete(other.id)
            stored = episodeRepository.getByMediaId(media.id)
        }
        mediaRepository.moveSource(media.id, sourceId, url)
        val remap = remap(media.id, stored, episodes, now)
        if (remap.deletes.isNotEmpty()) episodeRepository.delete(remap.deletes)
        remap.updates.forEach {
            episodeRepository.updateUrl(it.id, it.url)
            episodeRepository.update(it)
        }
        if (remap.inserts.isNotEmpty()) episodeRepository.insert(remap.inserts)
        listOfNotNull(
            detail.malId?.let { "mal" to it.toString() },
            detail.anilistId?.let { "anilist" to it.toString() },
        ).forEach { (provider, id) -> mediaRepository.upsertExternalId(MediaExternalId(media.id, provider, id)) }
        val moved = media.copy(sourceId = sourceId, url = url, lastUpdate = now)
        mediaRepository.update(moved)
        return moved
    }

    /** @return the episodes that are new for the user: none on a title's first sync. */
    suspend fun syncEpisodes(
        mediaId: Long,
        remote: List<RemoteEpisode>,
        now: Long = System.currentTimeMillis(),
    ): List<MediaEpisode> {
        val stored = episodeRepository.getByMediaId(mediaId)
        val diff = diff(mediaId, stored, remote, now)
        if (diff.inserts.isNotEmpty()) episodeRepository.insert(diff.inserts)
        diff.updates.forEach { episodeRepository.update(it) }
        diff.progress.forEach { episodeRepository.updateProgress(it.id, it.seen, it.positionMs, it.durationMs) }
        if (diff.deletes.isNotEmpty()) episodeRepository.delete(diff.deletes)
        return MediaUpdates.newInserts(stored, diff.inserts)
    }

    data class Diff(
        val inserts: List<MediaEpisode>,
        val updates: List<MediaEpisode>,
        /** Duplicate rows (same episode under a sub and a dub address) folded into the kept one. */
        val deletes: List<Long> = emptyList(),
        /** Kept rows that took over a deleted duplicate's progress. */
        val progress: List<MediaEpisode> = emptyList(),
    )

    companion object {

        /** The episode's identity whatever sub/dub kind its address carries (`example://dub/1/2` = `…/sub/1/2`). */
        fun episodeKey(url: String): String = SubDubChoice.episodeUrl(url, StreamKind.SUB)

        /** New episodes by sub/dub-agnostic address and refreshed metadata for known ones; progress is never lost. */
        fun diff(mediaId: Long, stored: List<MediaEpisode>, remote: List<RemoteEpisode>, now: Long): Diff {
            // Stored duplicates of one episode: keep the one with the most progress, fold the others into it.
            val deletes = mutableListOf<Long>()
            val progress = mutableListOf<MediaEpisode>()
            val byKey = stored.groupBy { episodeKey(it.url) }.mapValues { (_, rows) ->
                if (rows.size == 1) return@mapValues rows[0]
                val keep = rows.maxWith(compareBy<MediaEpisode>({ it.seen }, { it.positionMs }, { -it.id }))
                deletes += rows.filter { it.id != keep.id }.map { it.id }
                val seen = rows.any { it.seen }
                if (seen != keep.seen) {
                    val merged = keep.copy(seen = seen)
                    progress += merged
                    merged
                } else {
                    keep
                }
            }
            val inserts = mutableListOf<MediaEpisode>()
            val updates = mutableListOf<MediaEpisode>()
            remote.distinctBy { episodeKey(it.url) }.forEachIndexed { index, episode ->
                val fresh = fromRemote(mediaId, episode, index, now)
                val known = byKey[episodeKey(episode.url)]
                if (known == null) {
                    inserts += fresh
                } else {
                    val merged = known.copy(
                        name = fresh.name,
                        episodeNumber = fresh.episodeNumber,
                        seasonNumber = fresh.seasonNumber,
                        sourceOrder = fresh.sourceOrder,
                        filler = fresh.filler || known.filler,
                        previewUrl = fresh.previewUrl ?: known.previewUrl,
                        durationMs = known.durationMs.takeIf { it > 0 } ?: fresh.durationMs,
                    )
                    if (merged != known) updates += merged
                }
            }
            return Diff(inserts, updates, deletes, progress)
        }

        data class Remap(val updates: List<MediaEpisode>, val inserts: List<MediaEpisode>, val deletes: List<Long>)

        /**
         * The stored episodes on a new source: each new episode takes over the stored row with its number (that row's
         * progress, a new address); rows the new source doesn't have go. When the numbers hardly overlap (a source that
         * counts on from the previous season), they pair up in order instead.
         */
        fun remap(mediaId: Long, stored: List<MediaEpisode>, remote: List<RemoteEpisode>, now: Long): Remap {
            val fresh = remote.distinctBy { episodeKey(it.url) }.mapIndexed { index, episode ->
                fromRemote(mediaId, episode, index, now)
            }
            val ordered = stored.sortedWith(compareBy({ it.seasonNumber }, { it.episodeNumber }))
            val numbers = stored.map { it.episodeNumber }.toSet()
            val overlap = fresh.count { it.episodeNumber in numbers }
            val byOrder = overlap * 2 < minOf(stored.size, fresh.size)
            val pool = if (byOrder) {
                fresh.sortedWith(compareBy({ it.seasonNumber }, { it.episodeNumber }))
                    .mapIndexed { index, episode -> episode to ordered.getOrNull(index) }
            } else {
                // One row per number: the one with the most progress.
                val best = stored.groupBy { it.episodeNumber }.mapValues { (_, rows) ->
                    rows.maxWith(compareBy<MediaEpisode>({ it.seen }, { it.positionMs }, { -it.id }))
                }
                fresh.map { it to best[it.episodeNumber] }
            }
            val used = mutableSetOf<Long>()
            val updates = mutableListOf<MediaEpisode>()
            val inserts = mutableListOf<MediaEpisode>()
            pool.forEach { (episode, own) ->
                if (own == null || !used.add(own.id)) {
                    inserts += episode
                } else {
                    updates += own.copy(
                        url = episode.url,
                        name = episode.name,
                        episodeNumber = episode.episodeNumber,
                        seasonNumber = episode.seasonNumber,
                        sourceOrder = episode.sourceOrder,
                        filler = episode.filler,
                        previewUrl = episode.previewUrl ?: own.previewUrl,
                    )
                }
            }
            return Remap(updates, inserts, stored.map { it.id }.filterNot { it in used })
        }

        fun fromRemote(mediaId: Long, episode: RemoteEpisode, index: Int, now: Long) =
            MediaEpisode.create(episode.url, episode.title.orEmpty()).copy(
                mediaId = mediaId,
                episodeNumber = episode.number,
                seasonNumber = seasonOf(episode) ?: -1.0,
                sourceOrder = index.toLong(),
                dateFetch = now,
                filler = isFiller(episode),
                durationMs = durationMsOf(episode),
                previewUrl = episode.thumbnail,
            )

        fun seasonOf(episode: RemoteEpisode): Double? = (episode.raw["season"] as? JsonPrimitive)?.doubleOrNull

        fun isFiller(episode: RemoteEpisode): Boolean =
            (episode.raw["filler"] as? JsonPrimitive)?.booleanOrNull
                ?: (episode.raw["isFiller"] as? JsonPrimitive)?.booleanOrNull
                ?: false

        /** `duration` in seconds (or milliseconds when it is clearly too large for seconds). */
        fun durationMsOf(episode: RemoteEpisode): Long {
            val value = (episode.raw["duration"] as? JsonPrimitive)?.doubleOrNull ?: return 0
            return if (value > 100_000) value.toLong() else (value * 1000).toLong()
        }

        /** Anime sources make anime; anything else is a show unless the item says it is a movie. */
        fun kindOf(info: MediaSourceInfo?, itemType: String?): MediaKind {
            val types = info?.type.orEmpty().map { it.lowercase() }
            if (types.isEmpty() || "anime" in types) return MediaKind.ANIME
            return if (itemType?.lowercase() == "movie") MediaKind.MOVIE else MediaKind.TV
        }
    }
}

internal fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content
