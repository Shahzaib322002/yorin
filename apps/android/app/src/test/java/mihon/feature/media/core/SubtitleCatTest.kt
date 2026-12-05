package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Test

class SubtitleCatTest {

    private val searchPage = """
        <html><body>
        <table class="table sub-table">
          <thead><tr><th colspan="2"><h2 class="sec-title">2 subtitles found</h2></th></tr></thead>
          <tbody>
            <tr>
              <td><a href="subs/1655/Show.S01E02.1080p.html">Show.S01E02.1080p</a> (translated from English)</td>
              <td class="sub-table__stars">&nbsp;</td>
              <td class="sub-table__metric"><span class="sub-table__metric-label">Size</span><span class="sub-table__metric-value">132 KB</span></td>
              <td class="sub-table__metric"><span class="sub-table__metric-label">Downloads</span><span class="sub-table__metric-value">22<span class="sub-table__metric-unit"> downloads</span></span></td>
              <td class="sub-table__metric"><span class="sub-table__metric-label">Languages</span><span class="sub-table__metric-value">7<span class="sub-table__metric-unit"> languages</span></span></td>
            </tr>
            <tr>
              <td><a href="subs/806/Show%20S01E02%20-%20Pilot.html">Show S01E02 - Pilot</a> (translated from Croatian)</td>
              <td class="sub-table__metric"><span class="sub-table__metric-value">90 KB</span></td>
            </tr>
            <tr><td>No link here</td></tr>
          </tbody>
        </table>
        </body></html>
    """.trimIndent()

    private val releasePage = """
        <div class="row">
          <div class="col-md-6"><div class="sub-single">
            <span><img src="/assets/flags/za.png" alt="af" class="flag"></span>
            <span>Afrikaans</span>
            <span><button id="af" onclick="translate_from_server_folder('af', 'x-orig.srt', '/subs/1655/')" class="yellow-link">Translate</button></span>
          </div></div>
          <div class="col-md-6"><div class="sub-single">
            <span><img src="/assets/flags/ae.png" alt="ar" class="flag"></span>
            <span>Arabic</span>
            <span><a id="download_ar" onclick="log_download(1);" href="/subs/1658/Show.S01E02-ar.srt" class="green-link">Download</a></span>
          </div></div>
          <div class="col-md-6"><div class="sub-single">
            <span><img src="/assets/flags/br.png" alt="pt-BR" class="flag"></span>
            <span>Portuguese (Brazil)</span>
            <span><a id="download_pt-BR" href="/subs/1658/Show.S01E02-pt-BR.srt" class="green-link">Download</a></span>
          </div></div>
          <div class="col-md-6"><div class="sub-single">
            <span><img src="/assets/flags/gb.png" alt="en" class="flag"></span>
            <span>English</span>
            <span><a id="download_en" href="/subs/1655/Show.S01E02-en.srt" class="green-link">Download</a></span>
          </div></div>
        </div>
    """.trimIndent()

    @Test
    fun `search rows become releases with absolute links, size, language count and source language`() {
        SubtitleCat.parseSearch(searchPage) shouldBe listOf(
            SubtitleCat.Release(
                "Show.S01E02.1080p",
                "https://www.subtitlecat.com/subs/1655/Show.S01E02.1080p.html",
                "132 KB",
                7,
                "English",
            ),
            SubtitleCat.Release(
                "Show S01E02 - Pilot",
                "https://www.subtitlecat.com/subs/806/Show%20S01E02%20-%20Pilot.html",
                "90 KB",
                null,
                "Croatian",
            ),
        )
    }

    @Test
    fun `a release lists only languages it can download, not the ones it would translate`() {
        SubtitleCat.parseRelease(releasePage) shouldBe listOf(
            SubtitleCat.Language("ar", "Arabic", "https://www.subtitlecat.com/subs/1658/Show.S01E02-ar.srt"),
            SubtitleCat.Language(
                "pt-BR",
                "Portuguese (Brazil)",
                "https://www.subtitlecat.com/subs/1658/Show.S01E02-pt-BR.srt",
            ),
            SubtitleCat.Language("en", "English", "https://www.subtitlecat.com/subs/1655/Show.S01E02-en.srt"),
        )
    }

    @Test
    fun `garbage pages give nothing`() {
        SubtitleCat.parseSearch("<html>Rate limited</html>") shouldBe emptyList()
        SubtitleCat.parseRelease("") shouldBe emptyList()
    }

    @Test
    fun `languages filter by the subtitle languages, regions included`() {
        val all = SubtitleCat.parseRelease(releasePage)
        SubtitleCat.filter(all, listOf("pt", "en")).map { it.lang } shouldBe listOf("pt-BR", "en")
        SubtitleCat.filter(all, emptyList()) shouldBe all
    }

    @Test
    fun `queries and urls`() {
        SubtitleCat.query("Breaking Bad", 1, 2) shouldBe "Breaking Bad S01E02"
        SubtitleCat.query("Inception", null, null) shouldBe "Inception"
        SubtitleCat.searchUrl("Breaking Bad S01E02") shouldBe
            "https://www.subtitlecat.com/index.php?search=Breaking%20Bad%20S01E02"
    }

    @Test
    fun `searches and releases are cached, one request each`(): Unit = runBlocking {
        val requested = mutableListOf<String>()
        val http = MediaHttp { url, headers ->
            requested += url
            headers["User-Agent"] shouldBe "Yorin/test"
            MediaHttpResponse(200, if ("search=" in url) searchPage else releasePage)
        }
        var now = 0L
        val cat = SubtitleCat(http, "Yorin/test") { now }
        cat.search("Show S01E02").size shouldBe 2
        cat.search(" show s01e02 ").size shouldBe 2
        val release = cat.search("Show S01E02").first()
        cat.languages(release).size shouldBe 3
        cat.languages(release).size shouldBe 3
        requested.size shouldBe 2
        now += SubtitleCat.CACHE_MS
        cat.search("Show S01E02")
        requested.size shouldBe 3
    }

    @Test
    fun `failures are empty and not cached`(): Unit = runBlocking {
        var calls = 0
        val cat = SubtitleCat({ _, _ -> MediaHttpResponse(503, "").also { calls++ } }, "Yorin/test")
        cat.search("Show") shouldBe emptyList()
        cat.search("Show") shouldBe emptyList()
        calls shouldBe 2
    }
}
