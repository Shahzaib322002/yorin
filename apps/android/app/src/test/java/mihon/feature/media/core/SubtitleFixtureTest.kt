package mihon.feature.media.core

import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource

class SubtitleFixtureTest {
    private val expected = Fixtures.json("subtitles/expected.json")

    @Test
    fun `shared fixtures are readable`() {
        listOf(
            "subtitles/expected.json",
            "hls/expected.json",
            "logic-cases.json",
            "anizip/expected.json",
            "aniskip/expected.json",
            "opensubtitles/expected.json",
        ).forEach { assertFalse(Fixtures.json(it).isEmpty(), it) }
        assertEquals(8, expected["files"].obj()?.size)
    }

    @Test
    fun `parses every subtitle fixture`() {
        for ((name, spec) in expected["files"].obj().orEmpty()) {
            val document = SubtitleParser.parse(Fixtures.bytes("subtitles/$name"))
            assertEquals(spec.obj()?.get("format").string(), document.format.raw, name)
            val cues = spec.obj()?.get("cues").objects().map {
                SubtitleCue(
                    it["startMs"].long() ?: -1,
                    it["endMs"].long() ?: -1,
                    it["text"].string().orEmpty(),
                    it["top"].bool(),
                )
            }
            assertEquals(cues, document.cues, name)
        }
    }

    @Test
    fun `cue index queries`() {
        val spec = expected["cueIndex"].obj()!!
        val index = CueIndex(SubtitleParser.parse(Fixtures.bytes("subtitles/${spec["file"].string()}")).cues)
        for (query in spec["queries"].objects()) {
            val texts = index.active(
                query["atMs"].long() ?: 0,
                query["delayMs"].long() ?: 0,
                query["skew"].double() ?: 1.0,
            ).map { it.text }
            assertEquals(query["texts"].list().map { it.string() }, texts, query.toString())
        }
    }

    @Test
    fun `two tap sync`() {
        for (item in expected["cueIndex"].obj()?.get("sync").objects()) {
            val solved = SubtitleSync.solve(
                item["cueAMs"].long() ?: 0,
                item["tapAMs"].long() ?: 0,
                item["cueBMs"].long() ?: 0,
                item["tapBMs"].long() ?: 0,
            )
            assertEquals(item["delayMs"].long(), solved.delayMs)
            assertEquals(item["skew"].double()!!, solved.skew, 1e-9)
        }
    }

    @Test
    fun `windows-1252 fallback only when not UTF-8`() {
        assertEquals("café", SubtitleEncoding.decode(byteArrayOf(0x63, 0x61, 0x66, 0xC3.toByte(), 0xA9.toByte())))
        assertEquals("café", SubtitleEncoding.decode(byteArrayOf(0x63, 0x61, 0x66, 0xE9.toByte())))
        assertEquals("€\u0081", SubtitleEncoding.decode(byteArrayOf(0x80.toByte(), 0x81.toByte())))
    }
}

class HLSFixtureTest {
    private val expected = Fixtures.json("hls/expected.json")

    @ParameterizedTest
    @ValueSource(strings = ["master.m3u8", "media.m3u8"])
    fun `parses playlist`(name: String) {
        val spec = expected[name].obj()!!
        val playlist = HLSMasterParser.parse(Fixtures.text("hls/$name"), spec["baseUrl"].string()!!)
        assertEquals(spec["isMaster"].bool(), playlist.isMaster)
        val variants = spec["variants"].objects().map {
            HLSVariant(
                url = it["url"].string().orEmpty(),
                bandwidth = it["bandwidth"].int() ?: 0,
                averageBandwidth = it["averageBandwidth"].int(),
                width = it["width"].int(),
                height = it["height"].int(),
                codecs = it["codecs"].string(),
                frameRate = it["frameRate"].double(),
                audioGroup = it["audioGroup"].string(),
                subtitleGroup = it["subtitleGroup"].string(),
            )
        }
        assertEquals(variants, playlist.variants)
        assertEquals(
            spec["variants"].objects().map {
                it["qualityLabel"].string()
            },
            playlist.variants.map { it.qualityLabel },
        )
        assertEquals(renditions(spec, "audio"), playlist.audio)
        assertEquals(renditions(spec, "subtitles"), playlist.subtitles)
    }

    private fun renditions(spec: JsonObject, key: String) = spec[key].objects().map {
        HLSRendition(
            groupId = it["groupId"].string().orEmpty(),
            name = it["name"].string().orEmpty(),
            language = it["language"].string(),
            url = it["url"].string(),
            isDefault = it["isDefault"].bool(),
            autoselect = it["autoselect"].bool(),
            channels = it["channels"].int(),
        )
    }
}
