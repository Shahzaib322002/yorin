package mihon.feature.media.ui.detail

import eu.kanade.tachiyomi.ui.player.PlayButton
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import io.kotest.matchers.nulls.shouldBeNull
import io.kotest.matchers.shouldBe
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamPreferences
import mihon.feature.media.core.StreamRanker
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.ui.detail.StreamPicker.Selection
import org.junit.jupiter.api.Test
import tachiyomi.core.common.preference.InMemoryPreferenceStore

/**
 * Play continues with the title's last source by default (asking when it has none), and plugin streams are never
 * Play's first pick over an add-on's.
 */
class PlayChoiceTest {

    private fun stream(url: String, label: String, quality: String? = null, plugin: Boolean = false) =
        MediaStream(url = url, quality = quality, label = label, plugin = plugin)

    private fun first(streams: List<MediaStream>, remembered: String? = null) =
        StreamRanker.rank(streams, StreamPreferences(rememberedLabel = remembered, supportsMkv = true)).first().stream

    @Test
    fun `play continues with the last source by default`() {
        PlayerPreferences(InMemoryPreferenceStore()).playButton.get() shouldBe PlayButton.LAST_SOURCE
    }

    @Test
    fun `an explicit choice survives the new default`() {
        listOf(PlayButton.ASK, PlayButton.BEST).forEach { picked ->
            val stored = InMemoryPreferenceStore.InMemoryPreference("pref_player_play_button", picked, picked)
            PlayerPreferences(InMemoryPreferenceStore(sequenceOf(stored))).playButton.get() shouldBe picked
        }
    }

    @Test
    fun `decide follows the setting and the remembered source`() {
        PlayPress.decide(PlayButton.LAST_SOURCE, "Seeder") shouldBe PlayPress.Action.PlayFrom("Seeder")
        PlayPress.decide(PlayButton.LAST_SOURCE, null) shouldBe PlayPress.Action.Ask()
        PlayPress.decide(PlayButton.LAST_SOURCE, "") shouldBe PlayPress.Action.Ask()
        PlayPress.decide(PlayButton.ASK, "Seeder") shouldBe PlayPress.Action.Ask()
        PlayPress.decide(PlayButton.BEST, "Seeder") shouldBe PlayPress.Action.PlayBest
        PlayButton.entries.forEach {
            PlayPress.decide(it, "Seeder", longPress = true) shouldBe PlayPress.Action.Ask()
        }
    }

    @Test
    fun `resolve plays the source's best stream or says it lacks the episode`() {
        val a720 = stream("https://a/720.mp4", "Addon", "720p")
        val a1080 = stream("https://a/1080.mp4", "Addon", "1080p")
        val b2160 = stream("https://b/2160.mp4", "Other", "2160p")
        PlayPress.resolve(listOf(a720, b2160, a1080), "Addon") shouldBe PlayPress.Resolved.Play(a1080)
        PlayPress.resolve(listOf(b2160), "Addon") shouldBe PlayPress.Resolved.Ask(PlayPress.Note.Missing("Addon"))
        PlayPress.failed("Addon") shouldBe PlayPress.Action.Ask(PlayPress.Note.Failed("Addon"))
    }

    @Test
    fun `an add-on stream beats a better plugin stream`() {
        val plugin = stream("https://p/2160.m3u8", "Plugin", "2160p", plugin = true)
        val addon = stream("https://a/480.mp4", "Addon", "480p")
        first(listOf(plugin, addon)) shouldBe addon
        StreamPicker.bestMatch(listOf(listOf(plugin), listOf(addon)), Selection(), null) shouldBe addon
    }

    @Test
    fun `plugin streams play when nothing else has one`() {
        val low = stream("https://p/480.mp4", "Plugin", "480p", plugin = true)
        val high = stream("https://p/1080.mp4", "Plugin", "1080p", plugin = true)
        first(listOf(low, high)) shouldBe high
    }

    @Test
    fun `a remembered plugin stays first`() {
        val plugin = stream("https://p/1080.mp4", "Plugin", "1080p", plugin = true)
        val addon = stream("https://a/1080.mp4", "Addon", "1080p")
        first(listOf(addon, plugin), remembered = "Plugin") shouldBe plugin
    }

    @Test
    fun `continue with takes the remembered source's best stream`() {
        val a720 = stream("https://a/720.mp4", "Addon", "720p")
        val b1080 = stream("https://b/1080.mp4", "Other", "1080p")
        val a1080 = stream("https://a/1080.mp4", "Addon", "1080p")
        StreamPicker.continueWith(listOf(a720, b1080, a1080), "Addon", null) shouldBe a1080
        StreamPicker.continueWith(listOf(b1080), "Addon", null).shouldBeNull()
        StreamPicker.continueWith(listOf(a720), null, null).shouldBeNull()
    }

    @Test
    fun `continue with the last source finds its P2P streams, after its web ones`() {
        val torrent = MediaStream(
            url = TorrentMagnet.identity("a".repeat(40), null),
            quality = "1080p",
            label = "Seeder",
            torrent = TorrentRef("a".repeat(40)),
        )
        val web = stream("https://t/720.mp4", "Seeder", "720p")
        val other = stream("https://castle/a.m3u8", "Castle")
        PlayPress.resolve(listOf(other, torrent), "Seeder") shouldBe PlayPress.Resolved.Play(torrent)
        StreamPicker.continueWith(listOf(torrent, web, other), "Seeder", null) shouldBe web
    }
}
