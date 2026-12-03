package mihon.feature.media.core

/** A link a stream list carries that the player doesn't play: a YouTube trailer or a page to open elsewhere. */
data class StreamLink(val title: String, val source: String, val url: String, val trailer: Boolean)

/**
 * What the source picker shows for an episode: playable [streams], [links] to open outside the player, and how many
 * torrent streams were left out (they're never resolved).
 */
data class StreamOffer(
    val streams: List<MediaStream>,
    val links: List<StreamLink> = emptyList(),
    val hiddenTorrents: Int = 0,
) {
    operator fun plus(other: StreamOffer) = StreamOffer(
        streams = streams + other.streams.filterNot { new -> streams.any { it.url == new.url } },
        links = links + other.links.filterNot { new -> links.any { it.url == new.url } },
        hiddenTorrents = hiddenTorrents + other.hiddenTorrents,
    )

    companion object {
        val EMPTY = StreamOffer(emptyList())
    }
}
