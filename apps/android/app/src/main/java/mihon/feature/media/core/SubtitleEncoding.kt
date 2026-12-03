package mihon.feature.media.core

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/**
 * Turns subtitle bytes into text: a BOM decides (UTF-8, UTF-16 LE/BE), then strict UTF-8, then Windows-1252, which
 * never fails. Windows-1252 is decoded from our own table (undefined bytes map to the same code point, as browsers
 * do) so both apps produce identical text.
 */
object SubtitleEncoding {
    fun decode(bytes: ByteArray): String {
        if (bytes.startsWith(0xEF, 0xBB, 0xBF)) {
            val rest = bytes.copyOfRange(3, bytes.size)
            return strictUtf8(rest) ?: decodeWindows1252(rest)
        }
        if (bytes.startsWith(0xFF, 0xFE)) return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
        if (bytes.startsWith(0xFE, 0xFF)) return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
        return strictUtf8(bytes) ?: decodeWindows1252(bytes)
    }

    private fun strictUtf8(bytes: ByteArray): String? = try {
        Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (_: CharacterCodingException) {
        null
    }

    internal fun decodeWindows1252(bytes: ByteArray): String = buildString(bytes.size) {
        for (byte in bytes) {
            val value = byte.toInt() and 0xFF
            append(if (value in 0x80..0x9F) CP1252_HIGH[value - 0x80] else value.toChar())
        }
    }

    private fun ByteArray.startsWith(vararg prefix: Int): Boolean =
        size >= prefix.size && prefix.indices.all { (this[it].toInt() and 0xFF) == prefix[it] }

    /** Code points for bytes 0x80–0x9F. */
    private val CP1252_HIGH = charArrayOf(
        '€', '\u0081', '‚', 'ƒ', '„', '…', '†', '‡',
        'ˆ', '‰', 'Š', '‹', 'Œ', '\u008D', 'Ž', '\u008F',
        '\u0090', '‘', '’', '“', '”', '•', '–', '—',
        '˜', '™', 'š', '›', 'œ', '\u009D', 'ž', 'Ÿ',
    )
}
