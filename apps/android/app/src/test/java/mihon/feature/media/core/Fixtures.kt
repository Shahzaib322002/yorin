package mihon.feature.media.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import java.io.File

/** The shared fixtures in `docs/media-fixtures`, the same files the iOS tests read. */
object Fixtures {
    private val root: File by lazy {
        generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }
            .map { File(it, "docs/media-fixtures") }
            .first { it.isDirectory }
    }

    fun bytes(path: String): ByteArray = File(root, path).readBytes()

    fun text(path: String): String = bytes(path).decodeToString()

    fun json(path: String): JsonObject = Json.parseToJsonElement(text(path)).jsonObject
}

internal fun JsonElement?.primitive(): JsonPrimitive? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }

internal fun JsonElement?.long(): Long? = primitive()?.longOrNull

internal fun JsonElement?.int(): Int? = primitive()?.intOrNull

internal fun JsonElement?.double(): Double? = primitive()?.doubleOrNull

internal fun JsonElement?.string(): String? = primitive()?.contentOrNull

internal fun JsonElement?.bool(): Boolean = primitive()?.booleanOrNull ?: false

internal fun JsonElement?.obj(): JsonObject? = this as? JsonObject

internal fun JsonElement?.list(): List<JsonElement> = (this as? JsonArray).orEmpty()

internal fun JsonElement?.objects(): List<JsonObject> = list().mapNotNull { it as? JsonObject }

/** Records requests and answers from a fixed table; unknown URLs throw. */
class StubMediaHttp(private val responses: Map<String, MediaHttpResponse>) : MediaHttp {
    val requests = mutableListOf<String>()

    override suspend fun get(url: String, headers: Map<String, String>): MediaHttpResponse {
        requests += url
        return responses[url] ?: throw java.io.IOException("no stub for $url")
    }
}
