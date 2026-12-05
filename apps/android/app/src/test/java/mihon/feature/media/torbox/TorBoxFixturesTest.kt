package mihon.feature.media.torbox

import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import io.kotest.matchers.string.shouldNotContain
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.core.isOffer
import mihon.feature.media.core.isP2pOffer
import mihon.feature.media.core.offerTorrent
import org.junit.jupiter.api.Test

/** `contracts/fixtures/torbox` against its answer key `expected.json`, as desktop and iOS check it. */
class TorBoxFixturesTest {

    private fun text(name: String): String =
        requireNotNull(javaClass.getResource("/torbox/$name")) { "missing fixture $name" }.readText()

    private val e = Json.parseToJsonElement(text("expected.json")).jsonObject
    private val key = e.s("apiKey")

    private fun JsonObject.s(key: String): String = this[key]!!.jsonPrimitive.content
    private fun JsonElement?.str(): String? = (this as? JsonPrimitive)?.contentOrNull
    private fun JsonObject.o(key: String): JsonObject = this[key]!!.jsonObject
    private fun JsonObject.a(key: String): JsonArray = this[key]!!.jsonArray
    private fun JsonElement.strings(): List<String> = jsonArray.map { it.jsonPrimitive.content }

    @Test
    fun `hashes are normalised`() {
        e.a("normalizeHash").forEach { case ->
            val c = case.jsonObject
            TorBoxApi.normalizeHash(c.s("input")) shouldBe c["output"].str()
        }
    }

    @Test
    fun `request URLs and bodies`() {
        val r = e.o("requests")
        TorBoxApi.userUrl() shouldBe r.o("user").s("url")
        TorBoxApi.checkCachedUrl() shouldBe r.o("checkCached").s("url")
        TorBoxApi.myListUrl() shouldBe r.o("myList").s("url")
        TorBoxApi.torrentUrl(5550003) shouldBe r.o("myListById").s("url")
        TorBoxApi.createUrl() shouldBe r.o("createTorrent").s("url")
        TorBoxApi.requestDlUrl(key, 5550001, 1) shouldBe r.o("requestDl").s("url")
        val form = TorBoxApi.createForm(TorBoxApi.normalizeHash("aerukz4jvpg66ajdivtytk6n54asgrlh")!!)
        form.toMap() shouldBe r.o("createTorrent").o("form").mapValues { it.value.jsonPrimitive.content }

        val c = e.o("checkCached")
        val hashes = TorBoxApi.checkCachedHashes(c["asked"]!!.strings())
        Json.parseToJsonElement(TorBoxApi.checkCachedBody(hashes)) shouldBe c["body"]
    }

    @Test
    fun `cached sets`() {
        e.o("checkCached").a("cached").forEach { case ->
            val c = case.jsonObject
            TorBoxApi.cachedHashes(text(c.s("file"))).toList() shouldBe c["hashes"]!!.strings()
        }
    }

    @Test
    fun `account and plan names`() {
        val a = e.o("account")
        val account = TorBoxApi.account(text(a.s("file")))
        account.plan shouldBe a["plan"]!!.jsonPrimitive.long
        account.planName shouldBe a.s("planName")
        account.premiumExpiresAt shouldBe a.s("premiumExpiresAt")
        e.a("planNames").forEach { case ->
            val c = case.jsonObject
            TorBoxApi.planName(c["plan"]!!.jsonPrimitive.long) shouldBe c["name"].str()
        }
    }

    @Test
    fun `torrents in the account`() {
        e.a("findInList").forEach { case ->
            val c = case.jsonObject
            val found = TorBoxApi.find(TorBoxApi.torrents(text(c.s("file"))), c.s("hash"))
            found?.id shouldBe c["torrentId"]!!.jsonPrimitive.longOrNull
            (found?.files?.size ?: 0) shouldBe c["files"]!!.jsonPrimitive.int
        }
        val byId = e.o("torrentById")
        val list = TorBoxApi.torrents(text(byId.s("file")))
        list.size shouldBe 1
        list[0].id shouldBe byId["torrentId"]!!.jsonPrimitive.long
        list[0].hash shouldBe byId.s("hash")
        list[0].files.size shouldBe byId["files"]!!.jsonPrimitive.int
        TorBoxApi.createdId(text(e.o("createTorrent").s("file"))) shouldBe
            e.o("createTorrent")["torrentId"]!!.jsonPrimitive.long
        TorBoxApi.downloadUrl(text(e.o("downloadUrl").s("file"))) shouldBe e.o("downloadUrl").s("url")
    }

    @Test
    fun `file picks`() {
        e.a("pickFile").forEach { case ->
            val c = case.jsonObject
            val torrent = TorBoxApi.find(TorBoxApi.torrents(text(c.s("file"))), c.s("hash"))!!
            val episode = (c["episode"] as? JsonArray)?.let { it[0].jsonPrimitive.int to it[1].jsonPrimitive.int }
            val picked = TorBoxApi.pickFile(
                torrent.files,
                c["fileIdx"]?.jsonPrimitive?.intOrNull,
                c["filename"].str(),
                episode,
            )
            withClue(c.s("_case")) { picked shouldBe c["fileId"]!!.jsonPrimitive.longOrNull }
        }
    }

    private fun withClue(clue: String, block: () -> Unit) = io.kotest.assertions.withClue(clue, block)

    @Test
    fun `error kinds`() {
        e.a("errors").forEach { case ->
            val c = case.jsonObject
            val body = c["file"].str()?.let(::text).orEmpty()
            TorBoxApi.errorOf(c["status"]!!.jsonPrimitive.int, body)!!.kind shouldBe c.s("kind")
        }
    }

    private fun torrentStream(hash: String, addon: String = "Example Torrents") = MediaStream(
        url = TorrentMagnet.identity(hash, 1),
        quality = "1080p",
        label = addon,
        detail = "Harbor.Lights.S01.1080p.WEB-DL",
        torrent = TorrentRef(hash, 1, emptyList(), 40),
    )

    @Test
    fun `cached torrents become TorBox streams, the rest stay P2P torrents`() {
        val s = e.o("stream")
        val cached = TorBoxApi.cachedHashes(text("checkcached.json"))
        val web = MediaStream(url = "https://web.example.invalid/a.m3u8", label = "Web")
        val onTorBox = torrentStream("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", s.s("addonName"))
        val p2p = torrentStream("fedcba9876543210fedcba9876543210fedcba98")
        val offer = TorBox.apply(StreamOffer(listOf(web), hiddenTorrents = 3, torrents = listOf(onTorBox, p2p)), cached)

        offer.torrents shouldBe listOf(p2p)
        offer.hiddenTorrents shouldBe 2
        offer.streams.size shouldBe 2
        val tb = offer.streams[1]
        tb.label shouldBe s.s("label")
        tb.url shouldContain "${s.s("placeholderScheme")}://"
        tb.detail shouldBe "${s.s("debrid")} ⚡ · Harbor.Lights.S01.1080p.WEB-DL"
        tb.debrid?.service shouldBe s.s("debrid")
        tb.torrent shouldBe null
        tb.offerTorrent shouldBe onTorBox.torrent
        tb.isOffer shouldBe true
        tb.isP2pOffer shouldBe false
        p2p.isP2pOffer shouldBe true
        // Nothing cached: the offer is untouched.
        TorBox.apply(offer, emptySet()) shouldBe offer
    }

    /** Answers from the fixtures by URL; records every request. */
    private class Stub(private val list: String, private val text: (String) -> String) : MediaHttp {
        val sent = mutableListOf<Triple<String, String, Map<String, String>>>()
        var body: String? = null
        var form: List<Pair<String, String>>? = null

        private fun answer(url: String) = MediaHttpResponse(
            200,
            text(
                when {
                    "/user/me" in url -> "user_me.json"
                    "/checkcached" in url -> "checkcached.json"
                    "/mylist?id=" in url -> "mylist_by_id.json"
                    "/mylist" in url -> list
                    "/createtorrent" in url -> "createtorrent.json"
                    else -> "requestdl.json"
                },
            ),
        )

        override suspend fun get(url: String, headers: Map<String, String>): MediaHttpResponse {
            sent += Triple("GET", url, headers)
            return answer(url)
        }

        override suspend fun postJson(url: String, body: String, headers: Map<String, String>): MediaHttpResponse {
            sent += Triple("POST", url, headers)
            this.body = body
            return answer(url)
        }

        override suspend fun postForm(
            url: String,
            fields: List<Pair<String, String>>,
            headers: Map<String, String>,
        ): MediaHttpResponse {
            sent += Triple("POST", url, headers)
            form = fields
            return answer(url)
        }
    }

    @Test
    fun `the client sends the key only where it belongs`() = runTest {
        val r = e.o("requests")
        val stub = Stub("mylist.json", ::text)
        val client = TorBoxClient(stub, key)
        client.account().planName shouldBe "Pro"
        client.cached(e.o("checkCached")["asked"]!!.strings()).size shouldBe 2
        client.link("A1B2C3D4E5F60718293A4B5C6D7E8F9012345678", null, null, 1 to 2) shouldBe
            e.o("downloadUrl").s("url")
        // The same torrent again: only requestdl.
        client.link("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", null, null, 1 to 3)

        val urls = stub.sent.map { it.second }
        urls[0] shouldBe r.o("user").s("url")
        urls[1] shouldBe r.o("checkCached").s("url")
        stub.sent[1].first shouldBe "POST"
        Json.parseToJsonElement(stub.body!!) shouldBe e.o("checkCached")["body"]
        urls[2] shouldBe r.o("myList").s("url")
        urls[3] shouldBe r.o("requestDl").s("url")
        urls.size shouldBe 5
        urls[4] shouldContain "&torrent_id=5550001&file_id=2"
        stub.sent.forEach { (_, url, headers) ->
            if ("/requestdl" in url) {
                headers["Authorization"] shouldBe null
            } else {
                url shouldNotContain key
                headers["Authorization"] shouldBe r.o("user").s("authorization")
            }
        }
        client.toString() shouldNotContain key
    }

    @Test
    fun `a cached torrent not in the account is added first`() = runTest {
        val r = e.o("requests")
        val stub = Stub("checkcached_empty.json", ::text)
        TorBoxClient(stub, key).link("aerukz4jvpg66ajdivtytk6n54asgrlh", null, null, null)
        stub.sent.map { it.second } shouldBe listOf(
            r.o("myList").s("url"),
            r.o("createTorrent").s("url"),
            r.o("myListById").s("url"),
            "${e.s("base")}/torrents/requestdl?token=$key&torrent_id=5550003&file_id=0",
        )
        stub.form!!.toMap() shouldBe r.o("createTorrent").o("form").mapValues { it.value.jsonPrimitive.content }
    }

    @Test
    fun `transport failures don't carry the URL`() = runTest {
        val down = MediaHttp { url, _ -> throw java.io.IOException("failed to connect to $url") }
        val error = runCatching { TorBoxClient(down, key).requestDl(1, 2) }.exceptionOrNull()
        (error is TorBoxException.Network) shouldBe true
        (error?.message ?: "") shouldNotContain key
    }
}
