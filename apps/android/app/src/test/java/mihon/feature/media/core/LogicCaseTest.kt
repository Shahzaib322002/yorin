package mihon.feature.media.core

import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/** Table-driven cases from `logic-cases.json`. */
class LogicCaseTest {
    private val cases = Fixtures.json("logic-cases.json")

    private fun items(key: String) = cases[key].objects()

    @Test
    fun `sniffs containers`() {
        for (item in items("sniff")) {
            val url = item["url"].string().orEmpty()
            assertEquals(item["container"].string(), StreamContainer.sniff(url).raw, url)
        }
    }

    @Test
    fun `classifies skip types`() {
        for (pair in cases["skipClassify"].list()) {
            val raw = pair.list()[0].string().orEmpty()
            assertEquals(pair.list()[1].string(), SkipLogic.classify(raw)?.raw, raw)
        }
        for (item in items("skipLabels")) {
            val type = SkipType.fromRaw(item["type"].string())!!
            assertEquals(item["label"].string(), SkipLogic.label(type))
            assertEquals(item["isEnding"].bool(), SkipLogic.isEnding(type))
        }
    }

    private val segments
        get() = items("skipSegments").map {
            SkipSegment(SkipType.fromRaw(it["type"].string())!!, it["startMs"].long() ?: 0, it["endMs"].long() ?: 0)
        }

    private fun skipCall(
        item: JsonObject,
        call: (Long, List<SkipSegment>, SkipToggles, Set<Long>, Boolean) -> SkipSegment?,
    ): SkipSegment? = call(
        item["posMs"].long() ?: 0,
        segments,
        SkipToggles(op = item["op"].bool(), ed = item["ed"].bool(), recap = item["recap"].bool()),
        item["fired"].list().mapNotNull { it.long() }.toSet(),
        item["resumePending"].bool(),
    )

    @Test
    fun `auto skip`() {
        for (item in items("autoSkip")) {
            assertEquals(item["expectStart"].long(), skipCall(item, SkipLogic::autoSkipAt)?.startMs, item.toString())
        }
    }

    @Test
    fun `skip pill`() {
        for (item in items("pill")) {
            assertEquals(item["expectStart"].long(), skipCall(item, SkipLogic::pillSegment)?.startMs, item.toString())
        }
    }

    @Test
    fun `watched rule`() {
        for (item in items("watched")) {
            val watched = WatchProgressPolicy.isWatched(
                positionMs = item["posMs"].long() ?: 0,
                durationMs = item["durMs"].long() ?: 0,
                endingStartMs = item["edStartMs"].long(),
                threshold = item["threshold"].double() ?: WatchProgressPolicy.DEFAULT_WATCHED_THRESHOLD,
            )
            assertEquals(item["expect"].bool(), watched, item.toString())
        }
    }

    @Test
    fun `jump guard`() {
        for (item in items("persist")) {
            val persist = WatchProgressPolicy.shouldPersist(
                positionMs = item["posMs"].long() ?: 0,
                lastGoodMs = item["lastGoodMs"].long() ?: 0,
                elapsedMs = item["elapsedMs"].long() ?: 0,
                durationMs = item["durMs"].long() ?: 0,
                userSeeked = item["userSeek"].bool(),
            )
            assertEquals(item["expect"].bool(), persist, item.toString())
        }
    }

    @Test
    fun `resume position`() {
        for (item in items("resume")) {
            val resume = WatchProgressPolicy.resumePosition(
                savedMs = item["savedMs"].long() ?: 0,
                durationMs = item["durMs"].long() ?: 0,
                endingStartMs = item["edStartMs"].long(),
            )
            assertEquals(item["expect"].long(), resume, item.toString())
        }
    }

    @Test
    fun `next episode`() {
        for (group in items("nextEpisode")) {
            val episodes = group["episodes"].objects().map {
                EpisodeCandidate(
                    id = it["id"].string().orEmpty(),
                    number = it["number"].double() ?: 0.0,
                    playable = it["playable"].bool(),
                    filler = it["filler"].bool(),
                )
            }
            for (item in group["cases"].objects()) {
                val next = NextEpisodeRule.next(item["current"].string().orEmpty(), episodes, item["skipFiller"].bool())
                assertEquals(item["expect"].string(), next?.id, item.toString())
            }
        }
    }

    @Test
    fun `quality labels`() {
        for (triple in cases["quality"].list()) {
            val (label, height, auto) = triple.list()
            assertEquals(height.int(), StreamRanker.qualityHeight(label.string()), label.toString())
            assertEquals(auto.bool(), StreamRanker.isAuto(label.string()), label.toString())
        }
    }

    @Test
    fun `ranks streams`() {
        val spec = cases["ranker"].obj()!!
        val streams = spec["streams"].objects().map {
            MediaStream(
                url = it["url"].string().orEmpty(),
                quality = it["quality"].string(),
                label = it["label"].string(),
                kind = StreamKind.from(it["kind"].string()),
                audioLang = it["audioLang"].string(),
            )
        }
        for (item in spec["cases"].objects()) {
            val prefs = item["prefs"].obj()!!
            val ranked = StreamRanker.rank(
                streams,
                StreamPreferences(
                    kind = prefs["kind"].string()?.let(StreamKind::from),
                    audioLang = prefs["audioLang"].string(),
                    rememberedLabel = prefs["rememberedLabel"].string(),
                    quality = prefs["quality"].int(),
                    supportsMkv = prefs["supportsMKV"].bool(),
                ),
            )
            val name = item["name"].string()
            assertEquals(item["order"].list().map { it.string() }, ranked.map { it.stream.label }, name)
            assertEquals(
                item["unsupported"].list().map { it.string() },
                ranked.filter { !it.supported }.map { it.stream.label },
                name,
            )
        }
    }
}
