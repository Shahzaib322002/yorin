package mihon.feature.media.core

import java.net.URI
import kotlin.math.roundToLong

data class HLSVariant(
    val url: String,
    val bandwidth: Int,
    val averageBandwidth: Int? = null,
    val width: Int? = null,
    val height: Int? = null,
    val codecs: String? = null,
    val frameRate: Double? = null,
    val audioGroup: String? = null,
    val subtitleGroup: String? = null,
) {
    /** "1080p" from the resolution, else the bandwidth in kbps ("800 kbps"). */
    val qualityLabel: String
        get() = if (height != null) "${height}p" else "${(bandwidth / 1000.0).roundToLong()} kbps"
}

/** An `EXT-X-MEDIA` audio or subtitle rendition. [channels] is the leading count of `CHANNELS`, audio only. */
data class HLSRendition(
    val groupId: String,
    val name: String,
    val language: String?,
    val url: String?,
    val isDefault: Boolean,
    val autoselect: Boolean,
    val channels: Int?,
)

/** [isMaster] is false for a media playlist (no `EXT-X-STREAM-INF`); everything else is then empty. */
data class HLSMaster(
    val isMaster: Boolean,
    val variants: List<HLSVariant>,
    val audio: List<HLSRendition>,
    val subtitles: List<HLSRendition>,
)

/**
 * Reads an HLS master (multivariant) playlist: variants with their bandwidth, resolution and codecs, and the audio
 * and subtitle renditions. URIs are resolved against the playlist URL. I-frame playlists and closed captions are
 * ignored.
 */
object HLSMasterParser {
    fun parse(text: String, baseUrl: String): HLSMaster {
        val variants = mutableListOf<HLSVariant>()
        val audio = mutableListOf<HLSRendition>()
        val subtitles = mutableListOf<HLSRendition>()
        var pending: Map<String, String>? = null
        val lines = text.replace("\r\n", "\n").replace('\r', '\n').split('\n').map { it.trim() }
        for (line in lines) {
            if (line.isEmpty()) continue
            if (line.startsWith("#EXT-X-STREAM-INF:")) {
                pending = attributes(line.removePrefix("#EXT-X-STREAM-INF:"))
            } else if (line.startsWith("#EXT-X-MEDIA:")) {
                val attrs = attributes(line.removePrefix("#EXT-X-MEDIA:"))
                when (attrs["TYPE"]?.uppercase()) {
                    "AUDIO" -> audio += rendition(attrs, isAudio = true, baseUrl)
                    "SUBTITLES" -> subtitles += rendition(attrs, isAudio = false, baseUrl)
                }
            } else if (!line.startsWith("#") && pending != null) {
                variants += variant(pending, line, baseUrl)
                pending = null
            }
        }
        val isMaster = variants.isNotEmpty()
        return HLSMaster(
            isMaster = isMaster,
            variants = variants,
            audio = if (isMaster) audio else emptyList(),
            subtitles = if (isMaster) subtitles else emptyList(),
        )
    }

    private fun rendition(attrs: Map<String, String>, isAudio: Boolean, baseUrl: String) = HLSRendition(
        groupId = attrs["GROUP-ID"].orEmpty(),
        name = attrs["NAME"].orEmpty(),
        language = attrs["LANGUAGE"],
        url = attrs["URI"]?.let { resolve(it, baseUrl) },
        isDefault = attrs["DEFAULT"]?.uppercase() == "YES",
        autoselect = attrs["AUTOSELECT"]?.uppercase() == "YES",
        channels = if (isAudio) attrs["CHANNELS"]?.takeWhile { it in '0'..'9' }?.toIntOrNull() else null,
    )

    private fun variant(attrs: Map<String, String>, uri: String, baseUrl: String): HLSVariant {
        val resolution = attrs["RESOLUTION"]?.lowercase()?.split('x')?.mapNotNull { it.toIntOrNull() }.orEmpty()
        val hasResolution = resolution.size == 2
        return HLSVariant(
            url = resolve(uri, baseUrl),
            bandwidth = attrs["BANDWIDTH"]?.toIntOrNull() ?: 0,
            averageBandwidth = attrs["AVERAGE-BANDWIDTH"]?.toIntOrNull(),
            width = if (hasResolution) resolution[0] else null,
            height = if (hasResolution) resolution[1] else null,
            codecs = attrs["CODECS"],
            frameRate = attrs["FRAME-RATE"]?.toDoubleOrNull(),
            audioGroup = attrs["AUDIO"],
            subtitleGroup = attrs["SUBTITLES"],
        )
    }

    /** `KEY=value,KEY="quoted, value"` → map with quotes removed. */
    internal fun attributes(list: String): Map<String, String> {
        val result = mutableMapOf<String, String>()
        val key = StringBuilder()
        val value = StringBuilder()
        var readingKey = true
        var quoted = false
        fun commit() {
            val trimmedKey = key.trim().toString()
            if (trimmedKey.isNotEmpty()) result[trimmedKey] = value.toString()
            key.clear()
            value.clear()
            readingKey = true
        }
        for (char in list) {
            when {
                readingKey && char == '=' -> readingKey = false
                readingKey && char == ',' -> commit()
                readingKey -> key.append(char)
                char == '"' -> quoted = !quoted
                char == ',' && !quoted -> commit()
                else -> value.append(char)
            }
        }
        commit()
        return result
    }

    /** RFC 3986 reference resolution; the reference is returned unchanged when either side does not parse. */
    fun resolve(reference: String, base: String): String = try {
        URI(base).resolve(URI(reference)).toString()
    } catch (_: IllegalArgumentException) {
        reference
    } catch (_: java.net.URISyntaxException) {
        reference
    }
}
