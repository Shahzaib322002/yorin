package yorin.account

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import io.kotest.matchers.shouldNotBe
import io.kotest.matchers.string.shouldNotContain
import io.kotest.matchers.types.shouldBeInstanceOf
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Test

class AuthTest {

    private val tokenBody = """{"access_token":"at","refresh_token":"rt","expires_in":3600,
        "user":{"id":"u1","email":"a@b.c","user_metadata":{"full_name":"Ann","avatar_url":"https://i/a.png"}}}"""

    @Test
    fun `PKCE matches RFC 7636`() {
        Pkce("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge shouldBe
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        val fresh = Pkce.create()
        (fresh.verifier.length in 43..128) shouldBe true
        fresh.verifier shouldNotBe Pkce.create().verifier
    }

    @Test
    fun `authorize url and callback`() {
        AuthLinks.authorizeUrl("https://x.supabase.co/", Provider.DISCORD, "abc") shouldBe
            "https://x.supabase.co/auth/v1/authorize?provider=discord&redirect_to=yorin%3A%2F%2Fauth-callback" +
            "&code_challenge=abc&code_challenge_method=s256"
        AuthLinks.parseCallback("yorin://auth-callback?code=c0de") shouldBe "c0de"
        AuthLinks.parseCallback("yorin://auth-callback#code=x&state=1") shouldBe "x"
        shouldThrow<AccountError.Invalid> {
            AuthLinks.parseCallback("yorin://auth-callback?error=access_denied&error_description=User+said+no")
        }.message shouldBe "Sign-in didn't finish: User said no"
        AuthLinks.isCallback("yorin://auth-callback?code=1") shouldBe true
        AuthLinks.isCallback("yorin://login?code=1") shouldBe false
    }

    @Test
    fun `exchange, refresh and a refused refresh token`() = runTest {
        val server = FakeServer { req ->
            val refresh = req.body.jsonObject["refresh_token"]?.jsonPrimitive?.content
            if (req.url.endsWith("grant_type=refresh_token") && refresh == "dead") {
                400 to """{"error":"invalid_grant","error_description":"Invalid Refresh Token"}"""
            } else {
                200 to tokenBody
            }
        }
        val api = server.api(now = { 1_000L })
        val s = api.exchangeCode("code", "verifier")
        s.userId shouldBe "u1"
        s.expiresAt shouldBe 3_601_000L
        s.name shouldBe "Ann"
        val req = server.requests[0]
        req.url shouldBe "https://x.supabase.co/auth/v1/token?grant_type=pkce"
        req.headers["apikey"] shouldBe "pk"
        req.body shouldBe Json.parseToJsonElement("""{"auth_code":"code","code_verifier":"verifier"}""")

        s.needsRefresh(3_540_000L) shouldBe false
        s.needsRefresh(3_541_000L) shouldBe true
        api.refresh("rt").accessToken shouldBe "at"
        shouldThrow<AccountError.SignedOut> { api.refresh("dead") }
        s.toString() shouldNotContain "at,"
        s.toString() shouldNotContain "rt"
    }

    @Test
    fun `errors map to what the UI shows`() = runTest {
        val api = FakeServer { req ->
            when {
                req.method == "GET" && req.url.contains("profiles") -> 401 to "{}"
                req.url.contains("devices") -> 503 to ""
                else -> 422 to """{"message":"bad name"}"""
            }
        }.api()
        shouldThrow<AccountError.SignedOut> { api.profile("t", "u") }
        shouldThrow<AccountError.Network> { api.devices("t") }
        shouldThrow<AccountError.Api> { api.updateProfile("t", "u", displayName = "x") }.message shouldBe "bad name"
        shouldThrow<AccountError.Invalid> { api.updateProfile("t", "u", displayName = "   ") }
            .shouldBeInstanceOf<AccountError.Invalid>()
    }
}
