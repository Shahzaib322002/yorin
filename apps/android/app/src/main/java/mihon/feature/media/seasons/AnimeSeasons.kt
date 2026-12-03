package mihon.feature.media.seasons

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/**
 * One AniList entry as the season walk sees it. [edges] is null while the entry's relations are unknown (a leaf of a
 * nested response), empty when AniList says it has none.
 */
data class AnimeFranchiseNode(
    val id: Long,
    val malId: Long? = null,
    val type: String? = null,
    val format: String? = null,
    val status: String? = null,
    val episodes: Int? = null,
    val year: Int? = null,
    val startYear: Int? = null,
    val startMonth: Int? = null,
    val startDay: Int? = null,
    val romaji: String? = null,
    val english: String? = null,
    val synonyms: List<String> = emptyList(),
    val cover: String? = null,
    val edges: List<Edge>? = null,
) {
    data class Edge(val relation: String, val target: Long)

    val title: String get() = romaji ?: english ?: "#$id"
}

/** The franchise graph built up over the walk's rounds (docs/anime-seasons.md, section 1). */
class AnimeFranchiseGraph {
    private val _nodes = mutableMapOf<Long, AnimeFranchiseNode>()
    val nodes: Map<Long, AnimeFranchiseNode> get() = _nodes

    /** Adds one round's response. False when it isn't a usable answer (GraphQL errors, no `Page`). */
    fun merge(response: String): Boolean {
        val root = try {
            Json.parseToJsonElement(response) as? JsonObject
        } catch (_: IllegalArgumentException) {
            null
        } ?: return false
        val page = (root["data"] as? JsonObject)?.get("Page") as? JsonObject ?: return false
        val media = page["media"] as? JsonArray ?: return false
        media.forEach { (it as? JsonObject)?.let(::visit) }
        return true
    }

    private fun visit(item: JsonObject) {
        val id = item.long("id") ?: return
        val relations = item["relations"] as? JsonObject
        if (relations != null) {
            val edgeItems = (relations["edges"] as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }
            // The first expanded copy wins; a leaf copy never replaces it.
            if (_nodes[id]?.edges == null) {
                _nodes[id] = node(item, id).copy(
                    edges = edgeItems.mapNotNull { edge ->
                        val target = (edge["node"] as? JsonObject)?.long("id") ?: return@mapNotNull null
                        AnimeFranchiseNode.Edge(edge.str("relationType") ?: "OTHER", target)
                    },
                )
            }
            edgeItems.forEach { edge -> (edge["node"] as? JsonObject)?.let(::visit) }
        } else if (_nodes[id] == null) {
            _nodes[id] = node(item, id)
        }
    }

    /**
     * Every entry reachable from [current] over PREQUEL/SEQUEL edges (both ways, anime only, [maxHops] at most), with
     * its signed position (+1 per sequel step, -1 per prequel step).
     */
    fun walk(current: Long, maxHops: Int = MAX_HOPS): Map<Long, Int> {
        if (_nodes[current] == null) return emptyMap()
        val position = mutableMapOf(current to 0)
        val hops = mutableMapOf(current to 0)
        val queue = ArrayDeque(listOf(current))
        while (queue.isNotEmpty()) {
            val id = queue.removeFirst()
            val edges = _nodes[id]?.edges ?: continue
            val hop = hops[id] ?: continue
            if (hop >= maxHops) continue
            for (edge in edges) {
                val step = when (edge.relation) {
                    "SEQUEL" -> 1
                    "PREQUEL" -> -1
                    else -> continue
                }
                if (edge.target in hops) continue
                val target = _nodes[edge.target] ?: continue
                if (target.type != null && target.type != "ANIME") continue
                hops[edge.target] = hop + 1
                position[edge.target] = (position[id] ?: 0) + step
                queue.addLast(edge.target)
            }
        }
        return position
    }

    /** The ids the next round asks for: reached entries whose relations are still unknown. */
    fun frontier(current: Long): List<Long> {
        val node = _nodes[current] ?: return listOf(current)
        if (node.edges == null) return listOf(current)
        return walk(current).keys.filter { _nodes[it]?.edges == null }.sorted()
    }

    companion object {
        const val MAX_HOPS = 12
        const val MAX_ROUNDS = 6

        /** The asked entries with their relations two levels deep (AniList returns a third level empty). */
        val QUERY = """
query (${'$'}ids: [Int]) {
  Page(perPage: 50) {
    media(id_in: ${'$'}ids, type: ANIME) {
      ...F
      relations { edges { relationType(version: 2) node { ...F
        relations { edges { relationType(version: 2) node { ...F } } }
      } } }
    }
  }
}
fragment F on Media { id idMal type format status episodes seasonYear startDate { year month day } """ +
            """title { romaji english } synonyms coverImage { large } }"""

        /** The request body for one round. */
        fun body(ids: List<Long>): String = buildJsonObject {
            put("query", QUERY.trim())
            put("variables", buildJsonObject { put("ids", buildJsonArray { ids.forEach { add(JsonPrimitive(it)) } }) })
        }.toString()

        private fun node(item: JsonObject, id: Long): AnimeFranchiseNode {
            val title = item["title"] as? JsonObject
            val start = item["startDate"] as? JsonObject
            return AnimeFranchiseNode(
                id = id,
                malId = item.long("idMal"),
                type = item.str("type"),
                format = item.str("format"),
                status = item.str("status"),
                episodes = item.int("episodes"),
                year = item.int("seasonYear"),
                startYear = start?.int("year"),
                startMonth = start?.int("month"),
                startDay = start?.int("day"),
                romaji = title?.str("romaji"),
                english = title?.str("english"),
                synonyms = (item["synonyms"] as? JsonArray).orEmpty().mapNotNull { it.text() },
                cover = (item["coverImage"] as? JsonObject)?.str("large"),
            )
        }

        private fun JsonElement.text(): String? =
            (this as? JsonPrimitive)?.takeIf {
                it !is JsonNull && it.isString
            }?.contentOrNull?.takeIf { it.isNotBlank() }

        private fun JsonObject.prim(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }
        private fun JsonObject.str(key: String) = this[key]?.text()
        private fun JsonObject.int(key: String) = prim(key)?.let { it.intOrNull ?: it.contentOrNull?.toIntOrNull() }
        private fun JsonObject.long(key: String) = prim(key)?.let { it.longOrNull ?: it.contentOrNull?.toLongOrNull() }
    }
}

/** One chip of the season row. */
@Serializable
data class AnimeSeason(
    val id: Long,
    val malId: Long? = null,
    val kind: Kind,
    /** "S1", "S3 P2", "Movie 2". */
    val label: String,
    /** The season number (main seasons only). */
    val number: Int? = null,
    /** The part, 2 or more, when this continues the previous main season. */
    val part: Int? = null,
    val format: String? = null,
    val title: String,
    val englishTitle: String? = null,
    val synonyms: List<String> = emptyList(),
    val episodes: Int? = null,
    val year: Int? = null,
    val cover: String? = null,
) {
    enum class Kind { MAIN, MOVIE, SPECIAL, OVA, ONA }

    val isMain: Boolean get() = kind == Kind.MAIN

    /** Every title to search a source with, romaji first. */
    val searchTitles: List<String>
        get() = (listOfNotNull(title, englishTitle) + synonyms).distinctBy { it.lowercase() }
}

/** A franchise's season row: main seasons in order, then the extras. */
@Serializable
data class AnimeSeasonList(val seasons: List<AnimeSeason>, val extras: List<AnimeSeason>) {
    val all: List<AnimeSeason> get() = seasons + extras

    val memberIds: List<Long> get() = all.map { it.id }

    /** The smallest AniList id among the main seasons: the franchise's key in the library. */
    val key: Long? get() = seasons.ifEmpty { extras }.minOfOrNull { it.id }

    fun season(id: Long): AnimeSeason? = all.firstOrNull { it.id == id }

    /** Whether the page shows the row for [current]: two main seasons, or one plus extras when an extra is open. */
    fun isShown(current: Long): Boolean {
        if (season(current) == null) return false
        if (seasons.size >= 2) return true
        return seasons.isNotEmpty() && extras.any { it.id == current }
    }

    /** "Season 2 of 3" as numbers (season, of, part); null for extras. */
    fun header(id: Long): Header? {
        val season = seasons.firstOrNull { it.id == id } ?: return null
        val number = season.number ?: return null
        return Header(number, seasons.mapNotNull { it.number }.maxOrNull() ?: number, season.part)
    }

    /** "Season 2 of 3", "Season 3 of 4 · Part 2"; the page builds the same from its strings. */
    fun headerText(id: Long): String? = header(id)?.let { header ->
        val text = "Season ${header.number} of ${header.total}"
        header.part?.let { "$text · Part $it" } ?: text
    }

    /**
     * The summed AniList episode counts of the main seasons before [id]; null when one is unknown or [id] isn't a
     * main season.
     */
    fun priorEpisodes(id: Long): Int? {
        val index = seasons.indexOfFirst { it.id == id }
        if (index < 0) return null
        return seasons.take(index).fold(0) { total, season -> total + (season.episodes ?: return null) }
    }

    data class Header(val number: Int, val total: Int, val part: Int?)
}

/** Builds the season row from the walk (docs/anime-seasons.md, section 2). */
object AnimeSeasons {
    private val mainFormats = setOf("TV", "TV_SHORT", "ONA")
    private val extraFormats = mapOf(
        "MOVIE" to AnimeSeason.Kind.MOVIE,
        "SPECIAL" to AnimeSeason.Kind.SPECIAL,
        "OVA" to AnimeSeason.Kind.OVA,
        "ONA" to AnimeSeason.Kind.ONA,
    )

    fun build(graph: AnimeFranchiseGraph, current: Long): AnimeSeasonList {
        val seasons = mutableListOf<AnimeSeason>()
        val extras = mutableListOf<Pair<AnimeFranchiseNode, AnimeSeason.Kind>>()
        var last = 0
        for (node in ordered(graph, current)) {
            val format = node.format ?: "TV"
            // A one-to-three episode ONA is a PV or promo.
            val shortOna = format == "ONA" && node.episodes?.let { it in 1..3 } == true
            if (format in mainFormats && !shortOna) {
                val parsed = parse(node.english).merged(parse(node.romaji))
                var number = last + 1
                var part: Int? = null
                if (parsed.season != null && parsed.season > last) number = parsed.season
                val piece = parsed.part
                if (piece != null && piece >= 2 && last > 0 && (parsed.season == null || parsed.season == last)) {
                    number = last
                    part = piece
                }
                last = number
                val label = part?.let { "S$number P$it" } ?: "S$number"
                seasons += season(node, AnimeSeason.Kind.MAIN, label, number, part)
            } else {
                extraFormats[format]?.let { extras += node to it }
            }
        }
        return AnimeSeasonList(seasons, labelled(extras))
    }

    /** The walk's released entries by start date, then position in the chain, then id. */
    private fun ordered(graph: AnimeFranchiseGraph, current: Long): List<AnimeFranchiseNode> {
        val positions = graph.walk(current)
        return positions.keys.mapNotNull { graph.nodes[it] }
            .filter { it.status != "NOT_YET_RELEASED" && it.format != "MUSIC" }
            .sortedWith(
                compareBy<AnimeFranchiseNode>(
                    { it.startYear ?: 99999 },
                    { it.startMonth ?: 99 },
                    { it.startDay ?: 99 },
                    { positions[it.id] ?: 0 },
                    { it.id },
                ),
            )
    }

    /** "Movie", or "Movie 1", "Movie 2" when the kind has more than one. */
    private fun labelled(extras: List<Pair<AnimeFranchiseNode, AnimeSeason.Kind>>): List<AnimeSeason> {
        val counts = extras.groupingBy { it.second }.eachCount()
        val seen = mutableMapOf<AnimeSeason.Kind, Int>()
        return extras.map { (node, kind) ->
            val index = (seen[kind] ?: 0) + 1
            seen[kind] = index
            val name = when (kind) {
                AnimeSeason.Kind.MOVIE -> "Movie"
                AnimeSeason.Kind.SPECIAL -> "Special"
                AnimeSeason.Kind.OVA -> "OVA"
                AnimeSeason.Kind.ONA -> "ONA"
                AnimeSeason.Kind.MAIN -> "Season"
            }
            season(node, kind, if ((counts[kind] ?: 0) > 1) "$name $index" else name, null, null)
        }
    }

    private fun season(node: AnimeFranchiseNode, kind: AnimeSeason.Kind, label: String, number: Int?, part: Int?) =
        AnimeSeason(
            id = node.id,
            malId = node.malId,
            kind = kind,
            label = label,
            number = number,
            part = part,
            format = node.format,
            title = node.title,
            englishTitle = node.english.takeIf { it != node.romaji },
            synonyms = node.synonyms,
            episodes = node.episodes,
            year = node.year ?: node.startYear,
            cover = node.cover,
        )

    data class TitleNumbers(val season: Int? = null, val part: Int? = null) {
        fun merged(other: TitleNumbers) = TitleNumbers(season ?: other.season, part ?: other.part)
    }

    private val ordinals = mapOf(
        "first" to 1, "second" to 2, "third" to 3, "fourth" to 4, "fifth" to 5, "sixth" to 6, "seventh" to 7,
        "eighth" to 8, "ninth" to 9, "tenth" to 10,
    )
    private val romans = mapOf("i" to 1, "ii" to 2, "iii" to 3, "iv" to 4)
    private val seasonNumber = Regex("""\bseason\s*(\d+)\b""")
    private val ordinalSeason = Regex("""\b(\d+)(?:st|nd|rd|th)\s+season\b""")
    private val wordSeason = Regex("""\b([a-z]+)\s+season\b""")
    private val partNumber = Regex("""\bpart\s*(\d+|iv|i{1,3})\b""")
    private val ordinalPart = Regex("""\b(\d+)(?:st|nd|rd|th)\s+(?:cour|part)\b""")
    private val courNumber = Regex("""\bcour\s*(\d+)\b""")
    private val secondHalf = Regex("""\b(kouhen|chuuhen)\b""")

    /**
     * The season and part a title states: "Season 3", "2nd Season", "Third Season"; "Part 2", "2nd Cour", "Cour 2",
     * romaji "Kouhen"/"Chuuhen" (part 2).
     */
    fun parse(title: String?): TitleNumbers {
        if (title == null) return TitleNumbers()
        val text = title.lowercase()
        val season = (capture(text, seasonNumber) ?: capture(text, ordinalSeason))?.toIntOrNull()
            ?: capture(text, wordSeason)?.let { ordinals[it] }
        val part = capture(text, partNumber)?.let { it.toIntOrNull() ?: romans[it] }
            ?: (capture(text, ordinalPart) ?: capture(text, courNumber))?.toIntOrNull()
            ?: 2.takeIf { secondHalf.containsMatchIn(text) }
        return TitleNumbers(season, part)
    }

    private fun capture(text: String, regex: Regex): String? = regex.find(text)?.groupValues?.getOrNull(1)

    /**
     * What to subtract from a source's episode numbers so a continuously numbered season starts at 1
     * (docs/anime-seasons.md, "Episode numbers").
     */
    fun episodeOffset(numbers: List<Double>, count: Int?, prior: Int?): Int {
        val whole = numbers.filter { it >= 1 && it == Math.floor(it) }.map { it.toInt() }
        val low = whole.minOrNull() ?: return 0
        val high = whole.max()
        if (low <= 1) return 0
        if (prior != null && prior > 0 && low == prior + 1) return prior
        if (count != null && count > 0 && high > count && high - low < count) return low - 1
        return 0
    }
}
