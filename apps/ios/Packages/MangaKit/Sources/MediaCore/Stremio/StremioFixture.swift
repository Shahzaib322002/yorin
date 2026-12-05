import Foundation

/// Debug builds only: an add-on answered in-process at `manifestURL`, for trying the stream picker without a real
/// stream add-on. Its streams are public test videos (Mux's HLS test stream and Blender's open films), a YouTube
/// trailer, an external link and two torrents: Sintel (Blender, CC BY, the WebTorrent test torrent) and a dead one,
/// listed only with torrent streaming on.
public enum StremioFixture {
    public static let base = "https://fixture.yorin.invalid"
    public static let manifestURL = base + "/manifest.json"

    /// The answer for a fixture URL (manifest, streams, else 404); nil for any other URL.
    public static func response(for url: String) -> MediaHTTPResponse? {
        guard url.hasPrefix(base) else { return nil }
        var path = String(url.dropFirst(base.count))
        if let query = path.firstIndex(of: "?") {
            path = String(path[..<query])
        }
        if path == "/manifest.json" {
            return MediaHTTPResponse(status: 200, body: Data(manifestJSON.utf8))
        }
        if path.hasPrefix("/stream/"), let body = streamsBody(path: path) {
            return MediaHTTPResponse(status: 200, body: body)
        }
        return MediaHTTPResponse(status: 404, body: Data())
    }

    /// The streams body for a `/stream/<type>/<id>.json` path: the same list for any `tt` id, nil otherwise.
    public static func streamsBody(path: String) -> Data? {
        let parts = path.split(separator: "/")
        guard parts.count >= 3, parts[2].hasPrefix("tt") else { return nil }
        return Data(streamsJSON.utf8)
    }

    /// Wraps an HTTP client so fixture URLs are answered in-process.
    public static func wrap(_ http: any MediaHTTP) -> any MediaHTTP {
        FixtureHTTP(inner: http)
    }

    public static let manifestJSON = #"""
    {"id":"dev.yorin.fixture","version":"1.0.0","name":"Test Streams",
     "description":"Debug builds only: public test videos for trying the stream picker.",
     "resources":["stream"],"types":["movie","series"],"idPrefixes":["tt"],"catalogs":[],
     "behaviorHints":{"configurable":false}}
    """#

    public static let streamsJSON = #"""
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
      {"name":"Test Streams\n1080p","title":"Sintel · torrent (Blender, CC BY)\n👤 50",
       "infoHash":"08ada5a7a6183aae1e09d831df6748d566095a10",
       "behaviorHints":{"filename":"Sintel.mp4","bingeGroup":"fixture-torrent"}},
      {"name":"Test Streams\n720p","title":"Dead torrent · fails on purpose",
       "infoHash":"0000000000000000000000000000000000000002","fileIdx":0}
    ]}
    """#
}

private struct FixtureHTTP: MediaHTTP {
    let inner: any MediaHTTP

    func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        if let response = StremioFixture.response(for: url) {
            return response
        }
        return try await inner.get(url, headers: headers)
    }
}
