package mihon.feature.media.download

import io.kotest.matchers.shouldBe
import mihon.feature.media.core.DebridRef
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamLink
import mihon.feature.media.core.StreamOffer
import mihon.feature.media.core.TorrentRef
import org.junit.jupiter.api.Test

class DownloadStreamFilterTest {

    private val hash = "a".repeat(40)
    private val web = MediaStream("https://cdn.example/movie.m3u8", label = "Add-on A")
    private val other = MediaStream("https://other.example/movie.mp4", label = "Add-on B")
    private val torrent = MediaStream("torrent:$hash", label = "Seeder", torrent = TorrentRef(hash))
    private val torBox = MediaStream(
        "yorin-torbox://$hash",
        label = "TorBox · Seeder",
        debrid = DebridRef("TB", TorrentRef(hash)),
    )

    @Test
    fun `web and debrid streams can be downloaded, peer-to-peer torrents never`() {
        DownloadStreamFilter.downloadable(web) shouldBe true
        DownloadStreamFilter.downloadable(torBox) shouldBe true
        DownloadStreamFilter.downloadable(torrent) shouldBe false
        DownloadStreamFilter.downloadable(MediaStream("magnet:?xt=urn:btih:$hash")) shouldBe false
        DownloadStreamFilter.streams(StreamOffer(listOf(web, torrent, torBox), torrents = listOf(torrent))) shouldBe
            listOf(web, torBox)
    }

    @Test
    fun `nothing to download says why`() {
        DownloadStreamFilter.reason(StreamOffer(listOf(web))) shouldBe null
        DownloadStreamFilter.reason(StreamOffer(emptyList(), torrents = listOf(torrent))) shouldBe
            NoDownloadReason.ONLY_TORRENTS
        DownloadStreamFilter.reason(StreamOffer(emptyList(), hiddenTorrents = 3)) shouldBe
            NoDownloadReason.ONLY_TORRENTS
        DownloadStreamFilter.reason(
            StreamOffer(emptyList(), links = listOf(StreamLink("Trailer", "YouTube", "https://youtu.be/x", true))),
        ) shouldBe NoDownloadReason.ONLY_LINKS
        DownloadStreamFilter.reason(StreamOffer.EMPTY) shouldBe NoDownloadReason.NOTHING_FOUND
    }

    @Test
    fun `the remembered source finds its stream, TorBox ones under their add-on`() {
        val offer = StreamOffer(listOf(web, other, torBox))
        DownloadStreamFilter.remembered(offer, "Add-on B") shouldBe other
        DownloadStreamFilter.remembered(offer, "Seeder") shouldBe torBox
        DownloadStreamFilter.remembered(offer, "Gone") shouldBe null
        DownloadStreamFilter.remembered(offer, "") shouldBe null
        DownloadStreamFilter.missing(offer) shouldBe NoDownloadReason.NOT_FROM_SOURCE
        DownloadStreamFilter.missing(StreamOffer(emptyList(), torrents = listOf(torrent))) shouldBe
            NoDownloadReason.ONLY_TORRENTS
    }

    @Test
    fun `failure reasons survive the queue's error text`() {
        NoDownload.parse(NoDownload.message(NoDownloadReason.NOT_FROM_SOURCE, "Add-on B")) shouldBe
            (NoDownloadReason.NOT_FROM_SOURCE to "Add-on B")
        NoDownload.parse(NoDownload.message(NoDownloadReason.ONLY_TORRENTS)) shouldBe
            (NoDownloadReason.ONLY_TORRENTS to null)
        NoDownload.parse(MediaDownloads.NO_STREAM) shouldBe (NoDownloadReason.NOTHING_FOUND to null)
        NoDownload.parse("HTTP 403") shouldBe null
        NoDownload.parse(null) shouldBe null
    }
}
