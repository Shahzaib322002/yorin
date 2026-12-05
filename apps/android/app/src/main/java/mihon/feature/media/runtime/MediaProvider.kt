package mihon.feature.media.runtime

import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamOffer

/**
 * What the show page, library and player need from where a title came from: a JS media source, or Stremio add-ons
 * (one synthetic source).
 */
interface MediaProvider {
    val name: String
    val info: MediaSourceInfo

    suspend fun getDetail(url: String, options: MediaOptions = MediaOptions()): MediaDetail

    /** Episodes for a [getDetail] that left them out; empty when the provider has no separate call. */
    suspend fun episodesOf(url: String, options: MediaOptions = MediaOptions()): List<MediaEpisode>

    suspend fun getVideoSources(episodeUrl: String, options: MediaOptions = MediaOptions()): List<MediaStream>

    /** The source picker's list: the streams plus links and hidden torrents when the provider has them. */
    suspend fun offer(episodeUrl: String, options: MediaOptions = MediaOptions()): StreamOffer =
        StreamOffer(getVideoSources(episodeUrl, options))

    /** The playable stream behind a [MediaStream.pending] one this provider offered. */
    suspend fun resolvePending(stream: MediaStream): MediaStream =
        throw IllegalStateException("$name resolves no streams later")
}
