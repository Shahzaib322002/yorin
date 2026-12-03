package mihon.feature.media.core

/**
 * Sub or dub for an anime title: which streams match the choice, how a source's episode address carries it, which
 * audio track of a multi-audio stream to start with, and when to tell the viewer the choice isn't there. Same rules
 * as iOS `SubDubChoice`.
 */
object SubDubChoice {

    // region Streams

    /**
     * The stream's kind as the viewer would read it. Sources that don't tag their streams come out as `sub` (the
     * host's default), so a label that says "dub" wins over `sub` and `unknown`; an explicit `dub` or `raw` stays.
     */
    fun effectiveKind(stream: MediaStream): StreamKind {
        if (stream.kind == StreamKind.DUB || stream.kind == StreamKind.RAW) return stream.kind
        val text = labelText(stream)
        if (!isMultiAudio(stream) && containsWord(text, DUB_WORDS)) return StreamKind.DUB
        if (stream.kind == StreamKind.UNKNOWN && containsWord(text, SUB_WORDS)) return StreamKind.SUB
        return stream.kind
    }

    /** Streams that carry both the original and a dubbed audio track ("Dual audio", "Multi-Audio"). */
    fun isMultiAudio(stream: MediaStream): Boolean {
        val text = labelText(stream)
        return MULTI_AUDIO.any { it in text }
    }

    /** How well a stream fits [wanted]: 0 matches, 1 carries both audios, 2 can't tell, 3 is the other kind. */
    fun matchRank(stream: MediaStream, wanted: StreamKind?): Int {
        if (wanted != StreamKind.SUB && wanted != StreamKind.DUB) return 0
        val kind = effectiveKind(stream)
        return when {
            kind == wanted -> 0
            isMultiAudio(stream) -> 1
            kind == StreamKind.UNKNOWN -> 2
            else -> 3
        }
    }

    /** The sub and dub kinds a list offers (multi-audio streams offer both), in that order. */
    fun offeredKinds(streams: List<MediaStream>): List<StreamKind> {
        var sub = false
        var dub = false
        for (stream in streams) {
            if (isMultiAudio(stream)) {
                sub = true
                dub = true
                continue
            }
            when (effectiveKind(stream)) {
                StreamKind.SUB -> sub = true
                StreamKind.DUB -> dub = true
                else -> Unit
            }
        }
        return listOfNotNull(StreamKind.SUB.takeIf { sub }, StreamKind.DUB.takeIf { dub })
    }

    // endregion

    // region Episode addresses

    /**
     * Some sources put the category first in the episode address (`example://sub/123/4`) and read
     * it from there, not from the call's options. Rewrites that segment to [kind]; other addresses stay.
     */
    fun episodeUrl(url: String, kind: StreamKind?): String {
        if (kind != StreamKind.SUB && kind != StreamKind.DUB) return url
        val split = url.indexOf("://")
        if (split <= 0) return url
        val scheme = url.substring(0, split)
        if (scheme.lowercase() in WEB_SCHEMES) return url
        val rest = url.substring(split + 3)
        val segment = rest.substringBefore('/')
        if (segment.lowercase() !in setOf("sub", "dub") || rest.length == segment.length) return url
        return "$scheme://${kind.raw}${rest.substring(segment.length)}"
    }

    /** Whether two episode addresses name the same episode, whichever kind they carry. */
    fun sameEpisode(lhs: String, rhs: String): Boolean =
        episodeUrl(lhs, StreamKind.SUB) == episodeUrl(rhs, StreamKind.SUB)

    /** The source category for a kind: "sub", "dub" or null. */
    fun category(kind: StreamKind?): String? = when (kind) {
        StreamKind.SUB -> "sub"
        StreamKind.DUB -> "dub"
        else -> null
    }

    // endregion

    // region Fallback

    /**
     * The kind that plays instead when [stream] isn't the kind the viewer chose, for "Dub not available for this
     * episode, playing Sub"; null when it matches, carries both audios, or its kind can't be told.
     */
    fun fallbackKind(wanted: StreamKind?, stream: MediaStream?): StreamKind? {
        if ((wanted != StreamKind.SUB && wanted != StreamKind.DUB) || stream == null) return null
        if (matchRank(stream, wanted) != 3) return null
        return effectiveKind(stream)
    }

    // endregion

    // region Audio tracks

    /** An audio track of the loaded stream (an ExoPlayer audio group). */
    data class AudioTrack(val id: String, val language: String?, val name: String)

    /**
     * The audio track that fits the choice, null to keep the stream's. Dub: the first dub language that is there
     * (default English), else any track that isn't the original language. Sub: the original language (Japanese).
     */
    fun audioTrack(
        tracks: List<AudioTrack>,
        kind: StreamKind?,
        dubLanguages: List<String> = listOf("en"),
        originalLanguage: String = "ja",
    ): String? {
        if (tracks.size < 2) return null
        return when (kind) {
            StreamKind.DUB -> {
                for (lang in dubLanguages + "en") {
                    if (MediaLanguage.matches(lang, originalLanguage)) continue
                    tracks.firstOrNull { isLanguage(it, lang) }?.let { return it.id }
                }
                tracks.firstOrNull { containsWord(it.name.lowercase(), setOf("dub", "dubbed")) }?.let { return it.id }
                if (tracks.none { isLanguage(it, originalLanguage) }) return null
                tracks.firstOrNull { !isLanguage(it, originalLanguage) && !it.language.isNullOrEmpty() }?.id
            }
            StreamKind.SUB -> tracks.firstOrNull { isLanguage(it, originalLanguage) }?.id
            else -> null
        }
    }

    /** Whether the tracks hold both the original language and another one: the stream itself can switch. */
    fun tracksOfferBoth(tracks: List<AudioTrack>, originalLanguage: String = "ja"): Boolean {
        val original = tracks.any { isLanguage(it, originalLanguage) }
        val other = tracks.any { track ->
            !isLanguage(track, originalLanguage) && !track.language.isNullOrEmpty() && track.language != "und"
        }
        return original && other
    }

    /** The kind an audio track stands for: the original language is sub, anything else known is dub. */
    fun kindOf(track: AudioTrack, originalLanguage: String = "ja"): StreamKind? {
        if (isLanguage(track, originalLanguage)) return StreamKind.SUB
        val lang = track.language
        return if (lang.isNullOrEmpty() || lang == "und") null else StreamKind.DUB
    }

    internal fun isLanguage(track: AudioTrack, lang: String): Boolean {
        if (MediaLanguage.matches(track.language, lang)) return true
        val name = MediaLanguage.displayName(lang).lowercase()
        return name in track.name.lowercase()
    }

    // endregion

    private val DUB_WORDS = setOf("dub", "dubbed", "dubs")
    private val SUB_WORDS = setOf("sub", "subbed", "softsub", "hardsub", "subs")
    private val MULTI_AUDIO = listOf(
        "dual audio",
        "dual-audio",
        "multi audio",
        "multi-audio",
        "dual aud",
        "multiaudio",
        "dualaudio",
    )
    private val WEB_SCHEMES = setOf("http", "https", "file", "content")

    private fun labelText(stream: MediaStream): String =
        listOfNotNull(stream.label, stream.quality).joinToString(" ").lowercase()

    /** Whole-word match, so "subway" or "dubai" don't count. */
    internal fun containsWord(text: String, words: Set<String>): Boolean =
        text.split(Regex("[^\\p{L}]+")).any { it in words }
}

/**
 * What the player's centre button shows. The spinner is for "you asked to play and it is coming": a paused player (or
 * one whose playback nobody asked for yet) always shows Play, whatever the engine is still loading.
 */
object PlayButtonLogic {
    fun showsSpinner(playRequested: Boolean, opening: Boolean, buffering: Boolean, finished: Boolean): Boolean =
        playRequested && !finished && (opening || buffering)
}
