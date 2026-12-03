package yorin.account

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldStartWith
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Test

/** The closed beta (contract § Closed beta) and the per-account cap. */
class BetaTest {

    private val waitlist =
        """{"code":"PT403","message":"beta_waitlist: this account is on the Yorin beta waitlist","details":"beta_waitlist","hint":"redeem_invite"}"""

    @Test
    fun `beta refusals, status and invite codes`() = runTest {
        val server = FakeServer { req ->
            when {
                req.url.endsWith("/rpc/sync_pull") -> 403 to waitlist
                req.url.endsWith("/rpc/friend_list") ->
                    403 to
                        """{"code":"PT403","message":"beta_blocked: this account can't use Yorin sync","details":"beta_blocked"}"""
                req.url.endsWith("/rpc/beta_status") -> 200 to "\"waitlist\""
                req.url.endsWith("/rpc/redeem_invite") ->
                    200 to if (req.body.jsonObject["p_code"]!!.jsonPrimitive.content == "ABCD2345") {
                        "\"approved\""
                    } else {
                        "\"used_up\""
                    }
                else -> 403 to """{"message":"permission denied"}"""
            }
        }
        val api = server.api()
        shouldThrow<AccountError.Waitlist> { api.syncPull("t", 0) }
        shouldThrow<AccountError.Blocked> { api.friends("t") }
        shouldThrow<AccountError.Api> { api.devices("t") }.status shouldBe 403
        api.betaStatus("t") shouldBe BetaStatus.WAITLIST
        api.redeemInvite("t", " abcd-2345 ") shouldBe Redeem.APPROVED
        api.redeemInvite("t", "ZZZZ2222") shouldBe Redeem.USED_UP
        shouldThrow<AccountError.Invalid> { api.redeemInvite("t", "ab") }
        server.requests.first { it.url.endsWith("/rpc/redeem_invite") }
            .body.jsonObject["p_code"]!!.jsonPrimitive.content shouldBe "ABCD2345"
    }

    @Test
    fun `a waitlisted sync stops at the first pull`() = runTest {
        val server = FakeServer { 403 to waitlist }
        val engine = SyncEngine(
            server.api(),
            inMemoryStore(),
            object : LocalLibrary {
                override suspend fun snapshot(cloudKeys: Set<String>) = emptyList<LocalRow>()
                override suspend fun apply(changes: List<LocalChange>) {}
            },
        )
        shouldThrow<AccountError.Waitlist> { engine.run("t", "u1") }
        server.requests.size shouldBe 1
    }

    @Test
    fun `the quota message drops its machine code`() = runTest {
        val server = FakeServer {
            413 to
                """{"code":"PT413","message":"quota_exceeded: this account has reached the sync limit of 100000 chapters and episodes","details":"quota_exceeded"}"""
        }
        val e = shouldThrow<AccountError.Api> { server.api().syncPush("t", emptyList()) }
        e.status shouldBe 413
        e.message!! shouldStartWith "This account has reached the sync limit"
    }
}
