package mihon.feature.media.ui.detail

import mihon.feature.media.core.MediaLanguage
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamPreferences
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.core.SubDubChoice
import mihon.feature.media.core.isP2pOffer

/**
 * The calmer stream picker (`docs/stream-picker.md`): filter chips, a Best match row and provider groups collapsed to
 * their best streams. Built over groups that grow as providers answer.
 */
object StreamPicker {
    /** Streams a collapsed group shows. */
    const val PREVIEW = 3

    /** A group with more streams than this (before filters) gets a search field. */
    const val SEARCH_FROM = 30

    enum class Quality { UHD, FHD, HD, OTHER }

    enum class Type { WEB, DEBRID, P2P }

    data class Selection(
        val qualities: Set<Quality> = emptySet(),
        val languages: Set<String> = emptySet(),
        val types: Set<Type> = emptySet(),
        val kinds: Set<StreamKind> = emptySet(),
    ) {
        val isEmpty: Boolean get() = qualities.isEmpty() && languages.isEmpty() && types.isEmpty() && kinds.isEmpty()

        fun toggle(quality: Quality) = copy(qualities = qualities.toggled(quality))

        fun toggle(language: String) = copy(languages = languages.toggled(language))

        fun toggle(type: Type) = copy(types = types.toggled(type))

        fun toggle(kind: StreamKind) = copy(kinds = kinds.toggled(kind))

        private fun <T> Set<T>.toggled(value: T) = if (value in this) this - value else this + value
    }

    /** The chip values present among the loaded streams; a facet with fewer than two values has none. */
    data class Facets(
        val qualities: List<Quality> = emptyList(),
        val languages: List<String> = emptyList(),
        val types: List<Type> = emptyList(),
        val kinds: List<StreamKind> = emptyList(),
    ) {
        val isEmpty: Boolean get() = qualities.isEmpty() && languages.isEmpty() && types.isEmpty() && kinds.isEmpty()
    }

    /** The rows a group draws: its preview, everything, or the streams its search finds. */
    data class Visible(
        val rows: List<MediaStream>,
        /** Streams passing the filters (and the search), the "Show all N". */
        val count: Int,
        /** Whether "Show all N" / "Show fewer" applies. */
        val expandable: Boolean,
        /** Whether the group gets a search field. */
        val searchable: Boolean,
    )

    fun quality(stream: MediaStream): Quality {
        val height = StreamRanker.qualityHeight(stream.quality)
            ?: StreamRanker.qualityHeight(stream.detail?.let(::qualityWord))
        val text = listOfNotNull(stream.quality, stream.detail).joinToString(" ").lowercase()
        return when {
            (height ?: 0) >= 2160 || UHD.containsMatchIn(text) -> Quality.UHD
            (height ?: 0) >= 1080 -> Quality.FHD
            (height ?: 0) >= 720 -> Quality.HD
            else -> Quality.OTHER
        }
    }

    private fun qualityWord(text: String) = QUALITY_WORD.find(text)?.value

    fun type(stream: MediaStream): Type = when {
        stream.debrid != null -> Type.DEBRID
        stream.torrent != null || stream.isP2pOffer -> Type.P2P
        DEBRID.containsMatchIn(listOfNotNull(stream.label, stream.detail).joinToString(" ")) -> Type.DEBRID
        else -> Type.WEB
    }

    /** The audio and subtitle languages the stream names, as display names. */
    fun languages(stream: MediaStream): Set<String> =
        (listOfNotNull(stream.audioLang) + stream.subtitles.mapNotNull { it.lang })
            .filter { it.isNotBlank() }
            .map(MediaLanguage::displayName)
            .toSet()

    /** Sub, Dub or both ("Dual audio"); empty when the stream doesn't say. */
    fun kinds(stream: MediaStream): Set<StreamKind> {
        // The release line counts too ("Dual Audio", "English Dub"), as in add-on streams' release kinds.
        val read = stream.copy(label = listOfNotNull(stream.label, stream.detail).joinToString(" "))
        return kindsOf(read)
    }

    private fun kindsOf(stream: MediaStream): Set<StreamKind> = when {
        SubDubChoice.isMultiAudio(stream) -> setOf(StreamKind.SUB, StreamKind.DUB)
        else -> when (SubDubChoice.effectiveKind(stream)) {
            StreamKind.SUB -> setOf(StreamKind.SUB)
            StreamKind.DUB -> setOf(StreamKind.DUB)
            else -> emptySet()
        }
    }

    fun facets(streams: List<MediaStream>, anime: Boolean): Facets {
        val languageCounts = streams.flatMap(::languages).groupingBy { it }.eachCount()
        fun <T> atLeastTwo(values: List<T>) = values.takeIf { it.size >= 2 }.orEmpty()
        return Facets(
            qualities = atLeastTwo(Quality.entries.filter { q -> streams.any { quality(it) == q } }),
            languages = atLeastTwo(
                languageCounts.entries.sortedWith(compareBy({ -it.value }, { it.key })).map { it.key },
            ),
            types = atLeastTwo(Type.entries.filter { t -> streams.any { type(it) == t } }),
            kinds = if (anime) {
                atLeastTwo(listOf(StreamKind.SUB, StreamKind.DUB).filter { k -> streams.any { k in kinds(it) } })
            } else {
                emptyList()
            },
        )
    }

    /** Within a facet any selected value matches; across facets all must. */
    fun matches(stream: MediaStream, selection: Selection): Boolean =
        (selection.qualities.isEmpty() || quality(stream) in selection.qualities) &&
            (selection.types.isEmpty() || type(stream) in selection.types) &&
            (selection.languages.isEmpty() || languages(stream).any { it in selection.languages }) &&
            (selection.kinds.isEmpty() || kinds(stream).any { it in selection.kinds })

    fun filter(streams: List<MediaStream>, selection: Selection): List<MediaStream> =
        if (selection.isEmpty) streams else streams.filter { matches(it, selection) }

    /** Every word of [query] in the stream's text (name, release line, quality, server, file name). */
    fun matchesQuery(stream: MediaStream, query: String): Boolean {
        val words = query.lowercase().split(' ').filter(String::isNotBlank)
        if (words.isEmpty()) return true
        val text = listOfNotNull(stream.label, stream.detail, stream.quality, stream.file?.filename, stream.audioLang)
            .joinToString(" ")
            .lowercase()
        return words.all { it in text }
    }

    fun visible(
        streams: List<MediaStream>,
        selection: Selection,
        expanded: Boolean,
        query: String,
    ): Visible {
        val searchable = streams.size > SEARCH_FROM
        val filtered = filter(streams, selection)
            .let { list -> if (searchable && expanded) list.filter { matchesQuery(it, query) } else list }
        return Visible(
            rows = if (expanded) filtered else filtered.take(PREVIEW),
            count = filtered.size,
            expandable = filtered.size > PREVIEW,
            searchable = searchable,
        )
    }

    /**
     * Play's order over every loaded stream: the ranker for the title's Sub/Dub choice, then listed torrents after
     * every web and debrid stream, as the player orders them.
     */
    fun playOrder(streams: List<MediaStream>, kind: StreamKind?): List<MediaStream> {
        val ranked = StreamRanker.rank(streams, StreamPreferences(kind = kind, supportsMkv = true)).map { it.stream }
        val (offers, rest) = ranked.partition { it.isP2pOffer }
        return rest + offers
    }

    /**
     * The stream Play would pick among the loaded streams that pass the filters. Never a torrent (torrents only play
     * when picked), so it settles on a web or debrid stream as providers answer.
     */
    fun bestMatch(groups: List<List<MediaStream>>, selection: Selection, kind: StreamKind?): MediaStream? =
        playOrder(filter(groups.flatten(), selection), kind).firstOrNull { !it.isP2pOffer }

    /**
     * "Continue with [source]": the stream Play would pick among [source]'s loaded streams (the add-on, source or
     * server the user last picked for this title), or null while it has none.
     */
    fun continueWith(streams: List<MediaStream>, source: String?, kind: StreamKind?): MediaStream? {
        if (source.isNullOrBlank()) return null
        return playOrder(streams.filter { StreamGroups.provider(it) == source }, kind).firstOrNull()
    }

    private val UHD = Regex("""\b(4k|uhd|2160p)\b""")
    private val QUALITY_WORD = Regex("""(?i)\b(2160|1440|1080|720|576|480|360)p\b""")
    private val DEBRID = Regex(
        """(?i)\[(RD|AD|PM|DL|ED|OC|PD|TB)\+?]|real-?debrid|alldebrid|premiumize|debrid-?link|torbox|⚡""",
    )
}
