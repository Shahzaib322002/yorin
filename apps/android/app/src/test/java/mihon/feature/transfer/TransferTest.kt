package mihon.feature.transfer

import io.kotest.assertions.throwables.shouldThrowAny
import io.kotest.matchers.collections.shouldContainExactly
import io.kotest.matchers.shouldBe
import io.kotest.matchers.types.shouldBeInstanceOf
import org.junit.jupiter.api.Test
import java.net.InetAddress
import java.util.Base64

class TransferTest {

    private val key = ByteArray(32) { it.toByte() }

    @Test
    fun `seals and opens, and refuses tampering, another key or another token`() {
        val sealed = TransferCrypto.seal(key, "tok", "secret".encodeToByteArray())
        TransferCrypto.open(key, "tok", sealed).decodeToString() shouldBe "secret"

        val tampered = sealed.copyOf().also { it[20] = (it[20].toInt() xor 1).toByte() }
        shouldThrowAny { TransferCrypto.open(key, "tok", tampered) }
        shouldThrowAny { TransferCrypto.open(TransferCrypto.newKey(), "tok", sealed) }
        shouldThrowAny { TransferCrypto.open(key, "other", sealed) }
    }

    @Test
    fun `opens a body sealed by the iOS app (CryptoKit)`() {
        val sealed = Base64.getDecoder().decode("ZGVmZ2hpamtsbW5vMzmoREPYerxYEDCF+F9IlC2xJHeyvJSh66cNKmm923MxH5cq")
        TransferCrypto.open(key, "test-token", sealed).decodeToString() shouldBe """{"v":1,"from":"ios"}"""
    }

    @Test
    fun `invite round-trips through the QR text and rejects other codes`() {
        val invite = TransferInvite("192.168.1.20", 41234, "abc_-1", key)
        val text = invite.toUri()
        text.startsWith("yorin-transfer://192.168.1.20:41234?t=abc_-1&k=") shouldBe true
        TransferInvite.parse(text) shouldBe invite
        invite.endpoint() shouldBe "http://192.168.1.20:41234/transfer"

        TransferInvite.parse("https://example.com") shouldBe null
        TransferInvite.parse(text.replace("v=1", "v=2")) shouldBe null
        TransferInvite.parse(text.replace("&k=", "&k=AA")) shouldBe null
        TransferInvite.parse("yorin-transfer://1.2.3.4?t=a&k=b&v=1") shouldBe null
    }

    @Test
    fun `session accepts exactly one upload and refuses replays`() {
        val session = TransferSession(key = key, now = { 0L })
        val body = TransferCrypto.seal(key, session.token, "x".encodeToByteArray())
        val first = session.receive(session.token, body)
        first.shouldBeInstanceOf<TransferSession.Outcome.Accepted>().plain.decodeToString() shouldBe "x"
        session.receive(session.token, body) shouldBe TransferSession.Outcome.Rejected(410, "Already used")
        session.isOpen shouldBe false
    }

    @Test
    fun `session expires after five minutes`() {
        var now = 1_000L
        val session = TransferSession(key = key, now = { now })
        val body = TransferCrypto.seal(key, session.token, "x".encodeToByteArray())
        now += TransferSession.TTL_MS + 1
        session.isOpen shouldBe false
        session.receive(session.token, body) shouldBe TransferSession.Outcome.Rejected(410, "Expired")
    }

    @Test
    fun `session closes after repeated bad attempts`() {
        val session = TransferSession(key = key, now = { 0L })
        repeat(TransferSession.MAX_FAILURES) {
            session.receive("wrong", ByteArray(40)).shouldBeInstanceOf<TransferSession.Outcome.Rejected>()
        }
        val body = TransferCrypto.seal(key, session.token, "x".encodeToByteArray())
        session.receive(session.token, body) shouldBe TransferSession.Outcome.Rejected(429, "Too many attempts")
    }

    @Test
    fun `a body sealed for another session is refused`() {
        val session = TransferSession(key = key, now = { 0L })
        val body = TransferCrypto.seal(key, "another-token", "x".encodeToByteArray())
        session.receive(session.token, body) shouldBe TransferSession.Outcome.Rejected(400, "Bad payload")
    }

    @Test
    fun `only local peers are allowed`() {
        listOf("192.168.1.5", "10.0.0.2", "172.16.4.4", "127.0.0.1", "169.254.1.1", "fe80::1", "fd12::1", "100.72.1.1")
            .forEach { LanAddress.isLocalPeer(InetAddress.getByName(it)) shouldBe true }
        listOf("8.8.8.8", "2001:4860::8888", "100.128.0.1")
            .forEach { LanAddress.isLocalPeer(InetAddress.getByName(it)) shouldBe false }
    }

    @Test
    fun `payload round-trips and ignores fields it doesn't know`() {
        val payload = TransferPayload(
            from = "android",
            backup = TransferPayload.encodeBackup(byteArrayOf(1, 2, 3)),
            settings = true,
            trackerPrefs = listOf(TransferPref("__PRIVATE_track_token_2", TransferPref.STRING, "t")),
            addons = listOf(TransferAddon("https://a.example/abc/manifest.json", "{}", enabled = false)),
        )
        val decoded = TransferPayload.decode(payload.encode())
        decoded shouldBe payload
        decoded.backupBytes()!!.toList() shouldBe listOf<Byte>(1, 2, 3)
        TransferPayload.decode("""{"v":1,"from":"ios","future":42}""".encodeToByteArray()).from shouldBe "ios"
    }

    @Test
    fun `only tracker logins can be written`() {
        TrackerLogins.isTrackerPref("__PRIVATE_track_token_2") shouldBe true
        TrackerLogins.isTrackerPref("__PRIVATE_pref_mangasync_password_7") shouldBe true
        TrackerLogins.isTrackerPref("__PRIVATE_trakt_access_token") shouldBe true
        TrackerLogins.isTrackerPref("__PRIVATE_simkl_username") shouldBe true
        TrackerLogins.isTrackerPref("track_token_2") shouldBe false
        TrackerLogins.isTrackerPref("__PRIVATE_pin_hash") shouldBe false
        TrackerLogins.isTrackerPref("__PRIVATE_track_token_2_x") shouldBe false
        TrackerLogins.trackerIds(
            listOf(
                TransferPref("__PRIVATE_pref_mangasync_username_1", TransferPref.STRING, "u"),
                TransferPref("__PRIVATE_track_token_2", TransferPref.STRING, "t"),
            ),
        ) shouldBe setOf(1L, 2L)
    }

    @Test
    fun `maps logins from other platforms`() {
        // {"exp":2000000000}
        val jwt = "e30." + TransferCrypto.base64Url("""{"exp":2000000000}""".encodeToByteArray()) + ".sig"
        val (name, prefs) = TrackerLogins.prefsFor(TransferTracker("anilist", jwt, userId = "42"), 0L)!!
        name shouldBe "AniList"
        prefs.map { it.key } shouldContainExactly listOf(
            "__PRIVATE_pref_mangasync_username_2",
            "__PRIVATE_pref_mangasync_password_2",
            "__PRIVATE_track_token_2",
        )
        prefs[2].value shouldBe """{"access_token":"$jwt","expires":2000000000000}"""

        val trakt = TrackerLogins.prefsFor(
            TransferTracker("trakt", "a", refreshToken = "r", expiresAt = 5L, userName = "u", redirect = "x://y"),
            0L,
        )!!.second
        trakt.associate { it.key to it.value } shouldBe mapOf(
            "__PRIVATE_trakt_access_token" to "a",
            "__PRIVATE_trakt_refresh_token" to "r",
            "__PRIVATE_trakt_expires_at" to "5",
            "__PRIVATE_trakt_username" to "u",
            "__PRIVATE_trakt_login_redirect" to "x://y",
        )
        trakt.all { TrackerLogins.isTrackerPref(it.key) } shouldBe true

        TrackerLogins.prefsFor(TransferTracker("myanimelist", "a"), 0L) shouldBe null
        TrackerLogins.prefsFor(TransferTracker("anilist", "a"), 0L) shouldBe null
    }

    @Test
    fun `plans which extensions the TV installs`() {
        val available = listOf(
            ExtensionPlan.Candidate("eu.kanade.en.mangadex", "MangaDex", setOf(1L, 2L)),
            ExtensionPlan.Candidate("eu.kanade.en.comick", "Comick", setOf(3L)),
            ExtensionPlan.Candidate("eu.kanade.en.asura", "Asura", setOf(4L)),
        )
        val plan = ExtensionPlan.resolve(
            wanted = listOf(
                TransferExtension("eu.kanade.en.mangadex", "MangaDex"),
                TransferExtension("eu.kanade.en.comick", "Comick"),
                TransferExtension("eu.kanade.en.gone", "Gone"),
            ),
            wantedSources = listOf(
                TransferMangaSource(2L, "MangaDex (iOS)"),
                TransferMangaSource(4L, "Asura (iOS)"),
                TransferMangaSource(9L, "Only on iOS"),
            ),
            available = available,
            installedPkgs = setOf("eu.kanade.en.comick"),
            installedSourceIds = setOf(3L),
        )
        plan.install shouldContainExactly listOf("eu.kanade.en.mangadex", "eu.kanade.en.asura")
        plan.missing shouldContainExactly listOf("Gone", "Only on iOS")
    }

    @Test
    fun `an older payload without plugins still decodes`() {
        val payload = TransferPayload.decode(
            """{"v":1,"from":"android","addons":[{"url":"u","manifest":"{}"}]}""".encodeToByteArray(),
        )
        payload.addons.single().animeUse shouldBe null
        payload.extensions shouldBe emptyList()
        payload.mediaSources shouldBe emptyList()
    }
}
