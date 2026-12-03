package yorin.account

import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Test

class SocialTest {

    @Test
    fun `profile, devices, export and delete`() = runTest {
        val server = FakeServer { req ->
            when {
                req.method == "GET" && req.url.contains("/rest/v1/profiles?user_id=eq.u1") ->
                    200 to
                        """[{"user_id":"u1","display_name":"Ann","avatar_url":null,"friend_code":"ABCD2345","share_activity":false}]"""
                req.method == "GET" && req.url.contains("/rest/v1/devices") ->
                    200 to
                        """[{"id":"d1","name":"Pixel","platform":"android","app_version":"0.22.3","last_seen":"2026-12-02T10:00:00+00:00"}]"""
                req.url.endsWith("/functions/v1/export-account") -> 200 to """{"library":[]}"""
                else -> 204 to ""
            }
        }
        val api = server.api(now = { 0L })
        val p = api.profile("t", "u1")
        (p.displayName to p.friendCode) shouldBe ("Ann" to "ABCD2345")
        api.updateProfile("t", "u1", displayName = "  Ann B  ", shareActivity = true)
        val device = ThisDevice("ABCDEF00-0000-4000-8000-000000000000", "Pixel", "android", "0.22.3")
        api.registerDevice("t", device)
        api.devices("t").single().platform shouldBe "android"
        api.deleteAccount("t")
        api.touchDevice("t", device.id, "0.22.3")
        api.exportAccount("t").contains("\"library\"") shouldBe true

        val r = server.requests
        r[1].method shouldBe "PATCH"
        r[1].body shouldBe Json.parseToJsonElement("""{"display_name":"Ann B","share_activity":true}""")
        r[2].headers["prefer"] shouldBe "resolution=merge-duplicates,return=minimal"
        r[2].body.jsonObject["id"]!!.jsonPrimitive.content shouldBe "abcdef00-0000-4000-8000-000000000000"
        r[2].body.jsonObject["last_seen"]!!.jsonPrimitive.content shouldBe "1970-01-01T00:00:00.000Z"
        r[4].body shouldBe Json.parseToJsonElement("""{"confirm":"DELETE"}""")
        r[4].headers["authorization"] shouldBe "Bearer t"
        r[5].url shouldBe "https://x.supabase.co/rest/v1/rpc/touch_device"
        r[5].body shouldBe
            Json.parseToJsonElement("""{"p_id":"abcdef00-0000-4000-8000-000000000000","p_app_version":"0.22.3"}""")
    }

    @Test
    fun `friends, recommendations and the feed`() = runTest {
        val server = FakeServer { req ->
            val u = req.url
            when {
                u.endsWith("/rpc/request_friend") ->
                    200 to
                        if (req.body.jsonObject["p_code"]!!.jsonPrimitive.content ==
                            "ABCD2345"
                        ) {
                            "\"requested\""
                        } else {
                            "\"not_found\""
                        }
                u.endsWith("/rpc/friend_list") ->
                    200 to
                        """[{"user_id":"u2","display_name":"Bo","avatar_url":null,"status":"pending","incoming":true,"created_at":"2026-12-02T10:00:00+00:00"}]"""
                u.contains("/recommendations?recipient=eq.me") ->
                    200 to
                        """[{"id":"r1","sender":"u2","recipient":"me","kind":"anime","note":"watch it","seen":false,
                        "created_at":"2026-12-02T10:00:00+00:00",
                        "item":{"title":"Frieren","item_key":"media:1:/f","source_id":1,"url":"/f","external_ids":{"anilist":154587}}}]"""
                u.contains("/rest/v1/activity?") ->
                    200 to
                        """[{"id":7,"user_id":"u2","kind":"added","created_at":"2026-12-02T10:00:00+00:00","item":{"title":"M","kind":"manga"}}]"""
                else -> 204 to ""
            }
        }
        val api = server.api()
        api.requestFriend("t", "abcd-2345") shouldBe FriendRequest.REQUESTED
        api.requestFriend("t", "ZZZZ2222") shouldBe FriendRequest.NOT_FOUND
        runCatching { api.requestFriend("t", "abc") }.isFailure shouldBe true
        val f = api.friends("t").single()
        (f.incoming && f.status == "pending") shouldBe true
        api.removeFriend("t", "me", "u2")
        val inbox = api.inbox("t", "me")
        inbox[0].item.sourceId shouldBe "1"
        inbox[0].item.externalIds["anilist"] shouldBe "154587"
        api.markSeen("t", "r1")
        api.recommend("t", "u2", "anime", inbox[0].item, " hi ")
        api.postActivity("t", "added", "anime", inbox[0].item)
        api.feed("t").single().let { (it.id to it.itemKind) shouldBe ("7" to "manga") }

        val r = server.requests
        r.first { it.method == "DELETE" }.url shouldBe
            "https://x.supabase.co/rest/v1/friendships?or=(and(requester.eq.me,addressee.eq.u2),and(requester.eq.u2,addressee.eq.me))"
        val rec = r.first { it.method == "POST" && it.url.endsWith("/rest/v1/recommendations") }.body.jsonObject
        rec["note"]!!.jsonPrimitive.content shouldBe "hi"
        rec["item"]!!.jsonObject["item_key"]!!.jsonPrimitive.content shouldBe "media:1:/f"
        rec["item"]!!.jsonObject["source_id"]!!.jsonPrimitive.isString shouldBe true
        val act = r.first { it.method == "POST" && it.url.endsWith("/rest/v1/activity") }.body.jsonObject
        act["item"]!!.jsonObject["kind"]!!.jsonPrimitive.content shouldBe "anime"
        act["kind"]!!.jsonPrimitive.content shouldBe "added"
    }
}
