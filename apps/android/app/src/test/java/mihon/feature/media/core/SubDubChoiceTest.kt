package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

class SubDubChoiceTest {

    private fun stream(label: String?, kind: StreamKind = StreamKind.UNKNOWN, url: String? = null) =
        MediaStream(url ?: "https://s.example/${label ?: "x"}.m3u8", label = label, kind = kind)

    @Test
    fun `reads dub from labels when the source did not tag`() {
        SubDubChoice.effectiveKind(stream("English Dub", StreamKind.SUB)) shouldBe StreamKind.DUB
        SubDubChoice.effectiveKind(stream("Server 2 [DUB]")) shouldBe StreamKind.DUB
        SubDubChoice.effectiveKind(stream("HD-1 Sub")) shouldBe StreamKind.SUB
        SubDubChoice.effectiveKind(stream("HD-1", StreamKind.SUB)) shouldBe StreamKind.SUB
        SubDubChoice.effectiveKind(stream("Dubai mirror")) shouldBe StreamKind.UNKNOWN
        SubDubChoice.effectiveKind(stream("Sub", StreamKind.DUB)) shouldBe StreamKind.DUB
        SubDubChoice.effectiveKind(stream("Dub", StreamKind.RAW)) shouldBe StreamKind.RAW
    }

    @Test
    fun `multi audio streams offer both`() {
        val dual = stream("1080p Dual Audio", StreamKind.SUB)
        SubDubChoice.isMultiAudio(dual) shouldBe true
        SubDubChoice.matchRank(dual, StreamKind.DUB) shouldBe 1
        SubDubChoice.offeredKinds(listOf(dual)) shouldBe listOf(StreamKind.SUB, StreamKind.DUB)
        SubDubChoice.offeredKinds(listOf(stream("A", StreamKind.SUB))) shouldBe listOf(StreamKind.SUB)
    }

    @Test
    fun `the chosen kind beats a remembered server`() {
        val streams = listOf(
            stream("HD-1", StreamKind.SUB, "https://s.example/1.m3u8"),
            stream("HD-2 Dub", StreamKind.SUB, "https://s.example/2.m3u8"),
        )
        val prefs = StreamPreferences(kind = StreamKind.DUB, rememberedLabel = "HD-1", supportsMkv = true)
        val ranked = StreamRanker.rank(streams, prefs).map { it.stream }
        ranked.first().label shouldBe "HD-2 Dub"
        StreamFailover.order(ranked, "HD-1", StreamKind.DUB) { false }.first().label shouldBe "HD-2 Dub"
        // Without a kind the remembered server still goes first.
        StreamFailover.order(ranked, "HD-1") { false }.first().label shouldBe "HD-1"
    }

    @Test
    fun `rewrites the category in episode addresses`() {
        SubDubChoice.episodeUrl("testmedia://sub/9227/1", StreamKind.DUB) shouldBe "testmedia://dub/9227/1"
        SubDubChoice.episodeUrl("othermedia://dub/a%2Cb/11/3", StreamKind.SUB) shouldBe "othermedia://sub/a%2Cb/11/3"
        SubDubChoice.episodeUrl("testmedia://sub/9227/1", null) shouldBe "testmedia://sub/9227/1"
        SubDubChoice.episodeUrl("https://sub/x", StreamKind.DUB) shouldBe "https://sub/x"
        SubDubChoice.episodeUrl("site://watch/12", StreamKind.DUB) shouldBe "site://watch/12"
        SubDubChoice.episodeUrl("site://sub", StreamKind.DUB) shouldBe "site://sub"
        SubDubChoice.sameEpisode("testmedia://dub/9227/1", "testmedia://sub/9227/1") shouldBe true
        SubDubChoice.sameEpisode("testmedia://dub/9227/1", "testmedia://sub/9227/2") shouldBe false
    }

    @Test
    fun `falls back only when the other kind plays`() {
        SubDubChoice.fallbackKind(StreamKind.DUB, stream("HD-1", StreamKind.SUB)) shouldBe StreamKind.SUB
        SubDubChoice.fallbackKind(StreamKind.DUB, stream("HD-1", StreamKind.DUB)) shouldBe null
        SubDubChoice.fallbackKind(StreamKind.DUB, stream("Dual Audio", StreamKind.SUB)) shouldBe null
        SubDubChoice.fallbackKind(StreamKind.DUB, stream("Server")) shouldBe null
        SubDubChoice.fallbackKind(null, stream("HD-1", StreamKind.SUB)) shouldBe null
    }

    private val tracks = listOf(
        SubDubChoice.AudioTrack("0", "jpn", "Japanese"),
        SubDubChoice.AudioTrack("1", "eng", "English"),
        SubDubChoice.AudioTrack("2", "spa", "Español"),
    )

    @Test
    fun `dub picks the preferred dub language`() {
        SubDubChoice.audioTrack(tracks, StreamKind.DUB) shouldBe "1"
        SubDubChoice.audioTrack(tracks, StreamKind.DUB, listOf("es")) shouldBe "2"
        SubDubChoice.audioTrack(tracks, StreamKind.DUB, listOf("fr")) shouldBe "1"
        SubDubChoice.audioTrack(listOf(tracks[0], tracks[2]), StreamKind.DUB) shouldBe "2"
        val named = listOf(
            SubDubChoice.AudioTrack("5", null, "Original"),
            SubDubChoice.AudioTrack("6", null, "English Dub"),
        )
        SubDubChoice.audioTrack(named, StreamKind.DUB) shouldBe "6"
    }

    @Test
    fun `sub picks the original audio`() {
        SubDubChoice.audioTrack(tracks, StreamKind.SUB) shouldBe "0"
        SubDubChoice.audioTrack(listOf(tracks[1], tracks[0]), StreamKind.SUB) shouldBe "0"
        SubDubChoice.audioTrack(listOf(tracks[1]), StreamKind.SUB) shouldBe null
        SubDubChoice.audioTrack(tracks, null) shouldBe null
    }

    @Test
    fun `tracks offer both only with the original and another`() {
        SubDubChoice.tracksOfferBoth(tracks) shouldBe true
        SubDubChoice.tracksOfferBoth(listOf(tracks[1], tracks[2])) shouldBe false
        SubDubChoice.tracksOfferBoth(listOf(tracks[0], SubDubChoice.AudioTrack("9", "und", "Track 2"))) shouldBe false
        SubDubChoice.kindOf(tracks[0]) shouldBe StreamKind.SUB
        SubDubChoice.kindOf(tracks[1]) shouldBe StreamKind.DUB
    }

    @Test
    fun `paused never spins`() {
        for (opening in listOf(true, false)) {
            for (buffering in listOf(true, false)) {
                PlayButtonLogic.showsSpinner(false, opening, buffering, finished = false) shouldBe false
            }
        }
        PlayButtonLogic.showsSpinner(true, opening = true, buffering = false, finished = false) shouldBe true
        PlayButtonLogic.showsSpinner(true, opening = false, buffering = true, finished = false) shouldBe true
        PlayButtonLogic.showsSpinner(true, opening = false, buffering = false, finished = false) shouldBe false
        PlayButtonLogic.showsSpinner(true, opening = true, buffering = true, finished = true) shouldBe false
    }
}
