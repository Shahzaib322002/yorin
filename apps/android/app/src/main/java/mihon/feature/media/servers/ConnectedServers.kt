package mihon.feature.media.servers

import mihon.feature.media.jellyfin.ServerRecord
import mihon.feature.media.shares.ShareRecord
import mihon.feature.suwayomi.SuwayomiServerRecord

/** A connected server or shared folder as a Browse list shows it; a tap opens its library. */
sealed interface ServerEntry {
    val key: String
    val title: String
    val subtitle: String

    /** A Jellyfin or Emby account (a media source). */
    data class Media(val sourceId: Long, override val title: String, override val subtitle: String) : ServerEntry {
        override val key get() = "media:$sourceId"
    }

    /** A WebDAV or SMB folder (a media source). */
    data class Share(val sourceId: Long, override val title: String, override val subtitle: String) : ServerEntry {
        override val key get() = "share:$sourceId"
    }

    /** A Suwayomi server, whose sources are manga sources. */
    data class Suwayomi(val serverId: Long, override val title: String, override val subtitle: String) : ServerEntry {
        override val key get() = "suwayomi:$serverId"
    }
}

/** Which servers a Browse list shows: video ones in Anime and Movies & TV, Suwayomi in Manga. */
enum class ServerScope { VIDEO, MANGA, ALL }

object ConnectedServers {

    /** The entries for [scope], each kind in the order it was added: media servers, then folders, then Suwayomi. */
    fun entries(
        scope: ServerScope,
        media: List<ServerRecord>,
        shares: List<ShareRecord>,
        suwayomi: List<SuwayomiServerRecord>,
    ): List<ServerEntry> = buildList {
        if (scope != ServerScope.MANGA) {
            media.sortedBy { it.addedAt }.forEach {
                val subtitle = listOf(it.serverKind.displayName, it.host).joinToString(" · ")
                add(ServerEntry.Media(it.sourceId, it.name, subtitle))
            }
            shares.sortedBy { it.addedAt }.forEach { add(ServerEntry.Share(it.sourceId, it.name, it.subtitle)) }
        }
        if (scope != ServerScope.VIDEO) {
            suwayomi.sortedBy { it.addedAt }.forEach { add(ServerEntry.Suwayomi(it.serverId, it.name, it.subtitle)) }
        }
    }
}
