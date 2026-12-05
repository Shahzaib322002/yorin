package mihon.feature.media.ui.detail

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.jellyfin.JellyfinServers
import mihon.feature.media.runtime.MediaProvider
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.media.shares.Shares
import mihon.feature.media.stremio.StremioProvider
import shiori.domain.media.model.MediaSources

/** Where a stored or browsed title's details and streams come from, by source id. */
@Inject
@SingleIn(AppScope::class)
class MediaProviders(
    private val sources: MediaSourceManager,
    val stremio: StremioProvider,
    val anilist: AniListAnimeProvider,
    val servers: JellyfinServers,
    val shares: Shares,
) {
    suspend fun get(sourceId: Long): MediaProvider? {
        if (sourceId == MediaSources.STREMIO_ID) return stremio
        if (sourceId == MediaSources.ANILIST_ID) return anilist
        servers.provider(sourceId)?.let { return it }
        shares.provider(sourceId)?.let { return it }
        sources.start()
        return sources.source(sourceId)
    }

    suspend fun require(sourceId: Long): MediaProvider = get(sourceId) ?: throw MediaSourceMissingException(sourceId)
}
