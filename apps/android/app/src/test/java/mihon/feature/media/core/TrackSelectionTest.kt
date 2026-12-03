package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.TrackSelection.Candidate
import mihon.feature.media.core.TrackSelection.SubtitlePick
import org.junit.jupiter.api.Test

class TrackSelectionTest {

    private val tracks = listOf(
        Candidate("Spanish", "es"),
        Candidate("English", "eng"),
        Candidate("Português (Brasil)", null),
        Candidate("Japanese", "ja"),
    )

    @Test
    fun `memory wins, then preferred languages in order, then the first track`() {
        TrackSelection.pickSubtitle(tracks, remembered = "ja", preferred = listOf("en"), dub = false) shouldBe
            SubtitlePick(3, false)
        TrackSelection.pickSubtitle(tracks, remembered = null, preferred = listOf("fr", "en"), dub = false) shouldBe
            SubtitlePick(1, false)
        TrackSelection.pickSubtitle(tracks, remembered = null, preferred = listOf("de"), dub = false) shouldBe
            SubtitlePick(0, true)
        TrackSelection.pickSubtitle(tracks, remembered = null, preferred = emptyList(), dub = false) shouldBe
            SubtitlePick(0, false)
    }

    @Test
    fun `a remembered language the stream lacks falls back to the preferences`() {
        TrackSelection.pickSubtitle(tracks, remembered = "ko", preferred = listOf("es"), dub = false) shouldBe
            SubtitlePick(0, false)
    }

    @Test
    fun `off and dubs start without subtitles`() {
        TrackSelection.pickSubtitle(tracks, TrackSelection.OFF, listOf("en"), dub = false) shouldBe
            SubtitlePick(-1, false)
        TrackSelection.pickSubtitle(tracks, "en", listOf("en"), dub = true) shouldBe SubtitlePick(-1, false)
    }

    @Test
    fun `no tracks reports the missing language so OpenSubtitles can fill in`() {
        TrackSelection.pickSubtitle(emptyList(), null, listOf("en"), dub = false) shouldBe SubtitlePick(-1, true)
    }

    @Test
    fun `labels match when the code is missing, and memory keys prefer codes`() {
        TrackSelection.matches(Candidate("English [CC]", null), "en") shouldBe true
        TrackSelection.matches(Candidate("Português (Brasil)", null), "Português (Brasil)") shouldBe true
        TrackSelection.matches(Candidate("Track 1", null), "xx") shouldBe false
        TrackSelection.memoryKey(Candidate("English", "eng")) shouldBe "eng"
        TrackSelection.memoryKey(Candidate("Português (Brasil)", null)) shouldBe "Português (Brasil)"
    }

    @Test
    fun `audio follows memory, then the preferred language, only when there is a choice`() {
        val audio = listOf("0:0" to Candidate("Japanese", "ja"), "1:0" to Candidate("English", "en"))
        TrackSelection.pickAudio(audio, remembered = "en", preferred = "ja") shouldBe "1:0"
        TrackSelection.pickAudio(audio, remembered = null, preferred = "ja") shouldBe "0:0"
        TrackSelection.pickAudio(audio, remembered = null, preferred = null) shouldBe null
        TrackSelection.pickAudio(audio.take(1), remembered = "ja", preferred = null) shouldBe null
    }
}
