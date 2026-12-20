import Foundation
import Testing
@testable import Tachiyomi

struct LoopbackProxyRewriteTests {
    static func proxy(_ url: URL) -> URL {
        LoopbackProxyURL.make(upstream: url, route: "r1", port: 4000)
    }

    static func upstream(_ line: Substring) -> String? {
        URL(string: String(line)).flatMap { LoopbackProxyURL.parse(path: $0.path) }?.upstream.absoluteString
    }

    @Test func urlsRoundTrip() throws {
        let upstream = try #require(URL(string: "https://cdn.test/a/b/index-v1.m3u8?token=x+y/z=="))
        let proxied = LoopbackProxyURL.make(upstream: upstream, route: "abc", port: 8080)
        #expect(proxied.host() == "127.0.0.1")
        #expect(proxied.port == 8080)
        #expect(proxied.lastPathComponent == "index-v1.m3u8")
        let parsed = try #require(LoopbackProxyURL.parse(path: proxied.path))
        #expect(parsed.route == "abc")
        #expect(parsed.upstream == upstream)
        #expect(LoopbackProxyURL.parse(path: "/nothing") == nil)
    }

    @Test func aDashManifestIsServedAsAnHLSPlaylist() throws {
        let manifest = try #require(URL(string: "https://cdn.test/v/manifest.mpd#yorin-dash=1"))
        let proxied = Self.proxy(manifest)
        #expect(proxied.lastPathComponent == "index.m3u8")
        #expect(try #require(LoopbackProxyURL.parse(path: proxied.path)).upstream == manifest)
        #expect(HLSProxyRewriter.mayBePlaylist(contentType: "application/dash+xml", url: manifest))
    }

    @Test func rewritesVariantsRenditionsKeysMapsAndSegments() throws {
        let playlist = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",URI="audio/en.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=1280x720,AUDIO="aud"
        720/index.m3u8
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.test/k.bin",IV=0x1
        #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://fairplay"
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:4.0,
        /abs/seg1.ts
        #EXTINF:4.0,
        https://other.test/seg2.jpg
        #EXT-X-ENDLIST
        """
        let base = try #require(URL(string: "https://cdn.test/show/ep1/master.m3u8"))
        let lines = HLSProxyRewriter.rewrite(playlist, playlistURL: base, proxy: Self.proxy).split(separator: "\n")

        #expect(Self.upstream(lines[3]) == "https://cdn.test/show/ep1/720/index.m3u8")
        #expect(Self.upstream(lines[8]) == "https://cdn.test/abs/seg1.ts")
        #expect(Self.upstream(lines[10]) == "https://other.test/seg2.jpg")
        #expect(lines[1].contains("URI=\"http://127.0.0.1:4000/r1/"))
        #expect(lines[1].hasSuffix("/en.m3u8\""))
        #expect(lines[4].contains("URI=\"http://127.0.0.1:4000/r1/"))
        #expect(lines[4].hasSuffix(",IV=0x1"))
        #expect(lines[5] == "#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://fairplay\"")
        #expect(lines[6].hasSuffix("/init.mp4\""))
        #expect(lines[11] == "#EXT-X-ENDLIST")
    }

    @Test func detectsPlaylists() throws {
        let url = try #require(URL(string: "https://cdn.test/seg.ts"))
        #expect(HLSProxyRewriter.mayBePlaylist(contentType: "application/vnd.apple.mpegurl", url: url))
        #expect(!HLSProxyRewriter.mayBePlaylist(contentType: "video/mp2t", url: url))
        #expect(HLSProxyRewriter.isPlaylist(Data("\u{FEFF}#EXTM3U\n".utf8)))
        #expect(!HLSProxyRewriter.isPlaylist(Data([0x47, 0x40, 0x11])))
    }

    @Test func parsesRequests() {
        let raw = Data("GET /r1/abc/seg.ts HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-99\r\n\r\n".utf8)
        let request = ProxyRequest.parse(raw)
        #expect(request?.path == "/r1/abc/seg.ts")
        #expect(request?.header("range") == "bytes=0-99")
        #expect(ProxyRequest.parse(Data("GET / HTTP/1.1\r\n".utf8)) == nil)
    }
}

/// The proxy against a real local server that refuses requests without the Referer, as the anime hosts do.
struct LoopbackProxyServerTests {
    static let referer = "https://site.test/"
    static let segment = Data((0 ..< 64).map { UInt8($0) })

    static func respond(_ request: LocalHTTPServer.Request) -> LocalHTTPServer.Response {
        guard request.header("Referer") == referer, request.header("Origin") == "https://site.test" else {
            return .init(status: 403)
        }
        switch request.path {
        case "/hls/master.m3u8":
            let body = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg1.ts\n#EXT-X-ENDLIST\n"
            return .init(headers: ["Content-Type": "application/vnd.apple.mpegurl"], body: Data(body.utf8))
        case "/hls/seg1.ts":
            if let range = request.header("Range"), range == "bytes=10-19" {
                return .init(
                    status: 206,
                    headers: ["Content-Type": "video/mp2t", "Content-Range": "bytes 10-19/64"],
                    body: segment.subdata(in: 10 ..< 20)
                )
            }
            return .init(headers: ["Content-Type": "video/mp2t"], body: segment)
        default:
            return .init(status: 404)
        }
    }

    @Test func forwardsHeadersRewritesPlaylistsAndPassesRanges() async throws {
        let server = try LocalHTTPServer(handler: Self.respond)
        try await server.start()
        defer { server.stop() }
        let proxy = LoopbackProxy()
        defer { proxy.stop() }
        let headers = ["Referer": Self.referer, "Origin": "https://site.test"]
        let master = try await proxy.url(for: server.url("/hls/master.m3u8", host: "127.0.0.1"), headers: headers)

        // Without the proxy the host refuses.
        let (_, direct) = try await URLSession.shared.data(from: server.url("/hls/master.m3u8"))
        #expect((direct as? HTTPURLResponse)?.statusCode == 403)

        let (body, response) = try await URLSession.shared.data(from: master)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let text = try #require(String(bytes: body, encoding: .utf8))
        let segmentLine = try #require(text.split(separator: "\n").first { $0.hasPrefix("http://127.0.0.1:") })
        let segmentURL = try #require(URL(string: String(segmentLine)))
        #expect(segmentURL.lastPathComponent == "seg1.ts")

        let (whole, wholeResponse) = try await URLSession.shared.data(from: segmentURL)
        #expect((wholeResponse as? HTTPURLResponse)?.statusCode == 200)
        #expect(whole == Self.segment)

        var ranged = URLRequest(url: segmentURL)
        ranged.setValue("bytes=10-19", forHTTPHeaderField: "Range")
        let (slice, sliceResponse) = try await URLSession.shared.data(for: ranged)
        let http = try #require(sliceResponse as? HTTPURLResponse)
        #expect(http.statusCode == 206)
        #expect(http.value(forHTTPHeaderField: "Content-Range") == "bytes 10-19/64")
        #expect(slice == Self.segment.subdata(in: 10 ..< 20))

        let proxied = server.requests.filter { $0.header("Referer") != nil }
        #expect(proxied.count == 3)
    }

    @Test func unknownRoutesAre404() async throws {
        let proxy = LoopbackProxy()
        defer { proxy.stop() }
        let port = try await proxy.start()
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/nope/aGVsbG8/x.ts"))
        let (_, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 404)
    }
}
