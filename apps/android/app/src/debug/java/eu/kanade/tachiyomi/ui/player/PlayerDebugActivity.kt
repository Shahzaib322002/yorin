package eu.kanade.tachiyomi.ui.player

import android.app.Activity
import android.os.Bundle
import kotlinx.coroutines.delay
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.SkipSegment
import mihon.feature.media.core.SkipType
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.SubtitleRef

/**
 * Debug only: opens the player on a bundled 30 s synthetic clip (`assets/player-debug`) with a VTT track, skip
 * segments, a sub/dub pair, a dead first server (to show failover) and three episodes. Progress is kept in memory.
 *
 * adb shell am start -n app.yorin.friends.debug/eu.kanade.tachiyomi.ui.player.PlayerDebugActivity
 */
class PlayerDebugActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val clip = "asset:///player-debug/tiny.mp4"
        val subtitles = listOf(SubtitleRef("asset:///player-debug/tiny.vtt", "English", "en"))
        val skips = listOf(SkipSegment(SkipType.OP, 3_000, 9_000), SkipSegment(SkipType.ED, 22_000, 28_000))
        val positions = mutableMapOf<String, Long>()
        val episodes = (1..3).map {
            PlayerEpisode(
                id = "debug-$it",
                number = it.toDouble(),
                title = "Test episode $it",
                still = if (it == 1) "file:///android_asset/player-debug/still.png" else null,
                durationMs = 30_000,
                seen = it == 1,
                season = 1,
                filler =
                it == 2,
            )
        }
        val session = PlaybackSession(
            mediaId = "debug",
            title = "Yorin player test",
            kind = PlayerMediaKind.ANIME,
            episodes = episodes,
            startEpisodeId = "debug-1",
            resolve = { episode ->
                delay(400)
                val dead =
                    MediaStream(url = "https://127.0.0.1:9/dead.m3u8", label = "Dead server", kind = StreamKind.SUB)
                listOf(
                    dead,
                    MediaStream(
                        url = clip,
                        quality = "180p",
                        label = "Bundled",
                        container = StreamContainer.MP4,
                        kind = StreamKind.SUB,
                        subtitles = subtitles,
                        skips = skips,
                    ),
                    MediaStream(
                        url = "$clip?dub",
                        quality = "180p",
                        label = "Bundled dub",
                        container = StreamContainer.MP4,
                        kind = StreamKind.DUB,
                        skips = skips,
                    ),
                ).also { positions.putIfAbsent(episode.id, 0) }
            },
            onProgress = { episode, position, _ -> positions[episode.id] = position },
            backdropUrl = "file:///android_asset/player-debug/art.png",
            description = "A bundled clip for checking the player: failover from a dead server, sub and dub, a " +
                "subtitle track, skip segments and three episodes. Tap to expand this synopsis.",
        )
        startActivity(PlayerActivity.newIntent(this, session))
        finish()
    }
}
