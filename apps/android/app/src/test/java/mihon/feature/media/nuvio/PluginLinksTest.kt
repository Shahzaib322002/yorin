package mihon.feature.media.nuvio

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Test
import java.io.IOException

class PluginLinksTest {

    @Test
    fun `a GitHub repository page tries its repo files on the default branch`() {
        PluginLinks.githubCandidates("https://github.com/arranoust/MiraiExt-SkyStream") shouldBe listOf(
            "https://raw.githubusercontent.com/arranoust/MiraiExt-SkyStream/HEAD/repo.json",
            "https://raw.githubusercontent.com/arranoust/MiraiExt-SkyStream/HEAD/manifest.json",
            "https://raw.githubusercontent.com/arranoust/MiraiExt-SkyStream/HEAD/mega_repo.json",
        )
        PluginLinks.githubCandidates("github.com/a/b.git/")!!.first() shouldBe
            "https://raw.githubusercontent.com/a/b/HEAD/repo.json"
        PluginLinks.githubCandidates("https://github.com/a/b/tree/dev")!!.first() shouldBe
            "https://raw.githubusercontent.com/a/b/dev/repo.json"
        PluginLinks.githubCandidates("https://github.com/a/b/blob/main/repo.json") shouldBe null
        PluginLinks.githubCandidates("https://example.com/a/b") shouldBe null
    }

    @Test
    fun `a bundle lists repositories, a repository is no bundle`() {
        PluginLinks.bundle(
            """{"name":"U","repos":["https://x.test/repo.json",{"url":"https://y.test/r.json"},"ftp://z"]}""",
        ) shouldBe
            listOf("https://x.test/repo.json", "https://y.test/r.json")
        PluginLinks.bundle("""{"name":"R","pluginLists":["https://x.test/p.json"],"repos":[]}""") shouldBe null
        PluginLinks.bundle("""{"scrapers":[]}""") shouldBe null
        PluginLinks.bundle("not json") shouldBe null
    }

    @Test
    fun `resolve picks the first repo file that answers JSON`(): Unit = runBlocking {
        val bodies = mapOf(
            "https://raw.githubusercontent.com/a/b/HEAD/manifest.json" to """{"repos":["https://x.test/repo.json"]}""",
        )
        val fetch: suspend (String) -> String = { bodies[it] ?: throw IOException("HTTP 404") }
        PluginLinks.resolve("https://github.com/a/b", { it }, fetch) shouldBe
            PluginLinks.Resolved.Bundle(listOf("https://x.test/repo.json"))
        val error = shouldThrow<PluginLinkException> { PluginLinks.resolve("https://github.com/a/c", { it }, fetch) }
        error.reason shouldBe PluginLinkException.Reason.NO_REPO_FILE
        error.where shouldBe "a/c"
        PluginLinks.resolve("https://x.test/manifest.json", { it }) { """{"scrapers":[]}""" } shouldBe
            PluginLinks.Resolved.Single("https://x.test/manifest.json", """{"scrapers":[]}""")
    }
}
