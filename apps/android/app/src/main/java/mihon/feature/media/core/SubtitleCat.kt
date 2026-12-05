package mihon.feature.media.core

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.jsoup.Jsoup
import java.net.URLEncoder

/**
 * subtitlecat.com: a search page lists releases ("Inception.2010.1080p.BrRip.x264"), each release page lists its
 * languages with a download link to a plain .srt (languages it would only machine-translate on demand are skipped).
 * It has no API, so this reads its HTML: one request at a time, results cached for [CACHE_MS], and a release page
 * is fetched only when the user picks that release.
 */
class SubtitleCat(
    private val http: MediaHttp,
    private val userAgent: String,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    /** One release on the search page: [languages] is how many it has (downloadable or translatable). */
    data class Release(val title: String, val url: String, val size: String?, val languages: Int?, val from: String?)

    /** A downloadable language of a release. [lang] is the site's code (`en`, `pt-BR`, `zh-CN`). */
    data class Language(val lang: String, val name: String, val url: String)

    private val lock = Mutex()
    private val searches = mutableMapOf<String, Pair<Long, List<Release>>>()
    private val releases = mutableMapOf<String, Pair<Long, List<Language>>>()

    /** Releases for [query]; empty on any failure. */
    suspend fun search(query: String): List<Release> = lock.withLock {
        val key = query.trim().lowercase()
        if (key.isEmpty()) return emptyList()
        searches[key]?.takeIf { clock() - it.first < CACHE_MS }?.let { return it.second }
        val body = fetch(searchUrl(query)) ?: return emptyList()
        parseSearch(body).also { searches[key] = clock() to it }
    }

    /** The downloadable languages of [release]; empty on any failure. */
    suspend fun languages(release: Release): List<Language> = lock.withLock {
        releases[release.url]?.takeIf { clock() - it.first < CACHE_MS }?.let { return it.second }
        val body = fetch(release.url) ?: return emptyList()
        parseRelease(body).also { releases[release.url] = clock() to it }
    }

    private suspend fun fetch(url: String): String? = try {
        val response = http.get(url, mapOf("User-Agent" to userAgent, "Accept" to "text/html"))
        response.body.takeIf { response.status == 200 }
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    companion object {
        const val BASE_URL = "https://www.subtitlecat.com/"
        const val CACHE_MS = 30 * 60 * 1000L

        fun searchUrl(query: String): String =
            "${BASE_URL}index.php?search=${URLEncoder.encode(query.trim(), "UTF-8").replace("+", "%20")}"

        /** "Show S01E02" for an episode, the title alone for a movie. */
        fun query(title: String, season: Int?, episode: Int?): String =
            if (season != null && episode != null) "$title S%02dE%02d".format(season, episode) else title

        fun parseSearch(html: String): List<Release> {
            val document = Jsoup.parse(html, BASE_URL)
            return document.select("table.sub-table tbody tr").mapNotNull { row ->
                val link = row.selectFirst("td a[href]") ?: return@mapNotNull null
                val url = link.absUrl("href").ifEmpty { return@mapNotNull null }
                val metrics = row.select("td.sub-table__metric .sub-table__metric-value").map { cell ->
                    cell.ownText().trim()
                }
                val from = FROM.find(link.parent()?.ownText().orEmpty())?.groupValues?.get(1)
                Release(
                    title = link.text().trim(),
                    url = url,
                    size = metrics.getOrNull(0)?.ifEmpty { null },
                    languages = metrics.getOrNull(2)?.toIntOrNull(),
                    from = from,
                )
            }.distinctBy { it.url }
        }

        fun parseRelease(html: String): List<Language> {
            val document = Jsoup.parse(html, BASE_URL)
            return document.select("div.sub-single").mapNotNull { block ->
                val link = block.selectFirst("a[id^=download_][href]") ?: return@mapNotNull null
                val url = link.absUrl("href").ifEmpty { return@mapNotNull null }
                val lang = link.id().removePrefix("download_").ifEmpty {
                    block.selectFirst("img.flag")?.attr("alt").orEmpty()
                }
                val name = block.select("> span").map { it.ownText().trim() }.firstOrNull { it.isNotEmpty() }
                Language(lang, name ?: MediaLanguage.displayName(lang), url)
            }.distinctBy { it.url }
        }

        /** Languages whose code matches one of [wanted] (`pt-BR` matches `pt`), or all when [wanted] is empty. */
        fun filter(languages: List<Language>, wanted: List<String>): List<Language> {
            if (wanted.isEmpty()) return languages
            return languages.filter { language -> wanted.any { OnlineSubtitleFilter.matches(language.lang, it) } }
        }

        private val FROM = Regex("""translated from ([^)]+)\)""")
    }
}
