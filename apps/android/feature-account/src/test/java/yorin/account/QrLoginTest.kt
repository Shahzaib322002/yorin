package yorin.account

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Test

class QrLoginTest {

    private val code = "abcdefghijklmnopqrstuvwxyz012345"

    @Test
    fun `login links`() {
        val link = AuthLinks.loginLink(code)
        link shouldBe "yorin://login?code=$code"
        AuthLinks.parseLoginLink(link) shouldBe code
        AuthLinks.parseLoginLink("yorin://login/?code=$code") shouldBe code
        AuthLinks.parseLoginLink("yorin://login?code=short") shouldBe null
        AuthLinks.parseLoginLink("yorin://auth-callback?code=$code") shouldBe null
    }

    @Test
    fun `new device - start, two pending polls, approval, then the magic link exchange`() = runTest {
        var polls = 0
        val server = FakeServer { req ->
            if (req.url.endsWith("/auth/v1/verify")) {
                req.body shouldBe Json.parseToJsonElement("""{"type":"magiclink","token_hash":"th"}""")
                return@FakeServer 200 to
                    """{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"u"}}"""
            }
            req.url shouldBe "https://x.supabase.co/functions/v1/device-login"
            req.headers["authorization"] shouldBe null
            val body = req.body.jsonObject
            when (body["action"]!!.jsonPrimitive.content) {
                "start" -> {
                    body["device_name"]!!.jsonPrimitive.content shouldBe "Living room"
                    body["platform"]!!.jsonPrimitive.content shouldBe "tv"
                    200 to """{"code":"$code","pair_code":"0420","expires_at":"2026-12-02T10:05:00.000Z"}"""
                }
                "poll" -> {
                    body["code"]!!.jsonPrimitive.content shouldBe code
                    if (polls++ < 2) {
                        200 to """{"status":"pending"}"""
                    } else {
                        200 to """{"status":"approved","token_hash":"th","email":"x@y.z"}"""
                    }
                }
                else -> error("unexpected")
            }
        }
        val api = server.api()
        val start = api.qrStart("Living room", "tv")
        start.pairCode shouldBe "0420"
        start.expiresAt shouldBe IsoTime.parse("2026-12-02T10:05:00Z")
        start.link shouldBe "yorin://login?code=$code"
        var session: Session? = null
        repeat(5) { if (session == null) session = api.qrStep(start.code) }
        session!!.userId shouldBe "u"
        polls shouldBe 3
    }

    @Test
    fun `expiry, approval and a used code`() = runTest {
        val api = FakeServer { req ->
            val body = req.body.jsonObject
            when (body["action"]!!.jsonPrimitive.content) {
                "poll" -> 200 to """{"status":"expired"}"""
                "approve" -> when (body["code"]!!.jsonPrimitive.content) {
                    "used-used-used-used-used" -> 409 to """{"error":"used"}"""
                    "gone-gone-gone-gone-gone" -> 410 to """{"error":"expired"}"""
                    else -> {
                        req.headers["authorization"] shouldBe "Bearer tok"
                        200 to """{"ok":true,"device_name":"Living room","platform":"tv","pair_code":"1234"}"""
                    }
                }
                else -> error("unexpected")
            }
        }.api()
        shouldThrow<AccountError.Expired> { api.qrStep(code) }
        api.qrApprove(code, "tok") shouldBe Approved("Living room", "tv", "1234")
        shouldThrow<AccountError.Invalid> { api.qrApprove("used-used-used-used-used", "tok") }
        shouldThrow<AccountError.Expired> { api.qrApprove("gone-gone-gone-gone-gone", "tok") }
    }
}
