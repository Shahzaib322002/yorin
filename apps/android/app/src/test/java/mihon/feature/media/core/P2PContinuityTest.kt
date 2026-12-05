package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

/** The same cases as iOS `P2PContinuityTests` and the desktop's `p2p-continuity.test.ts`. */
class P2PContinuityTest {

    private fun stream(
        id: String,
        label: String,
        p2p: Boolean = false,
        quality: String? = null,
        size: Long? = null,
        group: String? = null,
    ) = MediaStream(
        url = if (p2p) "magnet:?xt=urn:btih:$id" else "https://$id.example/v.m3u8",
        quality = quality,
        label = label,
        file = VideoFileHints(filename = group?.let { "Show.S01E02.WEB-DL.x264-$it.mkv" }, videoSize = size),
        torrent = if (p2p) TorrentRef(id) else null,
    )

    private fun order(streams: List<MediaStream>, after: StreamTrait, free: Long? = null) =
        SameSourceRule.order(streams, after, free).map { it.url.substringAfter("btih:").substringBefore('.') }
            .map { it.removePrefix("https://") }

    @Test
    fun `provider names`() {
        StreamProvider.name("Seeder · P2P") shouldBe "Seeder"
        StreamProvider.name("Seeder") shouldBe "Seeder"
        StreamProvider.name("TorBox · Seeder") shouldBe "TorBox · Seeder"
        StreamProvider.name(" ") shouldBe null
        StreamProvider.matches("Seeder · P2P", provider = "Seeder") shouldBe true
        StreamProvider.matches("Castle", provider = "Seeder") shouldBe false
        StreamProvider.matches("Seeder", provider = null) shouldBe false
    }

    @Test
    fun `release groups`() {
        StreamProvider.releaseGroup("Show.S01E02.1080p.WEB-DL.x264-NTb.mkv") shouldBe "ntb"
        StreamProvider.releaseGroup("[SubsPlease] Show - 02 (1080p).mkv") shouldBe "subsplease"
        StreamProvider.releaseGroup("Show S01E02 1080p") shouldBe null
        StreamProvider.releaseGroup("Show.S01E02.1080p.WEB-DL") shouldBe null
        StreamProvider.releaseGroup(null) shouldBe null
    }

    /**
     * The owner's case: S1·E1 played on a Seeder 1080p torrent; E2 starts with Seeder's P2P, the 1080p one of
     * the same group first, though web streams rank above torrents otherwise.
     */
    @Test
    fun `the next episode keeps the same source and kind`() {
        val previous = StreamTrait("Seeder", isP2p = true, resolution = 1080, sizeBytes = 1_500_000_000, "ntb")
        val streams = listOf(
            stream("castle", "Castle", quality = "1080p"),
            stream("seeder-web", "Seeder", quality = "1080p"),
            stream("p2p-4k", "Seeder", p2p = true, quality = "2160p", size = 9_000_000_000),
            stream("p2p-720", "Seeder", p2p = true, quality = "720p", size = 700_000_000),
            stream("p2p-1080-other", "Seeder", p2p = true, quality = "1080p", size = 1_400_000_000, group = "x1"),
            stream("p2p-1080-ntb", "Seeder", p2p = true, quality = "1080p", size = 1_600_000_000, group = "NTb"),
            stream("other-p2p", "Comet", p2p = true, quality = "1080p"),
        )
        order(streams, previous) shouldBe listOf(
            "p2p-1080-ntb",
            "p2p-1080-other",
            "p2p-720",
            "p2p-4k",
            "seeder-web",
            "castle",
            "other-p2p",
        )
        // A web stream before: the provider's web streams first, its torrents after them.
        val web = StreamTrait("Seeder", isP2p = false, resolution = 1080)
        order(streams, web).take(2) shouldBe listOf("seeder-web", "p2p-4k")
        // A provider with nothing for this episode: the order stays.
        order(streams, StreamTrait("Gone", isP2p = true)) shouldBe listOf(
            "castle",
            "seeder-web",
            "p2p-4k",
            "p2p-720",
            "p2p-1080-other",
            "p2p-1080-ntb",
            "other-p2p",
        )
    }

    @Test
    fun `the nearest size breaks ties`() {
        val previous = StreamTrait("Seeder", isP2p = true, resolution = 1080, sizeBytes = 2_000_000_000)
        val streams = listOf(
            stream("far", "Seeder", p2p = true, quality = "1080p", size = 5_000_000_000),
            stream("unknown", "Seeder", p2p = true, quality = "1080p"),
            stream("near", "Seeder", p2p = true, quality = "1080p", size = 2_100_000_000),
        )
        order(streams, previous) shouldBe listOf("near", "far", "unknown")
    }

    @Test
    fun `a torrent that can't fit is never preferred`() {
        val previous = StreamTrait("Seeder", isP2p = true, resolution = 2160)
        val gb = 1024L * 1024 * 1024
        val streams = listOf(
            stream("web", "Castle", quality = "1080p"),
            stream("big", "Seeder", p2p = true, quality = "2160p", size = 18 * gb),
            stream("small", "Seeder", p2p = true, quality = "1080p", size = 2 * gb),
        )
        order(streams, previous, free = 8 * gb) shouldBe listOf("small", "web", "big")
        TorrentSpace.fits(streams[2], 3 * gb) shouldBe true
        TorrentSpace.fits(streams[2], 3 * gb - 1) shouldBe false
        TorrentSpace.fits(streams[0], 0) shouldBe true
        TorrentSpace.fits(streams[1], null) shouldBe true
    }

    @Test
    fun `the trait of a played stream`() {
        val played = stream("a", "Seeder · P2P", p2p = true, quality = "1080p", size = 5, group = "NTb")
        StreamTrait.of(played) shouldBe StreamTrait("Seeder", isP2p = true, 1080, 5, "ntb")
        StreamTrait.of(stream("b", " ")) shouldBe null
    }

    @Test
    fun `a P2P start always gets the torrent deadline`() {
        P2PStartRule.deadlineMs(isP2p = true, webMs = 20_000) shouldBe 100_000
        P2PStartRule.deadlineMs(isP2p = true, webMs = 150_000) shouldBe 150_000
        P2PStartRule.deadlineMs(isP2p = false, webMs = 20_000) shouldBe 20_000
    }

    @Test
    fun `failures are classified`() {
        P2PFailure.classify("No peers found for this torrent") shouldBe P2PFailure.NO_PEERS
        P2PFailure.classify("The stream took too long to start") shouldBe P2PFailure.NO_PEERS
        P2PFailure.classify("Timed out") shouldBe P2PFailure.NO_PEERS
        P2PFailure.classify("Not enough free space for this video (18.0 GB, 8.1 GB free).") shouldBe
            P2PFailure.NO_SPACE
        P2PFailure.classify("Needs a VPN") shouldBe P2PFailure.BLOCKED
        P2PFailure.classify("Torrent streaming is off") shouldBe P2PFailure.BLOCKED
        P2PFailure.classify("Torrent streaming isn't available on this device") shouldBe P2PFailure.BLOCKED
        P2PFailure.classify("This torrent has no video file") shouldBe P2PFailure.OTHER
        P2PFailure.classify(null) shouldBe P2PFailure.OTHER
    }

    /** No peers: the same torrent again, then the next Seeder one, at most 3 Seeder torrents, then others. */
    @Test
    fun `retry then the next torrent of the same add-on with a limit`() {
        val candidates = listOf("a", "b", "c", "d").map { P2PCandidate(it, "Seeder") } +
            P2PCandidate("comet", "Comet")
        var attempts = P2PAttempts().didStart("a", "Seeder")
        fun step(key: String, failure: P2PFailure = P2PFailure.NO_PEERS) =
            P2PRetryRule.step(key, "Seeder", failure, attempts, candidates)

        step("a") shouldBe P2PRetryStep.Retry("a")
        attempts = attempts.didRetry("a")
        step("a") shouldBe P2PRetryStep.Next("b")
        attempts = attempts.didStart("b", "Seeder")
        // One retry per episode.
        step("b") shouldBe P2PRetryStep.Next("c")
        attempts = attempts.didStart("c", "Seeder").didStart("c", "Seeder")
        attempts.started["Seeder"] shouldBe listOf("a", "b", "c")
        // 3 Seeder torrents tried: other sources.
        step("c") shouldBe P2PRetryStep.FallBack
    }

    @Test
    fun `no space skips the retry and torrents that don't fit`() {
        val candidates = listOf(
            P2PCandidate("big", "Seeder", fits = false),
            P2PCandidate("huge", "Seeder", fits = false),
            P2PCandidate("small", "Seeder"),
        )
        val attempts = P2PAttempts().didStart("big", "Seeder")
        P2PRetryRule.step("big", "Seeder", P2PFailure.NO_SPACE, attempts, candidates) shouldBe
            P2PRetryStep.Next("small")
    }

    @Test
    fun `blocked or exhausted falls back`() {
        val candidates = listOf(
            P2PCandidate("a", "Seeder", tried = true),
            P2PCandidate("b", "Seeder", tried = true),
            P2PCandidate("x", "Comet"),
        )
        var attempts = P2PAttempts().didStart("a", "Seeder")
        P2PRetryRule.step("a", "Seeder", P2PFailure.BLOCKED, attempts, candidates) shouldBe P2PRetryStep.FallBack
        attempts = attempts.didRetry("a").didStart("b", "Seeder")
        // Nothing left from Seeder (the other add-on's torrent isn't started on its own).
        P2PRetryRule.step("b", "Seeder", P2PFailure.OTHER, attempts, candidates) shouldBe P2PRetryStep.FallBack
    }
}
