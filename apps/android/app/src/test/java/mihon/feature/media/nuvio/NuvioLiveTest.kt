package mihon.feature.media.nuvio

import io.kotest.matchers.ints.shouldBeGreaterThan
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import mihon.feature.media.runtime.MediaTestSupport
import okhttp3.OkHttpClient
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable
import java.io.File

/**
 * Real plugin repositories over the network through the real runtime: every provider must load (the prelude,
 * crypto-js and the provider evaluate) and some must answer. Off by default; run with
 * `YORIN_NETWORK_TESTS=1 ./gradlew :app:testDebugUnitTest --tests '*NuvioLiveTest*'`.
 */
@EnabledIfEnvironmentVariable(named = "YORIN_NETWORK_TESTS", matches = "1")
class NuvioLiveTest {

    private val client = OkHttpClient()

    private val environment = MediaTestSupport.quickJsReady.let {
        NuvioEnvironment(
            client = client,
            prelude = { File("src/main/assets/nuvio/prelude.js").readText() },
            cryptoJs = { File("src/main/assets/nuvio/crypto-js.js").readText() },
            skyStream = { File("src/main/assets/nuvio/skystream.js").readText() },
            log = { id, level, message -> println("[$level] ${id.substringAfter('#')}: ${message.take(200)}") },
        )
    }

    private fun get(url: String): String =
        client.newCall(okhttp3.Request.Builder().url(url).build()).execute().use { it.body.string() }

    @Test
    fun `the owner's Nuvio providers load and answer`(): Unit = runBlocking {
        val manifestUrl = NuvioManifest.manifestUrl(MANIFEST)
        val manifest = NuvioManifest.parse(get(manifestUrl))
        val wanted = setOf("vixsrc", "vidlink", "4khdhub", "moviesmod", "showbox", "vidnest")
        val providers = manifest.providers.filter { it.id in wanted }.map { entry ->
            val code = get(NuvioManifest.providerUrl(manifestUrl, entry.filename)!!)
            NuvioProvider.from("$manifestUrl#${entry.id}", entry, code, environment) to NuvioGlobals()
        }
        // Fight Club (550).
        val outcomes = NuvioRuntime.runAll(environment, providers, NuvioRequest("550", NuvioMediaType.MOVIE))
        var answered = 0
        outcomes.forEach { outcome ->
            val result = outcome.result
            println(
                "[live] ${outcome.providerId.substringAfter('#')}: " +
                    result.fold({ "${it.size} streams" }, { "${it::class.simpleName}: ${it.message}" }),
            )
            if (result.isSuccess) answered++
            check(result.exceptionOrNull() !is NuvioError.Load) { "${outcome.providerId}: ${result.exceptionOrNull()}" }
        }
        answered shouldBeGreaterThan 0
    }

    private fun bytes(url: String): ByteArray =
        client.newCall(okhttp3.Request.Builder().url(url).build()).execute().use { it.body.bytes() }

    private fun fetch(url: String): String =
        client.newCall(okhttp3.Request.Builder().url(url).build()).execute().use {
            if (!it.isSuccessful) throw java.io.IOException("HTTP ${it.code}")
            it.body.string()
        }

    /** Every repository behind [link] (a GitHub page or a bundle), read as the app reads them. */
    private suspend fun repositories(link: String): List<PluginRepository> =
        when (val resolved = PluginLinks.resolve(link, NuvioManifest::manifestUrl, ::fetch)) {
            is PluginLinks.Resolved.Single -> listOf(SkyStream.readRepository(resolved.url, resolved.body, ::fetch))
            is PluginLinks.Resolved.Bundle -> resolved.urls.mapNotNull { url ->
                runCatching { SkyStream.loadRepository(url, ::fetch) }
                    .onFailure { println("[live] bundle entry $url: ${it.message}") }
                    .getOrNull()
            }
        }

    private suspend fun runSkyStream(repo: PluginRepository, limit: Int): List<NuvioOutcome> {
        val providers = repo.manifest.providers.filter { it.skystream != null && it.supports(NuvioMediaType.MOVIE) }
            .take(limit)
            .map { entry ->
                val code = SkyStream.pluginJs(bytes(NuvioManifest.providerUrl(repo.url, entry.filename)!!))
                NuvioProvider.from("${repo.url}#${entry.id}", entry, code, environment) to
                    NuvioGlobals(
                        title = NuvioTitleHint("Fight Club", year = 1999, tmdbId = "550", imdbId = "tt0137523"),
                    )
            }
        return NuvioRuntime.runAll(environment, providers, NuvioRequest("550", NuvioMediaType.MOVIE))
    }

    @Test
    fun `a GitHub repository page and a bundle of SkyStream repositories load and run`(): Unit = runBlocking {
        val page = repositories("https://github.com/arranoust/MiraiExt-SkyStream")
        page.size shouldBe 1
        val bundle = repositories(BUNDLE)
        println("[live] bundle: ${bundle.size} repositories, ${bundle.sumOf { it.manifest.providers.size }} plugins")
        bundle.size shouldBeGreaterThan 1
        (page + bundle.take(2)).forEach { repo ->
            runSkyStream(repo, limit = 3).forEach { outcome ->
                val result = outcome.result
                println(
                    "[live] ${outcome.providerId.substringAfter('#')}: " +
                        result.fold({ "${it.size} streams" }, { "${it::class.simpleName}: ${it.message}" }),
                )
                check(result.exceptionOrNull() !is NuvioError.Load) {
                    "${outcome.providerId}: ${result.exceptionOrNull()}"
                }
            }
        }
    }

    private companion object {
        const val BUNDLE = "https://raw.githubusercontent.com/akashdh11/sky-universe/refs/heads/main/mega_repo.json"
        const val MANIFEST = "https://raw.githubusercontent.com/yoruix/nuvio-providers/refs/heads/main/manifest.json"
    }
}
