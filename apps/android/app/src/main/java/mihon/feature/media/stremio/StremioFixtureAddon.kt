package mihon.feature.media.stremio

import mihon.feature.media.core.MediaHttp
import mihon.feature.media.core.MediaHttpResponse

/**
 * Debug builds only: an add-on answered in-process at [MANIFEST_URL], for trying the stream picker without a real
 * stream add-on. Its streams are a dead mirror first (it never resolves, so playback and downloads show their
 * failover), public test videos (Mux's HLS test stream and Blender's open films), a YouTube trailer, an external link
 * and two torrents that must stay hidden.
 */
object StremioFixtureAddon {
    private const val BASE = "https://fixture.yorin.invalid"
    const val MANIFEST_URL = "$BASE/manifest.json"

    fun wrap(http: MediaHttp): MediaHttp = object : MediaHttp {
        override suspend fun get(url: String, headers: Map<String, String>): MediaHttpResponse {
            if (!url.startsWith(BASE)) return http.get(url, headers)
            val path = url.removePrefix(BASE).substringBefore('?')
            return when {
                path == "/manifest.json" -> MediaHttpResponse(200, MANIFEST)
                path.startsWith("/stream/") -> MediaHttpResponse(200, STREAMS)
                else -> MediaHttpResponse(404, "")
            }
        }

        override suspend fun postJson(url: String, body: String, headers: Map<String, String>) =
            http.postJson(url, body, headers)
    }

    private val MANIFEST = """
        {"id":"dev.yorin.fixture","version":"1.0.0","name":"Test Streams",
         "description":"Debug builds only: public test videos for trying the stream picker.",
         "resources":["stream"],"types":["movie","series"],"idPrefixes":["tt"],"catalogs":[],
         "behaviorHints":{"configurable":false}}
    """.trimIndent()

    private val STREAMS = """
        {"streams":[
          {"name":"Test Streams\n1080p","title":"Dead mirror · fails on purpose\nShows the automatic failover",
           "url":"https://dead-mirror.yorin.invalid/master.m3u8","behaviorHints":{"bingeGroup":"fixture-dead"}},
          {"name":"Test Streams\n1080p","title":"Big Buck Bunny · adaptive HLS\nMux test stream",
           "url":"https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
           "behaviorHints":{"bingeGroup":"fixture-hls","notWebReady":true}},
          {"name":"Test Streams\n720p","title":"Tears of Steel · MP4",
           "url":"https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4",
           "behaviorHints":{"bingeGroup":"fixture-mp4","filename":"TearsOfSteel.mp4","videoSize":185765954,
             "proxyHeaders":{"request":{"User-Agent":"Yorin"}}}},
          {"name":"Test Streams\n480p","title":"Sintel · MP4",
           "url":"https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4"},
          {"title":"Big Buck Bunny trailer","ytId":"aqz-KE-bpKQ"},
          {"title":"Open the film's site","externalUrl":"https://peach.blender.org/"},
          {"name":"Torrent","infoHash":"0000000000000000000000000000000000000001","fileIdx":0},
          {"name":"Torrent","infoHash":"0000000000000000000000000000000000000002"}
        ]}
    """.trimIndent()
}
