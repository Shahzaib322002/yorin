package mihon.feature.media.core

import java.io.ByteArrayInputStream
import java.util.zip.ZipInputStream

/** A subtitle file the viewer loads during playback: .srt, .ass/.ssa, .vtt, MicroDVD .sub, or a .zip holding one. */
object CustomSubtitleFile {
    val EXTENSIONS = setOf("srt", "ass", "ssa", "vtt", "sub")

    /** Wider than [EXTENSIONS]: some file managers report subtitles as text or octet-stream. */
    val MIME_TYPES = arrayOf(
        "application/x-subrip",
        "text/x-ssa",
        "text/vtt",
        "text/plain",
        "application/zip",
        "application/octet-stream",
        "*/*",
    )

    /** The file's cues, or null when it holds none (not a subtitle file, or a zip without one). */
    fun parse(bytes: ByteArray): SubtitleDocument? {
        val content = if (isZip(bytes)) unzip(bytes) ?: return null else bytes
        // The parser decides the format by content, so a misnamed file still loads.
        return SubtitleParser.parse(content).takeIf { it.cues.isNotEmpty() }
    }

    /** "Custom · Movie.en.srt". */
    fun label(fileName: String): String = "Custom · $fileName"

    private fun isZip(bytes: ByteArray) =
        bytes.size > 4 && bytes[0] == 'P'.code.toByte() && bytes[1] == 'K'.code.toByte()

    /** The first subtitle file in the archive (by extension); null for one past [MAX_BYTES]. */
    private fun unzip(bytes: ByteArray): ByteArray? = ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
        generateSequence { zip.nextEntry }.forEach { entry ->
            val extension = entry.name.substringAfterLast('.', "").lowercase()
            if (!entry.isDirectory && extension in EXTENSIONS) {
                val out = zip.readBytes()
                return out.takeIf { it.isNotEmpty() && it.size <= MAX_BYTES }
            }
        }
        null
    }

    private const val MAX_BYTES = 8 * 1024 * 1024
}
