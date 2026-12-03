import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

/// Download preparation (which stream, which files) and the proxy's local file serving.
struct MediaDownloadPreparerTests {
    static let multivariant = """
    #EXTM3U
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="s",NAME="English",LANGUAGE="en",URI="subs/en.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=854x480,SUBTITLES="s"
    480.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720,SUBTITLES="s"
    720.m3u8
    """

    static let media = "#EXTM3U\n#EXTINF:6,\na.ts\n#EXTINF:6,\nb.ts\n#EXT-X-ENDLIST\n"
    static let subs = "#EXTM3U\n#EXTINF:600,\nen.vtt\n#EXT-X-ENDLIST\n"

    /// Answers from a table; anything else fails like a dead host.
    static func fetcher(_ table: [String: String], seen: Requests) -> MediaDownloadPreparer.Fetch {
        { url, headers, range in
            seen.add(url.absoluteString, headers: headers, range: range)
            guard let body = table[url.absoluteString] else { throw URLError(.cannotFindHost) }
            let response = HTTPURLResponse(
                url: url,
                statusCode: range == nil ? 200 : 206,
                httpVersion: nil,
                headerFields: range == nil ? [:] : ["Content-Range": "bytes 0-0/5000"]
            )
            return (Data(body.utf8), response)
        }
    }

    @Test func picksTheVariantAndSkipsADeadCandidate() async throws {
        let seen = Requests()
        let table = [
            "https://cdn.test/m.m3u8": Self.multivariant,
            "https://cdn.test/720.m3u8": Self.media,
            "https://cdn.test/subs/en.m3u8": Self.subs,
        ]
        let health = SharedMirrorHealth()
        let preparer = MediaDownloadPreparer(fetch: Self.fetcher(table, seen: seen), health: health)
        let dead = MediaStream(url: "https://dead.test/m.m3u8", label: "Dead")
        let good = MediaStream(
            url: "https://cdn.test/m.m3u8",
            label: "Good",
            headers: ["Referer": "https://site.test/"],
            subtitles: [SubtitleRef(url: "https://cdn.test/sub.srt", label: "English", lang: "en")]
        )
        let plan = try await preparer.plan(candidates: [dead, good], quality: 720, subtitles: true)
        #expect(plan.stream.label == "Good")
        #expect(plan.entryPath == "index.m3u8")
        #expect(Set(plan.playlists.keys) == ["index.m3u8", "v/index.m3u8", "s0/index.m3u8"])
        #expect(plan.resources.map(\.path) == ["v/0.ts", "v/1.ts", "s0/0.vtt", "subs/0.srt"])
        #expect(plan.subtitles.map(\.path) == ["subs/0.srt"])
        // Every request carries the stream's headers.
        #expect(seen.headers(for: "https://cdn.test/720.m3u8")?["Referer"] == "https://site.test/")
        // The dead candidate was marked.
        health.recordFailure(url: "https://dead.test/other")
        #expect(health.isDead(url: "https://dead.test/m.m3u8"))
    }

    @Test func aSingleFileIsCheckedWithAOneByteRange() async throws {
        let seen = Requests()
        let preparer = MediaDownloadPreparer(
            fetch: Self.fetcher(["https://cdn.test/movie.mp4": "x"], seen: seen),
            health: SharedMirrorHealth()
        )
        let plan = try await preparer.plan(
            candidates: [MediaStream(url: "https://cdn.test/movie.mp4")],
            quality: nil,
            subtitles: false
        )
        #expect(seen.range(for: "https://cdn.test/movie.mp4") == "bytes=0-0")
        #expect(plan.entryPath == "video.mp4")
        #expect(plan.expectedBytes == 5000)
    }

    @Test func nothingDownloadableSaysSo() async {
        let preparer = MediaDownloadPreparer(fetch: Self.fetcher([:], seen: Requests()), health: SharedMirrorHealth())
        await #expect(throws: MediaDownloadPreparer.Failure.self) {
            try await preparer.plan(
                candidates: [MediaStream(url: "https://dead.test/a.mp4")],
                quality: nil,
                subtitles: false
            )
        }
    }

    @Test func rangesForLocalFiles() {
        #expect(LocalFileServing.range(nil, size: 100) == 0 ..< 100)
        #expect(LocalFileServing.range("bytes=0-0", size: 100) == 0 ..< 1)
        #expect(LocalFileServing.range("bytes=10-", size: 100) == 10 ..< 100)
        #expect(LocalFileServing.range("bytes=-20", size: 100) == 80 ..< 100)
        #expect(LocalFileServing.range("bytes=90-500", size: 100) == 90 ..< 100)
        #expect(LocalFileServing.range("bytes=200-300", size: 100) == nil)
        #expect(LocalFileServing.contentType(URL(fileURLWithPath: "/a/0.ts")) == "video/mp2t")
    }
}

final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    struct Entry {
        var url: String
        var headers: [String: String]
        var range: String?
    }

    private var log: [Entry] = []

    func add(_ url: String, headers: [String: String], range: String?) {
        lock.withLock { log.append(Entry(url: url, headers: headers, range: range)) }
    }

    func headers(for url: String) -> [String: String]? {
        lock.withLock { log.last { $0.url == url }?.headers }
    }

    func range(for url: String) -> String? {
        lock.withLock { log.last { $0.url == url }?.range }
    }
}
