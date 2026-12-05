package mihon.feature.media.ui.library

import mihon.feature.media.servers.ServerStatus

enum class ServerType { JELLYFIN, EMBY, WEBDAV, SMB }

/** A server or shared folder as Library › "Your servers" shows it. */
data class LibraryServer(val sourceId: Long, val name: String, val type: ServerType, val status: ServerStatus)

/** Library › source filter: everything, everything not from a server, or one server's titles. */
sealed interface SourceFilter {
    data object All : SourceFilter

    data object SourcesAndAddons : SourceFilter

    data class Server(val sourceId: Long) : SourceFilter
}

/** The words a status line is made of, so the rules stay testable without resources. */
class ServerStatusTexts(
    val signedIn: String,
    val signedOut: String,
    val unreachable: String,
    val movies: (Int) -> String,
    val shows: (Int) -> String,
)

object LibraryServers {

    private const val ALL = "all"
    private const val ADDONS = "addons"

    fun format(filter: SourceFilter): String = when (filter) {
        SourceFilter.All -> ALL
        SourceFilter.SourcesAndAddons -> ADDONS
        is SourceFilter.Server -> filter.sourceId.toString()
    }

    /** The stored filter; a server that was removed since falls back to All. */
    fun parse(raw: String, serverIds: Set<Long>): SourceFilter = when (raw) {
        ADDONS -> SourceFilter.SourcesAndAddons
        else -> raw.toLongOrNull()?.takeIf { it in serverIds }?.let(SourceFilter::Server) ?: SourceFilter.All
    }

    /** Whether a title from [sourceId] shows under [filter]; [serverIds] are every server's and share's ids. */
    fun matches(sourceId: Long, filter: SourceFilter, serverIds: Set<Long>): Boolean = when (filter) {
        SourceFilter.All -> true
        SourceFilter.SourcesAndAddons -> sourceId !in serverIds
        is SourceFilter.Server -> sourceId == filter.sourceId
    }

    fun filter(entries: List<MediaLibraryEntry>, filter: SourceFilter, serverIds: Set<Long>): List<MediaLibraryEntry> =
        if (filter == SourceFilter.All) entries else entries.filter { matches(it.media.sourceId, filter, serverIds) }

    /** Without a token or password the server is signed out, whatever it last answered. */
    fun status(signedIn: Boolean, last: ServerStatus?): ServerStatus = when {
        !signedIn -> ServerStatus.SignedOut
        else -> last ?: ServerStatus.SignedIn()
    }

    /** "Signed in · 1,240 movies · 86 shows", "Signed in", "Signed out — sign in again" or "Can't reach". */
    fun statusText(status: ServerStatus, texts: ServerStatusTexts): String = when (status) {
        ServerStatus.SignedOut -> texts.signedOut
        ServerStatus.Unreachable -> texts.unreachable
        is ServerStatus.SignedIn -> listOfNotNull(
            texts.signedIn,
            status.movies?.takeIf { it > 0 }?.let(texts.movies),
            status.shows?.takeIf { it > 0 }?.let(texts.shows),
        ).joinToString(" · ")
    }
}
