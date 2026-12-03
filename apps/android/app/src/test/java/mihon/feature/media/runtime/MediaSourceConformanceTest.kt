package mihon.feature.media.runtime

import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mihon.feature.media.core.StreamContainer
import org.junit.jupiter.api.DynamicContainer.dynamicContainer
import org.junit.jupiter.api.DynamicNode
import org.junit.jupiter.api.DynamicTest.dynamicTest
import org.junit.jupiter.api.TestFactory
import org.junit.jupiter.api.fail
import java.io.File

/**
 * Runs the `media` cases of a synthetic, hand-written test source (`resources/mediasources/en.testmedia`, against
 * `*.media.example.test`, no real site) through the real host: QuickJS, the bundled prelude and the Kotlin bridge.
 */
class MediaSourceConformanceTest {

    private val index = Json.parseToJsonElement(File(MediaTestSupport.root, "media.json").readText()).jsonArray

    @TestFactory
    fun sources(): List<DynamicNode> = listOf("en.testmedia").map { pkg ->
        val dir = File(MediaTestSupport.root, pkg)
        val spec = Json.parseToJsonElement(File(dir, "tests.json").readText()).jsonObject
        val entry = index.first { it.jsonObject["pkg"]?.jsonPrimitive?.content == pkg }.jsonObject
        val cases = spec["media"]!!.jsonArray.map { it.jsonObject }
        dynamicContainer(
            pkg,
            listOf(dynamicTest("script matches media.json's sha256") { checkSha(dir, entry) }) +
                cases.map { case -> dynamicTest(case["name"]!!.jsonPrimitive.content) { run(dir, spec, entry, case) } },
        )
    }

    private fun checkSha(dir: File, entry: JsonObject) {
        MediaPrelude.sha256(File(dir, "source.js").readBytes()) shouldBe entry["sha256"]!!.jsonPrimitive.content
    }

    private fun run(dir: File, spec: JsonObject, entry: JsonObject, case: JsonObject) {
        val requested = mutableListOf<String>()
        val client = MediaTestSupport.client(
            MediaTestSupport.fixtureInterceptor(MediaTestSupport.routes(spec), dir, requested),
        )
        val key = entry["id"]!!.jsonPrimitive.content
        val settings = InMemoryMediaSettingsStore()
        (case["settings"] as? JsonObject)?.forEach { (k, v) -> settings.set(k, v, secret = false) }
        val host = runBlocking {
            MediaSourceHost.load(
                MediaTestSupport.prelude,
                File(dir, "source.js").readText(),
                key,
                mediaSourceId("test", key),
                settings,
                MediaTestSupport.environment(client),
            )
        }
        try {
            host.description.format shouldBe "sdk"
            val call = case["call"]!!.jsonPrimitive.content
            val expect = case["expect"]?.jsonObject ?: JsonObject(emptyMap())
            val args = MediaTestSupport.args(call, (case["args"] as? JsonArray).orEmpty())
            val result = try {
                runBlocking { host.invoke(call, args) }
            } catch (e: MediaSourceException) {
                val wanted = expect["error"]?.jsonPrimitive?.content
                if (wanted != null &&
                    Regex(wanted, RegexOption.IGNORE_CASE).containsMatchIn(e.message.orEmpty())
                ) {
                    return
                }
                fail("$call failed: ${e.message}\nRequests made: $requested", e)
            }
            if (expect["error"] != null) fail("expected an error matching ${expect["error"]}, got a result")
            val failures = MediaTestSupport.check(call, result, expect)
            if (failures.isNotEmpty()) fail(failures.joinToString("\n") + "\nRequests made: $requested")
            if (call == "getVideoSources") {
                val streams = mediaStreams(result)
                streams.size shouldBe (result as JsonArray).size
                streams.forEach { stream ->
                    stream.headers.keys.any { it.equals("Referer", ignoreCase = true) } shouldBe true
                }
                streams.any { it.container == StreamContainer.HLS } shouldBe true
            }
        } finally {
            host.close()
        }
    }
}
