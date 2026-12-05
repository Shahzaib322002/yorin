package mihon.feature.media.aniyomi

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * A GitHub repository page pasted as a repository: extension repositories publish their index on a branch, `repo`
 * by convention, so `github.com/<owner>/<name>` means that branch's `index.min.json` and
 * `github.com/<owner>/<name>/tree/<branch>` that branch's.
 */
object GitHubRepoLinks {

    fun indexUrl(url: String): String? {
        val parsed = url.toHttpUrlOrNull() ?: return null
        if (parsed.host != "github.com" && parsed.host != "www.github.com") return null
        val segments = parsed.pathSegments.filter(String::isNotEmpty)
        val branch = when {
            segments.size == 2 -> DEFAULT_BRANCH
            segments.size >= 4 && segments[2] == "tree" -> segments.drop(3).joinToString("/")
            else -> return null
        }
        val name = segments[1].removeSuffix(".git")
        return "https://raw.githubusercontent.com/${segments[0]}/$name/$branch/index.min.json"
    }

    private const val DEFAULT_BRANCH = "repo"
}
