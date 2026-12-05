package mihon.feature.media.core

enum class SubtitleFormat(val raw: String) {
    SRT("srt"),
    VTT("vtt"),
    ASS("ass"),

    /** MicroDVD `.sub`: `{start frame}{end frame}text`. */
    MICRODVD("sub"),
}

/**
 * One cue. [text] keeps only `<i>` and `<b>` markup, lines separated by `\n`. [top] is set by `{\an7-9}`, legacy
 * `{\a5-7}` or a WebVTT `line:` setting in the upper half.
 */
data class SubtitleCue(
    val startMs: Long,
    val endMs: Long,
    val text: String,
    val top: Boolean = false,
)

/** [cues] are sorted by start time; cues with equal starts keep file order. */
data class SubtitleDocument(
    val format: SubtitleFormat,
    val cues: List<SubtitleCue>,
)

/** SRT, WebVTT and ASS/SSA (basics) parsing. Cues without text are dropped. */
object SubtitleParser {
    fun parse(bytes: ByteArray): SubtitleDocument = parse(SubtitleEncoding.decode(bytes))

    fun parse(raw: String): SubtitleDocument {
        val text = normalizeNewlines(raw)
        val format = detectFormat(text)
        val cues = when (format) {
            SubtitleFormat.ASS -> AssParser.parse(text)
            SubtitleFormat.SRT, SubtitleFormat.VTT -> parseBlocks(text, isVtt = format == SubtitleFormat.VTT)
            SubtitleFormat.MICRODVD -> MicroDvdParser.parse(text)
        }
        return SubtitleDocument(format, cues.sortedBy { it.startMs })
    }

    fun detectFormat(text: String): SubtitleFormat {
        val head = text.trimStart { it == '﻿' || it.isWhitespace() }
        if (head.startsWith("WEBVTT")) return SubtitleFormat.VTT
        val lower = text.lowercase()
        if ("[script info]" in lower || "[events]" in lower) return SubtitleFormat.ASS
        if (MicroDvdParser.LINE.containsMatchIn(head.substringBefore('\n'))) return SubtitleFormat.MICRODVD
        return SubtitleFormat.SRT
    }

    private fun parseBlocks(text: String, isVtt: Boolean): List<SubtitleCue> {
        val offset = if (isVtt) timestampMapOffset(text) else 0L
        val cues = mutableListOf<SubtitleCue>()
        val block = mutableListOf<String>()
        fun flush() {
            val lines = block.toList()
            block.clear()
            val timing = lines.indexOfFirst { "-->" in it }
            if (timing < 0) return
            val first = lines.first()
            if (isVtt && (first.startsWith("NOTE") || first.startsWith("STYLE") || first.startsWith("REGION"))) return
            val parts = lines[timing].split("-->")
            val start = parseTimestamp(parts[0].trim()) ?: return
            val right = parts[1].split(' ', '\t').filter { it.isNotEmpty() }
            val end = right.firstOrNull()?.let(::parseTimestamp) ?: return
            val settings = right.drop(1)
            val (cleaned, braceTop) = cleanMarkup(lines.drop(timing + 1).joinToString("\n"))
            val top = if (isVtt) vttLineIsTop(settings) ?: braceTop else braceTop
            if (cleaned.isEmpty()) return
            cues += SubtitleCue(start + offset, end + offset, cleaned, top)
        }
        for (line in text.split('\n')) {
            if (line.all { it.isWhitespace() }) flush() else block += line
        }
        flush()
        return cues
    }

    /**
     * `X-TIMESTAMP-MAP=MPEGTS:<90 kHz ticks>,LOCAL:<timestamp>` (either order) shifts every cue by
     * `MPEGTS / 90 - LOCAL` milliseconds.
     */
    internal fun timestampMapOffset(text: String): Long {
        val line = text.split('\n').firstOrNull { it.startsWith("X-TIMESTAMP-MAP=") } ?: return 0
        var mpegts = 0L
        var local = 0L
        for (pair in line.removePrefix("X-TIMESTAMP-MAP=").split(',')) {
            val trimmed = pair.trim()
            if (trimmed.startsWith("MPEGTS:")) {
                mpegts = trimmed.removePrefix("MPEGTS:").toLongOrNull() ?: 0
            } else if (trimmed.startsWith("LOCAL:")) {
                local = parseTimestamp(trimmed.removePrefix("LOCAL:")) ?: 0
            }
        }
        return mpegts / 90 - local
    }

    /** `line:N` counts from the top when N ≥ 0; `line:P%` is top when P < 50. */
    internal fun vttLineIsTop(settings: List<String>): Boolean? {
        val setting = settings.firstOrNull { it.startsWith("line:") } ?: return null
        val value = setting.removePrefix("line:").substringBefore(',')
        if (value.endsWith("%")) return value.dropLast(1).toDoubleOrNull()?.let { it < 50 }
        return value.toDoubleOrNull()?.let { it >= 0 }
    }

    /** `[[h:]m:]s[.,]fff` → milliseconds. The fraction is read as a decimal (`.5` is 500 ms, `.05` is 50 ms). */
    internal fun parseTimestamp(raw: String): Long? {
        val parts = raw.split(':')
        if (parts.size !in 2..3) return null
        val secondsPart = parts.last()
        val sep = secondsPart.indexOfFirst { it == ',' || it == '.' }
        val seconds = digits(if (sep < 0) secondsPart else secondsPart.substring(0, sep)) ?: return null
        var millis = 0L
        if (sep >= 0) {
            millis = digits(secondsPart.substring(sep + 1).take(3).padEnd(3, '0')) ?: return null
        }
        val minutes = digits(parts[parts.size - 2]) ?: return null
        val hours = if (parts.size == 3) digits(parts[0]) ?: return null else 0L
        return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis
    }

    private fun digits(text: String): Long? =
        if (text.isNotEmpty() && text.all { it in '0'..'9' }) text.toLongOrNull() else null

    /**
     * Drops `{…}` override blocks (reading their alignment) and every HTML-ish tag except `<i>`/`<b>`, decodes the
     * common entities, trims each line and drops empty ones.
     */
    internal fun cleanMarkup(raw: String): Pair<String, Boolean> {
        var top = false
        val out = StringBuilder()
        var index = 0
        while (index < raw.length) {
            val char = raw[index]
            val close = when (char) {
                '{' -> raw.indexOf('}', index)
                '<' -> raw.indexOf('>', index)
                else -> -1
            }
            if (close >= 0) {
                val body = raw.substring(index + 1, close)
                if (char == '{') {
                    overrideAlignmentTop(body)?.let { top = it }
                } else {
                    out.append(keptTag(body))
                }
                index = close + 1
            } else {
                out.append(char)
                index++
            }
        }
        return tidyLines(decodeEntities(out.toString())) to top
    }

    private fun keptTag(body: String): String {
        val closing = body.startsWith("/")
        val name = body.removePrefix("/").takeWhile { it != '.' && it != ' ' && it != '\t' }.lowercase()
        if (name != "i" && name != "b") return ""
        return if (closing) "</$name>" else "<$name>"
    }

    private fun decodeEntities(text: String): String {
        if ('&' !in text) return text
        return text
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&apos;", "'")
            .replace("&nbsp;", " ")
            .replace("&lrm;", "")
            .replace("&rlm;", "")
            .replace("&amp;", "&")
    }

    /**
     * Reads `\anN` (top for 7–9) and legacy SSA `\aN` (top for 5–7) inside one override block. The last one wins;
     * null when the block sets no alignment.
     */
    internal fun overrideAlignmentTop(block: String): Boolean? {
        var result: Boolean? = null
        for ((name, value) in overrideTags(block)) {
            if (value == null) continue
            if (name == "an") result = value in 7..9
            if (name == "a") result = value in 5..7
        }
        return result
    }

    /** `\name<digits>` pairs in an override block (`\an8` → ("an", 8), `\pos(…)` → ("pos", null)). */
    internal fun overrideTags(block: String): List<Pair<String, Int?>> {
        val tags = mutableListOf<Pair<String, Int?>>()
        var index = block.indexOf('\\')
        while (index >= 0) {
            var cursor = index + 1
            val nameStart = cursor
            while (cursor < block.length && block[cursor].isAsciiLetter()) cursor++
            val name = block.substring(nameStart, cursor).lowercase()
            val digitStart = cursor
            while (cursor < block.length && block[cursor] in '0'..'9') cursor++
            tags += name to block.substring(digitStart, cursor).toIntOrNull()
            index = block.indexOf('\\', cursor)
        }
        return tags
    }

    private fun Char.isAsciiLetter() = this in 'a'..'z' || this in 'A'..'Z'

    internal fun tidyLines(text: String): String =
        text.split('\n').map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n")

    internal fun normalizeNewlines(text: String): String =
        text.replace("\r\n", "\n").replace('\r', '\n').removePrefix("﻿")
}

/** ASS/SSA `[Events]` reader: `Dialogue:` lines laid out by the section's `Format:` line. */
internal object AssParser {
    private val defaultFormat = listOf(
        "layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text",
    )

    fun parse(text: String): List<SubtitleCue> {
        var inEvents = false
        var format = defaultFormat
        val cues = mutableListOf<SubtitleCue>()
        for (rawLine in text.split('\n')) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            if (line.startsWith("[")) {
                inEvents = line.lowercase() == "[events]"
                continue
            }
            val colon = line.indexOf(':')
            if (!inEvents || colon < 0) continue
            val key = line.substring(0, colon).lowercase()
            val value = line.substring(colon + 1).trimStart(' ')
            if (key == "format") {
                format = value.split(',').map { it.trim().lowercase() }
            } else if (key == "dialogue") {
                dialogue(value, format)?.let { cues += it }
            }
        }
        return cues
    }

    private fun dialogue(value: String, format: List<String>): SubtitleCue? {
        val startIndex = format.indexOf("start")
        val endIndex = format.indexOf("end")
        val textIndex = format.indexOf("text")
        if (startIndex < 0 || endIndex < 0 || textIndex < 0) return null
        val fields = value.split(",", limit = format.size)
        if (fields.size != format.size) return null
        val start = SubtitleParser.parseTimestamp(fields[startIndex].trim()) ?: return null
        val end = SubtitleParser.parseTimestamp(fields[endIndex].trim()) ?: return null
        val (text, top) = cleanText(fields[textIndex])
        if (text.isEmpty()) return null
        return SubtitleCue(start, end, text, top)
    }

    /**
     * `\N` is a line break; `\n` and `\h` read as spaces. Override blocks are dropped after reading alignment and
     * drawing mode (`\p1` … `\p0` text is vector drawing, not words).
     */
    fun cleanText(raw: String): Pair<String, Boolean> {
        val out = StringBuilder()
        var top = false
        var drawing = false
        var index = 0
        while (index < raw.length) {
            val char = raw[index]
            val close = if (char == '{') raw.indexOf('}', index) else -1
            if (close >= 0) {
                val block = raw.substring(index + 1, close)
                SubtitleParser.overrideAlignmentTop(block)?.let { top = it }
                SubtitleParser.overrideTags(block).lastOrNull { it.first == "p" && it.second != null }
                    ?.let { drawing = (it.second ?: 0) > 0 }
                index = close + 1
            } else if (char == '\\' && index + 1 < raw.length && raw[index + 1] in "Nnh") {
                if (!drawing) out.append(if (raw[index + 1] == 'N') '\n' else ' ')
                index += 2
            } else {
                if (!drawing) out.append(char)
                index++
            }
        }
        return SubtitleParser.tidyLines(out.toString()) to top
    }
}

/**
 * MicroDVD: frame numbers instead of times. A first line `{1}{1}23.976` gives the frame rate; without it 23.976 is
 * assumed, the rate most of these files were made for. `|` breaks lines, `{y:i}` / `{y:b}` style a line.
 */
internal object MicroDvdParser {
    val LINE = Regex("""^\{(\d+)\}\{(\d*)\}(.*)$""")
    private const val DEFAULT_FPS = 23.976

    fun parse(text: String): List<SubtitleCue> {
        val lines = text.lines().map { it.trim() }.mapNotNull { LINE.matchEntire(it) }
        val first = lines.firstOrNull()
        val header = first?.groupValues?.get(3)?.trim()?.toDoubleOrNull()?.takeIf {
            it in 1.0..200.0 && first.groupValues[1].toLong() <= 1
        }
        val fps = header ?: DEFAULT_FPS
        return lines.drop(if (header != null) 1 else 0).mapNotNull { match ->
            val start = match.groupValues[1].toLong()
            val end = match.groupValues[2].toLongOrNull() ?: (start + (fps * 3).toLong())
            val body = match.groupValues[3].split('|').joinToString("\n") { line ->
                val styled = Regex("""^\{[yY]:([ib,]+)\}""").find(line)
                val plain = line.replace(Regex("""\{[^}]*\}"""), "").trim()
                when {
                    styled == null -> plain
                    'i' in styled.groupValues[1] -> "<i>$plain</i>"
                    else -> "<b>$plain</b>"
                }
            }
            val cleaned = SubtitleParser.tidyLines(body)
            if (cleaned.isEmpty()) return@mapNotNull null
            SubtitleCue((start * 1000 / fps).toLong(), (end * 1000 / fps).toLong(), cleaned)
        }
    }
}
