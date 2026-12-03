package mihon.feature.media.ui.extensions

import mihon.feature.media.runtime.MediaRepoEntry
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import shiori.domain.media.model.MediaSourceRepo

/** Installed sources grouped per repository, [ourRepo] (when given) first as "Our sources". */
object MediaSourceGroups {

    data class Group<T>(val title: String, val sources: List<T>)

    fun <T> group(
        items: List<T>,
        repos: List<MediaSourceRepo>,
        ourTitle: String,
        entryOf: (T) -> MediaRepoEntry,
        ourRepo: String? = null,
    ): List<Group<T>> {
        val names = repos.associate { it.url to it.name }
        return items.sortedBy { entryOf(it).name.lowercase() }
            .groupBy { entryOf(it).repoUrl }
            .map { (url, sources) ->
                val title = if (url == ourRepo) ourTitle else names[url]?.ifBlank { null } ?: repoLabel(url)
                (url == ourRepo) to Group(title, sources)
            }
            .sortedWith(compareBy({ !it.first }, { it.second.title.lowercase() }))
            .map { it.second }
    }

    fun group(
        items: List<mihon.feature.media.runtime.InstalledMediaSource>,
        repos: List<MediaSourceRepo>,
        ourTitle: String,
    ) = group(items, repos, ourTitle, { it.entry })

    /** The host and path of a repository URL, for repositories without a name. */
    fun repoLabel(url: String): String {
        val parsed = url.toHttpUrlOrNull() ?: return url
        return parsed.host + parsed.encodedPath.substringBeforeLast('/').takeIf { it.length > 1 }.orEmpty()
    }
}

/** The Sources segment of Extensions & Add-ons: Updates, Installed, and Available by language. */
data class MediaExtensionSections(
    val updates: List<MediaRepoEntry>,
    val installed: List<MediaRepoEntry>,
    val available: List<Pair<String, List<MediaRepoEntry>>>,
) {
    val isEmpty: Boolean get() = updates.isEmpty() && installed.isEmpty() && available.isEmpty()

    companion object {

        fun build(
            available: List<MediaRepoEntry>,
            installed: Map<Long, MediaRepoEntry>,
            query: String = "",
        ): MediaExtensionSections {
            val newest = available.groupBy { it.sourceId }.mapValues { (_, entries) ->
                entries.reduce { a, b -> if (b.isNewerThan(a)) b else a }
            }
            val matches: (MediaRepoEntry) -> Boolean = { query.isBlank() || it.name.contains(query.trim(), true) }
            val updates = installed.values.mapNotNull { current ->
                newest[current.sourceId]?.takeIf { it.isNewerThan(current) }
            }.filter(matches).sortedBy { it.name.lowercase() }
            val updating = updates.map { it.sourceId }.toSet()
            val installedList = installed.values.filter { it.sourceId !in updating }.filter(matches)
                .sortedBy { it.name.lowercase() }
            val notInstalled = newest.values.filter { it.sourceId !in installed }.filter(matches)
            val byLanguage = notInstalled.groupBy { it.lang.lowercase().ifBlank { "all" } }
                .toList()
                .sortedWith(compareBy({ it.first != "all" && it.first != "multi" }, { it.first }))
                .map { (lang, entries) -> lang to entries.sortedBy { it.name.lowercase() } }
            return MediaExtensionSections(updates, installedList, byLanguage)
        }
    }
}

/** Turns what the user typed into a repository URL. */
object MediaRepoInput {

    sealed interface Result {
        data class Valid(val url: String) : Result
        data object Invalid : Result
        data object Duplicate : Result
    }

    fun check(raw: String, existing: List<String>): Result {
        val url = normalize(raw) ?: return Result.Invalid
        return if (existing.any { it.trimEnd('/') == url.trimEnd('/') }) Result.Duplicate else Result.Valid(url)
    }

    /** Adds `https://` when missing and turns a GitHub file page into its raw URL. */
    fun normalize(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return null
        val withScheme = if ("://" in trimmed) trimmed else "https://$trimmed"
        val url = withScheme.toHttpUrlOrNull() ?: return null
        if (url.host.isBlank() || '.' !in url.host) return null
        val segments = url.pathSegments
        if (url.host == "github.com" && segments.size >= 5 && segments[2] == "blob") {
            val path = (listOf(segments[0], segments[1], segments[3]) + segments.drop(4)).joinToString("/")
            return "https://raw.githubusercontent.com/$path"
        }
        return url.toString()
    }
}
