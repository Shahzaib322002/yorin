// swiftlint:disable inclusive_language
import Foundation
import Testing
@testable import MediaCore

@Suite("Mirror health and failover order")
struct FailoverOrderTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func twoFailuresWithinTenMinutesMakeADeadMirror() {
        var health = MirrorHealth()
        health.recordFailure(url: "https://a.example/x.m3u8", at: start)
        #expect(!health.isDead(url: "https://a.example/other.mp4", now: start))
        health.recordFailure(url: "https://A.example/y.m3u8", at: start.addingTimeInterval(60))
        #expect(health.isDead(url: "https://a.example/other.mp4", now: start.addingTimeInterval(61)))
        #expect(!health.isDead(url: "https://b.example/x.m3u8", now: start.addingTimeInterval(61)))
        // The first failure ages out.
        #expect(!health.isDead(url: "https://a.example/z", now: start.addingTimeInterval(601)))
    }

    @Test func aStreamThatPlaysHealsItsHost() {
        var health = MirrorHealth()
        health.recordFailure(url: "https://a.example/1", at: start)
        health.recordFailure(url: "https://a.example/2", at: start)
        health.recordSuccess(url: "https://a.example/3")
        #expect(!health.isDead(url: "https://a.example/1", now: start))
        // Local files have no host and are never dead.
        health.recordFailure(url: "file:///x/index.m3u8", at: start)
        health.recordFailure(url: "file:///x/index.m3u8", at: start)
        #expect(!health.isDead(url: "file:///x/index.m3u8", now: start))
    }

    @Test func rememberedLabelFirstDeadMirrorsLastUnsupportedAfterAll() {
        let streams = [
            MediaStream(url: "https://dead.example/a.m3u8", quality: "1080p", label: "Dead", kind: .sub),
            MediaStream(url: "https://ok.example/b.m3u8", quality: "720p", label: "Server B", kind: .sub),
            MediaStream(url: "https://ok.example/c.mkv", quality: "1080p", label: "MKV", kind: .sub),
            MediaStream(url: "https://ok2.example/d.mp4", quality: "480p", label: "Remembered", kind: .sub),
        ]
        let prefs = StreamPreferences(kind: .sub, rememberedLabel: "Remembered", quality: 1080, supportsMKV: false)
        let ordered = FailoverOrder.order(StreamRanker.rank(streams, preferences: prefs)) {
            $0.url.contains("dead.example")
        }
        #expect(ordered.map(\.stream.label) == ["Remembered", "Server B", "Dead", "MKV"])
        #expect(ordered.last?.supported == false)
    }

    @Test func aRememberedStreamOnADeadMirrorGoesLast() {
        let streams = [
            MediaStream(url: "https://dead.example/a.m3u8", label: "Remembered"),
            MediaStream(url: "https://ok.example/b.m3u8", label: "Other"),
        ]
        let prefs = StreamPreferences(rememberedLabel: "Remembered", supportsMKV: false)
        let ordered = FailoverOrder.order(StreamRanker.rank(streams, preferences: prefs)) {
            $0.url.contains("dead")
        }
        #expect(ordered.map(\.stream.label) == ["Other", "Remembered"])
    }

    @Test func fallbackStreamsJoinTheEndWithoutDuplicates() {
        let prefs = StreamPreferences(supportsMKV: false)
        let current = StreamRanker.rank([MediaStream(url: "https://a.example/1.m3u8")], preferences: prefs)
        let merged = FailoverOrder.appending(
            [
                MediaStream(url: "https://a.example/1.m3u8"),
                MediaStream(url: "https://b.example/2.mp4", quality: "480p"),
                MediaStream(url: "https://c.example/3.mp4", quality: "1080p"),
            ],
            to: current,
            preferences: prefs
        ) { _ in false }
        #expect(merged.map(\.stream.url) == [
            "https://a.example/1.m3u8", "https://c.example/3.mp4", "https://b.example/2.mp4",
        ])
    }

    @Test func downloadsUseTheDownloadQualityAndSkipWhatCantBeSaved() {
        let streams = [
            MediaStream(url: "magnet:?xt=urn:btih:1", label: "Torrent"),
            MediaStream(url: "https://a.example/1080.mp4", quality: "1080p", label: "1080"),
            MediaStream(url: "https://a.example/720.mp4", quality: "720p", label: "720"),
            MediaStream(url: "https://a.example/x.mkv", quality: "720p", label: "MKV"),
            MediaStream(url: "https://dead.example/720.m3u8", quality: "720p", label: "Dead 720"),
        ]
        let prefs = StreamPreferences(quality: 720, supportsMKV: false)
        let picked = DownloadStreamChoice.candidates(streams, preferences: prefs) { $0.url.contains("dead") }
        #expect(picked.map(\.label) == ["720", "1080", "Dead 720"])
    }
}

@Suite("HLS download plan")
struct HLSDownloadPlanTests {
    static let master = """
    #EXTM3U
    #EXT-X-VERSION:4
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Japanese",LANGUAGE="ja",DEFAULT=YES,URI="audio/ja.m3u8"
    #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",URI="audio/en.m3u8"
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English",LANGUAGE="en",URI="subs/en.m3u8"
    #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,AUDIO="aud",SUBTITLES="subs"
    360/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,AUDIO="aud",SUBTITLES="subs"
    720/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,AUDIO="aud",SUBTITLES="subs"
    1080/index.m3u8
    #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,URI="iframes.m3u8"
    """

    let base = "https://cdn.example/show/ep1/master.m3u8"

    @Test func picksTheClosestVariantAndTheTallestForBest() {
        let parsed = HLSMasterParser.parse(Self.master, baseURL: base)
        #expect(HLSDownloadPlan.variant(parsed, quality: 720)?.height == 720)
        #expect(HLSDownloadPlan.variant(parsed, quality: 900)?.height == 1080)
        #expect(HLSDownloadPlan.variant(parsed, quality: 540)?.height == 720)
        #expect(HLSDownloadPlan.variant(parsed, quality: nil)?.height == 1080)
        #expect(HLSDownloadPlan.variant(parsed, quality: 240)?.height == 360)
    }

    @Test func localMasterKeepsOneVariantAndItsRenditions() throws {
        let parsed = HLSMasterParser.parse(Self.master, baseURL: base)
        let variant = try #require(HLSDownloadPlan.variant(parsed, quality: 720))
        let renditions = HLSDownloadPlan.renditions(parsed, for: variant)
        #expect(renditions.map(\.folder) == ["a0", "a1", "s0"])
        let local = try HLSDownloadPlan.localMaster(
            Self.master,
            baseURL: base,
            variant: variant,
            renditions: renditions
        )
        #expect(local.contains(#"NAME="Japanese",LANGUAGE="ja",DEFAULT=YES,URI="a0/index.m3u8""#))
        #expect(local.contains(#"URI="s0/index.m3u8""#))
        #expect(local.contains("RESOLUTION=1280x720"))
        #expect(!local.contains("1920x1080"))
        #expect(!local.contains("I-FRAME"))
        #expect(local.hasSuffix("v/index.m3u8\n"))
    }

    @Test func localizesSegmentsKeysAndInitSegments() throws {
        let playlist = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXT-X-KEY:METHOD=AES-128,URI="https://keys.example/k1?t=1",IV=0x01
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:6.0,
        seg0.m4s?token=abc
        #EXT-X-BYTERANGE:1000@0
        #EXTINF:6.0,
        all.ts
        #EXT-X-BYTERANGE:1000@1000
        #EXTINF:6.0,
        all.ts
        #EXT-X-ENDLIST
        """
        let localized = try HLSDownloadPlan.localize(
            playlist,
            baseURL: "https://cdn.example/show/720/index.m3u8",
            folder: "v"
        )
        #expect(localized.resources == [
            DownloadResource(url: "https://keys.example/k1?t=1", path: "v/0.bin"),
            DownloadResource(url: "https://cdn.example/show/720/init.mp4", path: "v/1.mp4"),
            DownloadResource(url: "https://cdn.example/show/720/seg0.m4s?token=abc", path: "v/2.m4s"),
            DownloadResource(url: "https://cdn.example/show/720/all.ts", path: "v/3.ts"),
        ])
        #expect(localized.text.contains(#"#EXT-X-KEY:METHOD=AES-128,URI="0.bin",IV=0x01"#))
        #expect(localized.text.contains(#"#EXT-X-MAP:URI="1.mp4""#))
        #expect(localized.text.components(separatedBy: "\n3.ts").count == 3)
        #expect(localized.text.contains("#EXT-X-ENDLIST"))
    }

    @Test func refusesProtectedAndLiveStreams() {
        let protected = "#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://key\"\n#EXTINF:6,\na.ts\n#EXT-X-ENDLIST"
        #expect(throws: HLSDownloadError.protected) {
            try HLSDownloadPlan.localize(protected, baseURL: base, folder: "v")
        }
        let format = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\",KEYFORMAT=\"com.apple.streamingkeydelivery\"\n"
            + "#EXTINF:6,\na.ts\n#EXT-X-ENDLIST"
        #expect(throws: HLSDownloadError.protected) {
            try HLSDownloadPlan.localize(format, baseURL: base, folder: "v")
        }
        #expect(throws: HLSDownloadError.live) {
            try HLSDownloadPlan.localize("#EXTM3U\n#EXTINF:6,\na.ts\n", baseURL: base, folder: "v")
        }
    }
}

@Suite("Download queue")
struct MediaDownloadQueueTests {
    let wifi = DownloadNetwork(online: true, expensive: false)
    let cellular = DownloadNetwork(online: true, expensive: true)
    let offline = DownloadNetwork(online: false, expensive: false)

    func item(_ episode: Int64, at time: Int64 = 1) -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: episode,
            mediaID: 1,
            sourceID: 2,
            mediaTitle: "Show",
            mediaKind: 0,
            episodeTitle: "E\(episode)",
            episodeNumber: Double(episode),
            episodeURL: "/ep/\(episode)",
            queuedAt: time
        )
        item.resources = [DownloadResource(url: "https://a.example/\(episode).mp4", path: "video.mp4")]
        return item
    }

    func queue(_ count: Int) -> MediaDownloadQueue {
        var queue = MediaDownloadQueue()
        for episode in 1 ... Int64(count) {
            queue.enqueue(item(episode))
            queue.prepared(MediaDownloadItem.makeID(episodeID: episode, queuedAt: 1))
        }
        return queue
    }

    @Test func runsUpToTheLimitInOrder() {
        var queue = queue(3)
        let first = queue.schedule(limit: 2, network: wifi, wifiOnly: true)
        #expect(first.start == ["media-episode-1-1", "media-episode-2-1"])
        #expect(queue.items.map(\.phase) == [.downloading, .downloading, .queued])
        queue.complete("media-episode-1-1", at: 5)
        let second = queue.schedule(limit: 2, network: wifi, wifiOnly: true)
        #expect(second.start == ["media-episode-3-1"])
        #expect(queue.items.first?.progress == 1)
    }

    @Test func wifiOnlyWaitsOnCellularAndContinuesOnWiFi() {
        var queue = queue(2)
        _ = queue.schedule(limit: 1, network: wifi, wifiOnly: true)
        let onCellular = queue.schedule(limit: 1, network: cellular, wifiOnly: true)
        #expect(onCellular.stop == ["media-episode-1-1"])
        #expect(queue.items.allSatisfy { $0.phase == .waiting && $0.waitingForWiFi })
        let noConnection = queue.schedule(limit: 1, network: offline, wifiOnly: true)
        #expect(noConnection.start.isEmpty)
        #expect(queue.items.allSatisfy { $0.phase == .waiting && !$0.waitingForWiFi })
        let back = queue.schedule(limit: 1, network: wifi, wifiOnly: true)
        #expect(back.start == ["media-episode-1-1"])
        #expect(queue.items.map(\.phase) == [.downloading, .queued])
        // Without Wi-Fi only, cellular is fine.
        var any = self.queue(1)
        let anyNetwork = any.schedule(limit: 1, network: cellular, wifiOnly: false)
        #expect(anyNetwork.start == ["media-episode-1-1"])
    }

    @Test func pauseResumeAndPauseAll() {
        var queue = queue(3)
        _ = queue.schedule(limit: 2, network: wifi, wifiOnly: false)
        queue.pause("media-episode-1-1")
        // The paused item's slot goes to the next one.
        let refill = queue.schedule(limit: 2, network: wifi, wifiOnly: false)
        #expect(refill.start == ["media-episode-3-1"])
        queue.pauseAll()
        #expect(queue.items.allSatisfy { $0.phase == .paused })
        let whilePaused = queue.schedule(limit: 2, network: wifi, wifiOnly: false)
        #expect(whilePaused.start.isEmpty)
        // Resuming one resumes the queue.
        queue.resume("media-episode-2-1")
        #expect(!queue.pausedAll)
        #expect(queue.items.allSatisfy { $0.phase == .queued })
        let resumed = queue.schedule(limit: 2, network: wifi, wifiOnly: false)
        #expect(resumed.start.count == 2)
    }

    @Test func retryIsAFreshAttemptAndDuplicatesAreRefused() {
        var queue = queue(1)
        let duplicate = queue.enqueue(item(1, at: 9))
        #expect(!duplicate)
        queue.fail("media-episode-1-1", "Gone")
        let fresh = queue.retry("media-episode-1-1", at: 42)
        #expect(fresh == "media-episode-1-42")
        let retried = queue["media-episode-1-42"]
        #expect(retried?.phase == .preparing)
        #expect(retried?.resources.isEmpty == true)
        #expect(retried?.error == nil)
        #expect(queue.items.count == 1)
        // A failed one can be replaced by a new download too.
        queue.fail("media-episode-1-42", "Again")
        let replaced = queue.enqueue(item(1, at: 50))
        #expect(replaced)
        #expect(queue.items.map(\.id) == ["media-episode-1-50"])
    }

    @Test func progressCountsRequiredFilesOnly() {
        var download = item(1)
        download.resources = [
            DownloadResource(url: "https://a/1.ts", path: "v/0.ts"),
            DownloadResource(url: "https://a/2.ts", path: "v/1.ts"),
            DownloadResource(url: "https://a/s.vtt", path: "subs/0.vtt"),
        ]
        download.subtitles = [SavedSubtitle(path: "subs/0.vtt", label: "English")]
        download.done = ["v/0.ts"]
        #expect(download.progress == 0.5)
        download.done.insert("v/1.ts")
        #expect(download.isComplete)
        let single = {
            var file = item(2)
            file.expectedBytes = 1000
            file.bytes = 250
            return file
        }()
        #expect(single.progress == 0.25)
    }

    @Test func unfinishedDownloadsAreVisibleToBackgroundWakes() {
        var queue = MediaDownloadQueue()
        #expect(!queue.hasUnfinishedDownloads)
        queue.enqueue(item(1))
        #expect(queue.hasUnfinishedDownloads)
        queue.complete("media-episode-1-1", at: 5)
        #expect(!queue.hasUnfinishedDownloads)
    }

    @Test func failedDownloadsAreNotUnfinished() {
        var queue = MediaDownloadQueue()
        queue.enqueue(item(1))
        queue.fail("media-episode-1-1", "Gone")
        #expect(!queue.hasUnfinishedDownloads)
    }

    @Test func waitingDownloadsAreUnfinished() {
        var queue = self.queue(1)
        _ = queue.schedule(limit: 1, network: wifi, wifiOnly: true)
        let onCellular = queue.schedule(limit: 1, network: cellular, wifiOnly: true)
        #expect(onCellular.stop == ["media-episode-1-1"])
        #expect(queue.hasUnfinishedDownloads)
    }
}

// swiftlint:enable inclusive_language
