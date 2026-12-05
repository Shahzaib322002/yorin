package mihon.feature.media.core

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class CustomSubtitleFileTest {

    private val srt = "1\n00:00:01,000 --> 00:00:02,500\nHello\n\n2\n00:00:03,000 --> 00:00:04,000\nWorld\n"

    private fun zip(vararg entries: Pair<String, String>): ByteArray {
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zip ->
            entries.forEach { (name, text) ->
                zip.putNextEntry(ZipEntry(name))
                zip.write(text.encodeToByteArray())
                zip.closeEntry()
            }
        }
        return out.toByteArray()
    }

    @Test
    fun `plain files parse by their content`() {
        val document = CustomSubtitleFile.parse(srt.encodeToByteArray())!!
        document.format shouldBe SubtitleFormat.SRT
        document.cues.map { it.text } shouldBe listOf("Hello", "World")
        CustomSubtitleFile.parse("WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n".encodeToByteArray())!!.format shouldBe
            SubtitleFormat.VTT
    }

    @Test
    fun `a zip gives its first subtitle file`() {
        val document = CustomSubtitleFile.parse(zip("readme.txt" to "not this", "movie.en.srt" to srt))!!
        document.cues.size shouldBe 2
    }

    @Test
    fun `files without subtitles are refused`() {
        CustomSubtitleFile.parse(zip("cover.jpg" to "jpeg")) shouldBe null
        CustomSubtitleFile.parse("just some text".encodeToByteArray()) shouldBe null
    }

    @Test
    fun `MicroDVD frames become times at the file's frame rate`() {
        val sub = "{1}{1}25.000\n{25}{50}Hello|{y:i}there\n{100}{125}Bye\n"
        val document = CustomSubtitleFile.parse(sub.encodeToByteArray())!!
        document.format shouldBe SubtitleFormat.MICRODVD
        document.cues shouldBe listOf(
            SubtitleCue(1000, 2000, "Hello\n<i>there</i>"),
            SubtitleCue(4000, 5000, "Bye"),
        )
    }

    @Test
    fun `MicroDVD without a frame rate line assumes 23_976`() {
        val document = SubtitleParser.parse("{0}{24}One\n")
        document.cues.single().endMs shouldBe 1001
    }

    @Test
    fun `labels name the file`() {
        CustomSubtitleFile.label("Movie.en.srt") shouldBe "Custom · Movie.en.srt"
    }
}
