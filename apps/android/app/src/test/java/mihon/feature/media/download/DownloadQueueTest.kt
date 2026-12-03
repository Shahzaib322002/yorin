package mihon.feature.media.download

import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.scheduler.Requirements
import io.kotest.matchers.shouldBe
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.StreamKind
import mihon.feature.media.core.StreamPreferences
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

class DownloadQueueTest {

    @Test
    fun `our copies of Media3's constants match Media3`() {
        DownloadQueue.STATE_QUEUED shouldBe Download.STATE_QUEUED
        DownloadQueue.STATE_STOPPED shouldBe Download.STATE_STOPPED
        DownloadQueue.STATE_DOWNLOADING shouldBe Download.STATE_DOWNLOADING
        DownloadQueue.STATE_COMPLETED shouldBe Download.STATE_COMPLETED
        DownloadQueue.STATE_FAILED shouldBe Download.STATE_FAILED
        DownloadQueue.STATE_REMOVING shouldBe Download.STATE_REMOVING
        DownloadQueue.STATE_RESTARTING shouldBe Download.STATE_RESTARTING
        DownloadQueue.REQUIREMENT_NETWORK shouldBe Requirements.NETWORK
        DownloadQueue.REQUIREMENT_UNMETERED shouldBe Requirements.NETWORK_UNMETERED
    }

    @Test
    fun `Media3 states read as phases`() {
        fun phase(state: Int, stop: Int = 0, notMet: Int = 0, paused: Boolean = false) =
            DownloadQueue.phase(state, stop, notMet, paused)

        phase(DownloadQueue.STATE_QUEUED) shouldBe DownloadPhase.QUEUED
        phase(DownloadQueue.STATE_RESTARTING) shouldBe DownloadPhase.QUEUED
        phase(DownloadQueue.STATE_DOWNLOADING) shouldBe DownloadPhase.DOWNLOADING
        phase(DownloadQueue.STATE_COMPLETED) shouldBe DownloadPhase.DONE
        phase(DownloadQueue.STATE_FAILED) shouldBe DownloadPhase.FAILED
        phase(DownloadQueue.STATE_REMOVING) shouldBe null
        phase(DownloadQueue.STATE_STOPPED, stop = DownloadQueue.STOP_REASON_PAUSED) shouldBe DownloadPhase.PAUSED
        // The whole queue paused wins over the network, and Wi-Fi only over any network
        phase(DownloadQueue.STATE_DOWNLOADING, paused = true) shouldBe DownloadPhase.PAUSED
        phase(DownloadQueue.STATE_QUEUED, notMet = DownloadQueue.REQUIREMENT_UNMETERED) shouldBe
            DownloadPhase.WAITING_FOR_WIFI
        phase(DownloadQueue.STATE_QUEUED, notMet = DownloadQueue.REQUIREMENT_NETWORK) shouldBe
            DownloadPhase.WAITING_FOR_NETWORK
        phase(DownloadQueue.STATE_QUEUED, notMet = 3) shouldBe DownloadPhase.WAITING_FOR_WIFI
        // A finished download stays finished whatever the network does
        phase(DownloadQueue.STATE_COMPLETED, notMet = DownloadQueue.REQUIREMENT_NETWORK) shouldBe DownloadPhase.DONE
    }

    @Test
    fun `each phase offers only the actions that make sense`() {
        DownloadQueue.actions(DownloadPhase.PREPARING) shouldBe listOf(DownloadAction.CANCEL)
        DownloadQueue.actions(DownloadPhase.DOWNLOADING) shouldBe listOf(DownloadAction.PAUSE, DownloadAction.CANCEL)
        DownloadQueue.actions(DownloadPhase.WAITING_FOR_WIFI) shouldBe
            listOf(DownloadAction.PAUSE, DownloadAction.CANCEL)
        DownloadQueue.actions(DownloadPhase.PAUSED) shouldBe listOf(DownloadAction.RESUME, DownloadAction.CANCEL)
        DownloadQueue.actions(DownloadPhase.FAILED) shouldBe listOf(DownloadAction.RETRY, DownloadAction.CANCEL)
        DownloadQueue.actions(DownloadPhase.DONE) shouldBe listOf(DownloadAction.DELETE)
    }

    @Test
    fun `actions turn into Media3 commands, and nothing outside the phase's actions`() {
        DownloadQueue.command(DownloadPhase.DOWNLOADING, DownloadAction.PAUSE) shouldBe DownloadCommand.SetStopped(true)
        DownloadQueue.command(DownloadPhase.PAUSED, DownloadAction.RESUME) shouldBe DownloadCommand.SetStopped(false)
        DownloadQueue.command(DownloadPhase.FAILED, DownloadAction.RETRY) shouldBe DownloadCommand.Restart
        DownloadQueue.command(DownloadPhase.QUEUED, DownloadAction.CANCEL) shouldBe DownloadCommand.Remove
        DownloadQueue.command(DownloadPhase.DONE, DownloadAction.DELETE) shouldBe DownloadCommand.Remove

        DownloadQueue.command(DownloadPhase.DONE, DownloadAction.PAUSE) shouldBe null
        DownloadQueue.command(DownloadPhase.DOWNLOADING, DownloadAction.RESUME) shouldBe null
        DownloadQueue.command(DownloadPhase.PAUSED, DownloadAction.RETRY) shouldBe null
        DownloadQueue.command(DownloadPhase.DONE, DownloadAction.CANCEL) shouldBe null
    }

    @Test
    fun `progress is a fraction, unknown below zero`() {
        DownloadQueue.progress(42f) shouldBe 0.42f
        DownloadQueue.progress(-1f) shouldBe null
        DownloadQueue.progress(120f) shouldBe 1f
    }

    @Test
    fun `a download takes the player's choice among streams it can save`() {
        val streams = listOf(
            MediaStream("magnet:?xt=urn:btih:0", quality = "1080p", label = "Torrent"),
            MediaStream("https://a.example/sub.m3u8", quality = "1080p", label = "A", kind = StreamKind.SUB),
            MediaStream("https://b.example/dub.mp4", quality = "720p", label = "B", kind = StreamKind.DUB),
            MediaStream("https://c.example/file.mkv", quality = "1080p", label = "C"),
        )
        DownloadStreamPicker.pick(streams, StreamPreferences(supportsMkv = true))?.label shouldBe "A"
        DownloadStreamPicker.pick(streams, StreamPreferences(kind = StreamKind.DUB, supportsMkv = true))?.label shouldBe
            "B"
        DownloadStreamPicker.pick(streams, StreamPreferences(rememberedLabel = "C", supportsMkv = true))?.label shouldBe
            "C"
        // Never a stream the player couldn't open
        DownloadStreamPicker.pick(
            listOf(MediaStream("https://c.example/file.mkv", container = StreamContainer.MKV)),
            StreamPreferences(supportsMkv = false),
        ) shouldBe null
    }

    @Test
    fun `dead mirrors are the last download candidates`() {
        val streams = listOf(
            MediaStream("https://dead.example/a.m3u8", quality = "1080p", label = "A"),
            MediaStream("https://ok.example/b.m3u8", quality = "720p", label = "B"),
        )
        DownloadStreamPicker.candidates(streams, StreamPreferences(supportsMkv = true)) { "dead" in it.url }
            .map { it.label } shouldBe listOf("B", "A")
    }

    @Test
    fun `the HLS variant closest to the quality setting is saved`() {
        val heights = listOf(360, 1080, 720, null, 480)
        DownloadStreamPicker.variantIndex(heights, 720) shouldBe 2
        DownloadStreamPicker.variantIndex(heights, 600) shouldBe 2
        DownloadStreamPicker.variantIndex(heights, 2160) shouldBe 1
        DownloadStreamPicker.variantIndex(heights, null) shouldBe 1
        DownloadStreamPicker.variantIndex(listOf(null, null), 720) shouldBe 0
        DownloadStreamPicker.variantIndex(emptyList(), 720) shouldBe -1
        // A tie goes to the taller one
        DownloadStreamPicker.variantIndex(listOf(480, 720), 600) shouldBe 1
    }

    @Test
    fun `storage adds up per title`() {
        fun item(media: Long, episode: Long, bytes: Long) = MediaDownloadItem(
            id = DownloadStorage.id(episode, 1),
            info = DownloadInfo(mediaId = media, episodeId = episode, title = "T$media", kind = 0, episodeNumber = 1.0),
            phase = DownloadPhase.DONE,
            bytes = bytes,
        )
        val items = listOf(item(1, 10, 100), item(1, 11, 50), item(2, 20, 7))
        DownloadStorage.perMedia(items) shouldBe mapOf(1L to 150L, 2L to 7L)
        DownloadStorage.total(items) shouldBe 157L
        DownloadStorage.id(10, 5) shouldBe "media-episode-10-5"
    }

    @Test
    fun `cache trimming drops the oldest files first`(@TempDir dir: File) {
        val files = (1..4).map { index ->
            File(dir, "f$index.json").apply {
                writeBytes(ByteArray(100))
                setLastModified(1_000_000L * index)
            }
        }
        CacheTrimmer.size(listOf(dir)) shouldBe 400L
        CacheTrimmer.trim(listOf(dir), 250) shouldBe 200L
        files.map { it.exists() } shouldBe listOf(false, false, true, true)
        CacheTrimmer.trim(listOf(dir, File(dir, "missing")), 0) shouldBe 200L
        CacheTrimmer.size(listOf(dir)) shouldBe 0L
    }
}
