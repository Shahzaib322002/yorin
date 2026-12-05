package mihon.feature.media.core

/** A link a stream list carries that the player doesn't play: a YouTube trailer or a page to open elsewhere. */
data class StreamLink(val title: String, val source: String, val url: String, val trailer: Boolean)

/**
 * What the source picker shows for an episode: playable [streams], [links] to open outside the player, and the
 * torrent streams: [hiddenTorrents] counts every one the add-ons returned, [torrents] holds those the torrent engine
 * can start. They are listed only when torrent streaming may run, always after [streams], and never reach autoplay.
 */
data class StreamOffer(
    val streams: List<MediaStream>,
    val links: List<StreamLink> = emptyList(),
    val hiddenTorrents: Int = 0,
    val torrents: List<MediaStream> = emptyList(),
) {
    operator fun plus(other: StreamOffer) = StreamOffer(
        streams = streams + other.streams.filterNot { new -> streams.any { it.url == new.url } },
        links = links + other.links.filterNot { new -> links.any { it.url == new.url } },
        hiddenTorrents = hiddenTorrents + other.hiddenTorrents,
        torrents = torrents + other.torrents.filterNot { new -> torrents.any { it.url == new.url } },
    )

    /** The "N torrent streams hidden" count: all of them, or with torrents [listed] the ones that can't start. */
    fun hiddenTorrentCount(listed: Boolean): Int =
        if (listed) (hiddenTorrents - torrents.size).coerceAtLeast(0) else hiddenTorrents

    companion object {
        val EMPTY = StreamOffer(emptyList())
    }
}

/**
 * A stream the list offers that starts only when it plays: a P2P torrent ([MediaStream.torrent], started by the
 * torrent engine behind the gate and the one-time explanation), a debrid torrent ([MediaStream.debrid], its HTTPS
 * link fetched from TorBox) or a stream its source resolves then ([MediaStream.pending]). Once started its URL is a
 * real `http(s)` address.
 */
val MediaStream.isOffer: Boolean
    get() = (torrent != null || debrid != null || pending != null) && !url.startsWith("http")

/** A listed P2P torrent: these come after every web and debrid stream. */
val MediaStream.isP2pOffer: Boolean
    get() = torrent != null && isOffer

/** The torrent behind a P2P or debrid stream. */
val MediaStream.offerTorrent: TorrentRef?
    get() = torrent ?: debrid?.torrent
