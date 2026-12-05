package mihon.feature.media.aniyomi

import eu.kanade.tachiyomi.animesource.model.Track
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.torrentutils.TorrentUtils
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import mihon.feature.media.core.AudioTrackRef
import mihon.feature.media.core.StreamContainer
import mihon.feature.media.core.TorrentMagnet
import mihon.feature.media.core.TorrentRef
import mihon.feature.media.core.isP2pOffer
import okhttp3.OkHttpClient
import org.junit.jupiter.api.Test
import java.security.MessageDigest

class AniyomiTorrentsTest {

    private val hash = "0123456789abcdef0123456789abcdef01234567"

    private fun sha1(bytes: ByteArray) =
        MessageDigest.getInstance("SHA-1").digest(bytes).joinToString("") { "%02x".format(it) }

    @Test
    fun `a magnet reads as one file the engine picks`() {
        val info = AniyomiTorrents.magnetInfo(
            "magnet:?xt=urn:btih:${hash.uppercase()}&dn=Show%20E01.mkv&tr=udp%3A%2F%2Ftracker.example%3A80",
            "Episode 1",
        )
        info.title shouldBe "Episode 1"
        info.hash shouldBe hash
        info.trackers shouldBe listOf("udp://tracker.example:80")
        info.files.single().path shouldBe "Show E01.mkv"
        info.files.single().indexFile shouldBe -1
        // No index: the extension's video URL leaves the file to the engine.
        info.files.single().toMagnetURI() shouldBe
            "magnet:?xt=urn:btih:$hash&tr=udp%3A%2F%2Ftracker.example%3A80"
    }

    @Test
    fun `a torrent file lists its files with TorrServer ids and its info hash`() {
        val infoDict = "d5:filesld6:lengthi100e4:pathl3:sub5:a.mkveed6:lengthi200e4:pathl5:b.mkveee" +
            "4:name4:Pack12:piece lengthi16384e6:pieces0:e"
        val torrent = "d8:announce21:udp://tracker.one:80/13:announce-listll21:udp://tracker.one:80/el" +
            "21:udp://tracker.two:80/ee4:info${infoDict}e"
        val info = AniyomiTorrents.torrentFileInfo(torrent.toByteArray(), "Pack")
        info.hash shouldBe sha1(infoDict.toByteArray())
        info.size shouldBe 300
        info.trackers shouldBe listOf("udp://tracker.one:80/", "udp://tracker.two:80/")
        info.files.map { it.path to it.indexFile } shouldBe listOf("sub/a.mkv" to 1, "b.mkv" to 2)
    }

    @Test
    fun `a single-file torrent is file 0`() {
        val infoDict = "d6:lengthi42e4:name5:x.mp412:piece lengthi16384e6:pieces0:e"
        val info = AniyomiTorrents.torrentFileInfo("d4:info${infoDict}e".toByteArray(), "X")
        info.files.single().path shouldBe "x.mp4"
        info.files.single().indexFile shouldBe 0
        info.files.single().toMagnetURI() shouldBe "magnet:?xt=urn:btih:${info.hash}&index=0"
    }

    @Test
    fun `an extension's magnet video becomes a P2P offer with the 0-based file and its size`() {
        val infoDict = "d5:filesld6:lengthi100e4:pathl5:a.mkveed6:lengthi2000e4:pathl5:b.mp4eee" +
            "4:name4:Pack12:piece lengthi16384e6:pieces0:e"
        val info = AniyomiTorrents.torrentFileInfo(
            "d8:announce19:udp://t.example:80/4:info${infoDict}e".toByteArray(),
            "Pack",
        )
        val video = Video(videoUrl = info.files[1].toMagnetURI(), videoTitle = "1080p")
        val stream = AniyomiMapping.stream(video, null, "Nyaa")!!
        stream.torrent shouldBe TorrentRef(info.hash, 1, listOf("tracker:udp://t.example:80/"))
        stream.url shouldBe TorrentMagnet.identity(info.hash, 1)
        stream.file?.filename shouldBe "b.mp4"
        stream.file?.videoSize shouldBe 2000
        stream.container shouldBe StreamContainer.MP4
        stream.headers shouldBe emptyMap()
        stream.isP2pOffer shouldBe true
    }

    @Test
    fun `a TorrServer play link and an index-less magnet map too`() {
        val (ref, _) = AniyomiTorrents.torrentOf("http://127.0.0.1:8090/stream/a.mkv?link=$hash&index=3&play")!!
        ref shouldBe TorrentRef(hash, 2)
        AniyomiTorrents.torrentOf("magnet:?xt=urn:btih:$hash")!!.first.fileIdx shouldBe null
        AniyomiTorrents.torrentOf("magnet:?xt=urn:btih:$hash&index=0")!!.first.fileIdx shouldBe null
        AniyomiTorrents.torrentOf("https://cdn.example/video.mp4") shouldBe null
    }

    @Test
    fun `the bridge answers extensions' getTorrentInfo`() {
        AniyomiTorrents.install(OkHttpClient())
        val info = runBlocking { TorrentUtils.getTorrentInfo("magnet:?xt=urn:btih:$hash", "Ep") }
        info.hash shouldBe hash
        AniyomiTorrents.isTorrentFile("https://site.example/file.torrent?x=1") shouldBe true
        AniyomiTorrents.isTorrentFile("https://site.example/file.mkv") shouldBe false
    }

    @Test
    fun `external audio tracks are passed with the stream`() {
        val video = Video(
            videoUrl = "https://cdn.example/v.m3u8",
            audioTracks = listOf(
                Track("https://cdn.example/ja.m4a", "Japanese"),
                Track("https://cdn.example/x.m4a", ""),
            ),
        )
        AniyomiMapping.stream(video, null)!!.audioTracks shouldBe listOf(
            AudioTrackRef("https://cdn.example/ja.m4a", "Japanese"),
            AudioTrackRef("https://cdn.example/x.m4a", "Audio 2"),
        )
    }
}
