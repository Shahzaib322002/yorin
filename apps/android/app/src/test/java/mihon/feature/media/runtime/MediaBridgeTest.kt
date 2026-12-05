package mihon.feature.media.runtime

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldStartWith
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.jupiter.api.Test
import java.io.IOException
import java.net.InetAddress
import java.util.Base64

class MediaBridgeTest {

    // AES (NIST SP 800-38A F.2.1, F.5.1, F.1.1 and F.2.5)

    private fun aes(mode: String, key: String, iv: String, data: String, padding: String = "none"): String {
        val request = buildJsonObject {
            put("op", "decrypt")
            put("mode", mode)
            put("keyHex", key)
            put("ivHex", iv)
            put("dataB64", b64(data))
            put("padding", padding)
        }.toString()
        val reply = mediaJson.parseToJsonElement(MediaAes.handle(request)).jsonObject
        reply["error"]?.let { return "error: ${it.jsonPrimitive.content}" }
        return Base64.getDecoder().decode(reply["dataB64"]!!.jsonPrimitive.content).joinToString("") {
            "%02x".format(it)
        }
    }

    private fun b64(hex: String) =
        Base64.getEncoder().encodeToString(
            ByteArray(hex.length / 2) {
                hex.substring(it * 2, it * 2 + 2).toInt(16).toByte()
            },
        )

    private val key128 = "2b7e151628aed2a6abf7158809cf4f3c"
    private val plain = "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51"

    @Test
    fun `AES-128 CBC`() {
        aes(
            "cbc",
            key128,
            "000102030405060708090a0b0c0d0e0f",
            "7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2",
        ) shouldBe
            plain
    }

    @Test
    fun `AES-128 CTR with a 128-bit counter`() {
        aes(
            "ctr",
            key128,
            "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff",
            "874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff",
        ) shouldBe
            plain
    }

    @Test
    fun `AES-128 ECB`() {
        aes("ecb", key128, "", "3ad77bb40d7a3660a89ecaf32466ef97f5d3d58503b9699de785895a96fdbaaf") shouldBe plain
    }

    @Test
    fun `AES-256 CBC`() {
        val key = "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4"
        aes(
            "cbc",
            key,
            "000102030405060708090a0b0c0d0e0f",
            "f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d",
        ) shouldBe
            plain
    }

    @Test
    fun `PKCS7 padding is removed and checked`() {
        // "abc" + 13 bytes of 0x0d, ECB under key128, computed with javax.crypto
        val cipher = javax.crypto.Cipher.getInstance("AES/ECB/PKCS5Padding")
        cipher.init(
            javax.crypto.Cipher.ENCRYPT_MODE,
            javax.crypto.spec.SecretKeySpec(
                b64(key128).let {
                    Base64.getDecoder().decode(it)
                },
                "AES",
            ),
        )
        val encrypted = cipher.doFinal("abc".toByteArray()).joinToString("") { "%02x".format(it) }
        aes("ecb", key128, "", encrypted, padding = "pkcs7") shouldBe "616263"
        // The same block read with the wrong key has no valid padding
        aes("ecb", "000102030405060708090a0b0c0d0e0f", "", encrypted, padding = "pkcs7") shouldBe "error: bad padding"
    }

    @Test
    fun `AES errors are replies, not exceptions`() {
        aes("cbc", "0011", "000102030405060708090a0b0c0d0e0f", "00").shouldStartWith("error: bad key length")
        aes(
            "cbc",
            key128,
            "000102030405060708090a0b0c0d0e0f",
            "0011",
        ).shouldStartWith("error: data is not a multiple of 16")
        aes("gcm", key128, "000102030405060708090a0b0c0d0e0f", "00").shouldStartWith("error: unsupported mode")
    }

    // Network guard

    @Test
    fun `refuses local names and non-public literals`() {
        listOf(
            "http://localhost/",
            "http://printer.local/",
            "http://router.lan/",
            "http://127.0.0.1/",
            "http://10.1.2.3/",
            "http://172.16.0.1/",
            "http://192.168.1.1/",
            "http://169.254.169.254/latest",
            "http://100.64.0.1/",
            "http://0.0.0.0/",
            "http://[::1]/",
            "http://[fe80::1]/",
            "http://[fd00::1]/",
            "http://[::ffff:192.168.1.1]/",
        ).forEach { url ->
            shouldThrow<MediaBlockedAddressException> { MediaNetworkGuard.check(url.toHttpUrl()) }
        }
        MediaNetworkGuard.check("https://media.example.test/".toHttpUrl())
        MediaNetworkGuard.check("https://93.184.216.34/".toHttpUrl())
    }

    @Test
    fun `refuses public names that resolve to private addresses`() {
        val dns = MediaNetworkGuard.dns { host ->
            when (host) {
                "rebind.test" -> listOf(InetAddress.getByName("192.168.0.10"))
                else -> listOf(InetAddress.getByName("93.184.216.34"))
            }
        }
        shouldThrow<MediaBlockedAddressException> { dns.lookup("rebind.test") }
        dns.lookup("public.test").single().hostAddress shouldBe "93.184.216.34"
    }

    // HTTP

    private fun bridge(maxBody: Long = MediaBridgeHttp.MAX_BODY_BYTES, handler: (okhttp3.Request) -> Response.Builder) =
        MediaBridgeHttp(
            OkHttpClient.Builder()
                .dns(Dns { listOf(InetAddress.getByName("93.184.216.34")) })
                .addInterceptor(
                    Interceptor { chain ->
                        handler(chain.request()).request(chain.request()).protocol(Protocol.HTTP_1_1).build()
                    },
                )
                .build(),
            maxBody,
        )

    private fun ok(body: String = "ok") = Response.Builder().code(200).message("OK").body(body.toResponseBody(null))

    @Test
    fun `follows redirects and reports the final URL`() {
        val http = bridge { request ->
            if (request.url.encodedPath == "/start") {
                Response.Builder().code(302).message("Found").header("Location", "/end").body("".toResponseBody(null))
            } else {
                ok(request.method)
            }
        }
        val response =
            runBlocking { http.send(MediaBridgeRequest(url = "https://site.test/start", method = "POST", body = "x")) }
        response.url shouldBe "https://site.test/end"
        response.body shouldBe "GET"
        val manual =
            runBlocking { http.send(MediaBridgeRequest(url = "https://site.test/start", followRedirects = false)) }
        manual.status shouldBe 302
        manual.headers["location"] shouldBe "/end"
    }

    @Test
    fun `leaves Accept-Encoding to OkHttp so compressed bodies are decoded`() {
        val http = bridge { request -> ok(request.header("Accept-Encoding") ?: "none") }
        val response = runBlocking {
            http.send(
                MediaBridgeRequest(url = "https://site.test/", headers = mapOf("Accept-Encoding" to "gzip, deflate")),
            )
        }
        response.body shouldBe "none"
    }

    @Test
    fun `refuses a redirect into the local network`() {
        val http = bridge {
            Response.Builder().code(302).message("Found")
                .header("Location", "http://192.168.1.1/admin")
                .body("".toResponseBody(null))
        }
        val error =
            shouldThrow<IOException> { runBlocking { http.send(MediaBridgeRequest(url = "https://site.test/")) } }
        error.message!! shouldContain "refused address 192.168.1.1"
    }

    @Test
    fun `times out with the bridge's message`() {
        val http = bridge {
            Thread.sleep(2_000)
            ok()
        }
        val error =
            shouldThrow<IOException> {
                runBlocking { http.send(MediaBridgeRequest(url = "https://site.test/", timeoutMs = 200)) }
            }
        error.message shouldBe "timeout after 200 ms"
    }

    @Test
    fun `caps the body`() {
        val http = bridge(maxBody = 10) { ok("x".repeat(11)) }
        val error =
            shouldThrow<IOException> { runBlocking { http.send(MediaBridgeRequest(url = "https://site.test/")) } }
        error.message shouldBe "response too large"
        runBlocking {
            bridge(maxBody = 10) { ok("x".repeat(10)) }.send(MediaBridgeRequest(url = "https://site.test/")).body
        } shouldBe "x".repeat(10)
    }

    @Test
    fun `sends the source's headers and body as given`() {
        var seen: okhttp3.Request? = null
        val http = bridge { request ->
            seen = request
            ok()
        }
        runBlocking {
            http.send(
                MediaBridgeRequest(
                    url = "https://site.test/api",
                    method = "post",
                    headers = mapOf("Referer" to "https://site.test/", "Content-Type" to "application/json"),
                    body = """{"a":1}""",
                ),
            )
        }
        seen!!.method shouldBe "POST"
        seen!!.header("Referer") shouldBe "https://site.test/"
        val buffer = okio.Buffer()
        seen!!.body!!.writeTo(buffer)
        buffer.readUtf8() shouldBe """{"a":1}"""
    }
}
