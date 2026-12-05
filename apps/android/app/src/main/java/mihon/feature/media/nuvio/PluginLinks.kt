package mihon.feature.media.nuvio

import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** A link Yorin understands but that leads to no repository (docs/NUVIO_PLUGINS.md, "Repositories"). */
class PluginLinkException(val reason: Reason, val where: String) : NuvioManifestException(reason.name) {
    enum class Reason {
        /** A GitHub repository page whose default branch has no repo.json, manifest.json or mega_repo.json. */
        NO_REPO_FILE,

        /** A bundle (`{"repos": [...]}`) none of whose repositories could be read. */
        EMPTY_BUNDLE,
    }
}

/**
 * What a pasted plugin link stands for, besides a repository file: a GitHub repository page
 * (`https://github.com/<owner>/<repo>`, its repo file on the default branch) and a bundle that lists repositories
 * (`{"repos": ["…/repo.json", …]}`, such as SkyStream's `mega_repo.json`).
 */
object PluginLinks {

    /** The files tried in a GitHub repository, in order. */
    val REPO_FILES = listOf("repo.json", "manifest.json", "mega_repo.json")

    sealed interface Resolved {
        /** One repository; [body] is already fetched. */
        data class Single(val url: String, val body: String) : Resolved

        /** A bundle: every repository it lists. */
        data class Bundle(val urls: List<String>) : Resolved
    }

    /**
     * `github.com/<owner>/<repo>` (also `/tree/<ref>`) → the raw URLs of its repo files on that ref (`HEAD`, the
     * default branch, without one); null for any other link.
     */
    fun githubCandidates(link: String): List<String>? {
        val trimmed = link.trim()
        val url = (if ("://" in trimmed) trimmed else "https://$trimmed").toHttpUrlOrNull() ?: return null
        if (url.host != "github.com" && url.host != "www.github.com") return null
        val parts = url.pathSegments.filter(String::isNotEmpty)
        val ref = when {
            parts.size == 2 -> "HEAD"
            parts.size >= 4 && parts[2] == "tree" -> parts.drop(3).joinToString("/")
            else -> return null
        }
        val repo = parts[1].removeSuffix(".git")
        return REPO_FILES.map { "https://raw.githubusercontent.com/${parts[0]}/$repo/$ref/$it" }
    }

    /** The repository links a bundle lists (strings, or objects with a `url`); null when [body] is no bundle. */
    fun bundle(body: String): List<String>? {
        val root = runCatching { Json.parseToJsonElement(body) }.getOrNull() as? JsonObject ?: return null
        if ("scrapers" in root || "pluginLists" in root) return null
        val repos = root["repos"] as? JsonArray ?: return null
        return repos.mapNotNull { item ->
            when (item) {
                is JsonPrimitive -> item.contentOrNull
                is JsonObject -> item["url"]?.jsonPrimitive?.contentOrNull
                else -> null
            }?.trim()?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
        }.distinct()
    }

    /**
     * Fetches what [link] stands for. A GitHub repository page tries [REPO_FILES] in order (the first that answers
     * JSON wins); [fallback] turns any other link into the repository URL to fetch.
     */
    suspend fun resolve(link: String, fallback: (String) -> String, fetch: suspend (String) -> String): Resolved {
        val candidates = githubCandidates(link)
        val (url, body) = if (candidates == null) {
            val url = fallback(link)
            url to fetch(url)
        } else {
            candidates.firstNotNullOfOrNull { candidate ->
                try {
                    fetch(candidate).takeIf { runCatching { Json.parseToJsonElement(it) }.isSuccess }
                        ?.let { candidate to it }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    null
                }
            } ?: throw PluginLinkException(
                PluginLinkException.Reason.NO_REPO_FILE,
                candidates.first().substringAfter("githubusercontent.com/").substringBeforeLast('/')
                    .substringBeforeLast('/'),
            )
        }
        return bundle(body)?.let(Resolved::Bundle) ?: Resolved.Single(url, body)
    }
}
