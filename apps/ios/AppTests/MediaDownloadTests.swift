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

/// Remuxing a finished HLS download into one MP4 (the export itself needs AVFoundation on a device, so the
/// tests cover the decidable parts: eligibility, the item's post-remux state, and what cleanup deletes).
struct MediaDownloadRemuxTests {
    static func hlsItem() -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: 26,
            mediaID: 1,
            sourceID: 2,
            mediaTitle: "Show",
            mediaKind: 0,
            episodeTitle: "E26",
            episodeNumber: 26,
            episodeURL: "/ep/26",
            queuedAt: 1
        )
        item.entryPath = "index.m3u8"
        item.container = .hls
        item.resources = [
            DownloadResource(url: "https://cdn.test/v/0.ts", path: "v/0.ts"),
            DownloadResource(url: "https://cdn.test/v/1.ts", path: "v/1.ts"),
            DownloadResource(url: "https://cdn.test/s.vtt", path: "subs/0.vtt"),
        ]
        item.subtitles = [SavedSubtitle(path: "subs/0.vtt", label: "English")]
        item.done = ["index.m3u8", "v/index.m3u8", "v/0.ts", "v/1.ts", "subs/0.vtt"]
        item.bytes = 18_000_000
        return item
    }

    @Test func onlyHLSEntriesAreEligible() {
        #expect(MediaDownloadRemuxer.isEligible(entryPath: "index.m3u8"))
        #expect(MediaDownloadRemuxer.isEligible(entryPath: "v/index.m3u8"))
        #expect(!MediaDownloadRemuxer.isEligible(entryPath: "video.mp4"))
        #expect(!MediaDownloadRemuxer.isEligible(entryPath: nil))
    }

    @Test func remuxedItemPointsAtTheSingleMP4() {
        let folder = URL(fileURLWithPath: "/dl")
        let out = MediaDownloadRemuxer.applyRemux(to: Self.hlsItem(), folder: folder, mp4Size: 12_345)
        #expect(out.entryPath == "video.mp4")
        #expect(out.container == .mp4)
        #expect(out.resources == [DownloadResource(url: "file:///dl/video.mp4", path: "video.mp4")])
        #expect(out.done == ["video.mp4"])
        #expect(out.bytes == 12_345)
        #expect(out.expectedBytes == 12_345)
        // Subtitles survive the remux untouched.
        #expect(out.subtitles == [SavedSubtitle(path: "subs/0.vtt", label: "English")])
        #expect(out.isComplete)
    }

    @Test func concatenatedFileJoinsSegmentsInPlaylistOrder() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let remuxer = MediaDownloadRemuxer()
        // The 5:49 PM download's shape: a master naming the media playlist, segments in v/.
        Self.writeText("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2928000\nv/index.m3u8\n", to: "index.m3u8", in: folder)
        Self.writeText(
            "#EXTM3U\n#EXT-X-TARGETDURATION:30\n#EXTINF:30.0,\n0.ts\n#EXTINF:30.0,\n1.ts\n#EXT-X-ENDLIST\n",
            to: "v/index.m3u8", in: folder
        )
        Self.writeText("AAA", to: "v/0.ts", in: folder)
        Self.writeText("BBB", to: "v/1.ts", in: folder)
        let output = try? remuxer.concatenate(folder: folder, entryPath: "index.m3u8")
        #expect(output?.lastPathComponent == "video.ts")
        #expect((try? String(contentsOf: folder.appendingPathComponent("video.ts"), encoding: .utf8)) == "AAABBB")
    }

    @Test func concatenatedItemPointsAtTheSingleTS() {
        let folder = URL(fileURLWithPath: "/dl")
        let out = MediaDownloadRemuxer.applySingleFile(
            to: Self.hlsItem(), folder: folder, output: "video.ts", size: 51_500_000
        )
        #expect(out.entryPath == "video.ts")
        #expect(out.container == .mp4)
        #expect(out.resources == [DownloadResource(url: "file:///dl/video.ts", path: "video.ts")])
        #expect(out.done == ["video.ts"])
        #expect(out.bytes == 51_500_000)
        #expect(out.isComplete)
    }

    @Test func concatenateRefusesEncryptedFragmentedAndNonTS() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let remuxer = MediaDownloadRemuxer()
        Self.writeText("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\"\n#EXTINF:30.0,\n0.ts\n", to: "index.m3u8", in: folder)
        Self.writeText("AAA", to: "0.ts", in: folder)
        #expect((try? remuxer.concatenate(folder: folder, entryPath: "index.m3u8")) == nil)
        // fMP4 with an init segment.
        Self.writeText("#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:30.0,\n0.m4s\n", to: "index.m3u8", in: folder)
        #expect((try? remuxer.concatenate(folder: folder, entryPath: "index.m3u8")) == nil)
        // Non-TS segments.
        Self.writeText("#EXTM3U\n#EXTINF:30.0,\n0.m4s\n", to: "index.m3u8", in: folder)
        #expect((try? remuxer.concatenate(folder: folder, entryPath: "index.m3u8")) == nil)
    }

    @Test func cleanupKeepsTheJoinedTS() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in ["index.m3u8", "v/index.m3u8", "v/0.ts", "video.ts"] {
            Self.write(path, in: folder)
        }
        MediaDownloadRemuxer.removeSegmentFiles(in: folder, keeping: ["video.ts"])
        let manager = FileManager.default
        #expect(manager.fileExists(atPath: folder.appendingPathComponent("video.ts").path))
        #expect(!manager.fileExists(atPath: folder.appendingPathComponent("index.m3u8").path))
        #expect(!manager.fileExists(atPath: folder.appendingPathComponent("v").path))
    }

    static func writeText(_ text: String, to path: String, in folder: URL) {
        let url = folder.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    @Test func segmentFoldersAreThePlanFolders() {
        #expect(MediaDownloadRemuxer.isSegmentFolder("v"))
        #expect(MediaDownloadRemuxer.isSegmentFolder("a0"))
        #expect(MediaDownloadRemuxer.isSegmentFolder("s12"))
        #expect(!MediaDownloadRemuxer.isSegmentFolder("subs"))
        #expect(!MediaDownloadRemuxer.isSegmentFolder("a"))
        #expect(!MediaDownloadRemuxer.isSegmentFolder("other"))
    }

    static func tempFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("remux-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func write(_ path: String, in folder: URL) {
        let url = folder.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: url)
    }

    @Test func cleanupKeepsSubtitlesTheMP4AndUnknownFiles() {
        let folder = Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in [
            "index.m3u8", "v/index.m3u8", "v/0.ts", "v/1.ts", "a0/index.m3u8", "a0/0.ts",
            "video.mp4", "subs/0.vtt", "notes.txt", ".resume-v_0.ts",
        ] {
            Self.write(path, in: folder)
        }
        Self.write("other/keep.txt", in: folder)
        MediaDownloadRemuxer.removeSegmentFiles(in: folder, keeping: ["subs/0.vtt"])
        let manager = FileManager.default
        #expect(!manager.fileExists(atPath: folder.appendingPathComponent("index.m3u8").path))
        #expect(!manager.fileExists(atPath: folder.appendingPathComponent("v").path))
        #expect(!manager.fileExists(atPath: folder.appendingPathComponent("a0").path))
        #expect(!manager.fileExists(atPath: folder.appendingPathComponent(".resume-v_0.ts").path))
        #expect(manager.fileExists(atPath: folder.appendingPathComponent("video.mp4").path))
        #expect(manager.fileExists(atPath: folder.appendingPathComponent("subs/0.vtt").path))
        #expect(manager.fileExists(atPath: folder.appendingPathComponent("notes.txt").path))
        #expect(manager.fileExists(atPath: folder.appendingPathComponent("other/keep.txt").path))
    }
}

/// The smoothed download rate, from (bytes, time) samples.
struct DownloadSpeedTrackerTests {
    static let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func firstSampleSetsTheBaselineWithoutARate() {
        var tracker = DownloadSpeedTracker()
        tracker.record(bytes: 1_000, at: Self.start)
        #expect(tracker.bytesPerSecond == nil)
    }

    @Test func secondSampleGivesTheInstantRate() {
        var tracker = DownloadSpeedTracker()
        tracker.record(bytes: 1_000, at: Self.start)
        tracker.record(bytes: 3_000, at: Self.start.addingTimeInterval(1))
        #expect(tracker.bytesPerSecond == 2_000)
    }

    @Test func laterSamplesBlendIntoTheAverage() {
        var tracker = DownloadSpeedTracker()
        tracker.record(bytes: 1_000, at: Self.start)
        tracker.record(bytes: 2_000, at: Self.start.addingTimeInterval(1))
        #expect(tracker.bytesPerSecond == 1_000)
        tracker.record(bytes: 4_000, at: Self.start.addingTimeInterval(2))
        // Instant 2,000 B/s, blended 70% old + 30% new.
        #expect(abs((tracker.bytesPerSecond ?? 0) - 1_300) < 0.001)
    }

    @Test func samplesTooCloseTogetherDoNotSetARate() {
        var tracker = DownloadSpeedTracker()
        tracker.record(bytes: 1_000, at: Self.start)
        tracker.record(bytes: 2_000, at: Self.start.addingTimeInterval(0.01))
        #expect(tracker.bytesPerSecond == nil)
    }

    @Test func resetClearsTheRate() {
        var tracker = DownloadSpeedTracker()
        tracker.record(bytes: 1_000, at: Self.start)
        tracker.record(bytes: 3_000, at: Self.start.addingTimeInterval(1))
        #expect(tracker.bytesPerSecond == 2_000)
        tracker.reset()
        #expect(tracker.bytesPerSecond == nil)
        #expect(tracker.sampleCount == 0)
    }
}

/// Time remaining, for a single file and for a multi-file HLS download.
struct DownloadETATests {
    static func singleFileItem() -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: 1,
            mediaID: 1,
            sourceID: 2,
            mediaTitle: "Movie",
            mediaKind: 2,
            episodeTitle: "Movie",
            episodeNumber: 1,
            episodeURL: "/movie",
            queuedAt: 1
        )
        item.resources = [DownloadResource(url: "https://cdn.test/movie.mp4", path: "video.mp4")]
        item.expectedBytes = 10_000
        item.bytes = 2_000
        return item
    }

    static func hlsItem(finished: Int) -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: 26,
            mediaID: 1,
            sourceID: 2,
            mediaTitle: "Show",
            mediaKind: 0,
            episodeTitle: "E26",
            episodeNumber: 26,
            episodeURL: "/ep/26",
            queuedAt: 1
        )
        item.entryPath = "index.m3u8"
        item.container = .hls
        item.resources = (0..<6).map {
            DownloadResource(url: "https://cdn.test/v/\($0).ts", path: "v/\($0).ts")
        }
        item.done = Set((0..<finished).map { "v/\($0).ts" })
        item.bytes = Int64(finished * 10_000_000)
        return item
    }

    @Test func singleFileETAUsesExpectedBytes() {
        #expect(DownloadETA.secondsRemaining(for: Self.singleFileItem(), bytesPerSecond: 2_000) == 4)
    }

    @Test func multiFileETAEstimatesFromFinishedFiles() {
        // 3 of 6 segments done, 10 MB each: 30 MB left, at 5 MB/s.
        #expect(DownloadETA.secondsRemaining(for: Self.hlsItem(finished: 3), bytesPerSecond: 5_000_000) == 6)
    }

    @Test func noFinishedFileMeansNoETA() {
        #expect(DownloadETA.secondsRemaining(for: Self.hlsItem(finished: 0), bytesPerSecond: 5_000_000) == nil)
    }

    @Test func noSpeedMeansNoETA() {
        #expect(DownloadETA.secondsRemaining(for: Self.singleFileItem(), bytesPerSecond: 0) == nil)
    }

    @Test func absurdETAsAreOmitted() {
        var item = Self.singleFileItem()
        item.expectedBytes = 100_000_000
        item.bytes = 0
        #expect(DownloadETA.secondsRemaining(for: item, bytesPerSecond: 1) == nil)
    }

    @Test func formatDuration() {
        #expect(DownloadETA.formatDuration(5) == "Less than a minute")
        #expect(DownloadETA.formatDuration(42) == "0:42")
        #expect(DownloadETA.formatDuration(59) == "0:59")
        #expect(DownloadETA.formatDuration(180) == "3 min left")
        #expect(DownloadETA.formatDuration(3661) == "1 h 1 min left")
    }

    @Test func formatRateEndsInPerSecond() {
        #expect(DownloadETA.formatRate(2_400_000).hasSuffix("/s"))
    }
}
