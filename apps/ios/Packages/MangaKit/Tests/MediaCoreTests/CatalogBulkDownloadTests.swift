import Foundation
import Testing
@testable import MediaCore

/// Catalog bulk downloads: the batch source rules, batch identity on items, and the batch card's counts.
@Suite("Catalog bulk download")
struct CatalogBulkDownloadTests {
    private func web(_ quality: String, label: String = "Addon") -> MediaStream {
        MediaStream(url: "https://cdn.example/\(label)-\(quality).mp4", quality: quality, label: label)
    }

    private func torbox(_ quality: String, label: String = "TorBox · Addon") -> MediaStream {
        MediaStream(url: "yorin-torbox://\(quality)", quality: quality, label: label)
    }

    private func realDebrid(_ quality: String, label: String = "Real-Debrid · Addon") -> MediaStream {
        MediaStream(url: "yorin-realdebrid://\(quality)", quality: quality, label: label)
    }

    @Test func standardRuleKeepsRememberedSourceFirst() {
        let ordered = DownloadSources.ordered(
            web: [web("1080p", label: "Other"), web("720p")],
            debrid: [torbox("1080p")],
            remembered: "Addon",
            rule: .standard,
            quality: 720
        )
        // The remembered add-on's streams (web and debrid alike) lead, in their given order.
        #expect(ordered.map(\.url) == [
            "https://cdn.example/Addon-720p.mp4",
            "yorin-torbox://1080p",
            "https://cdn.example/Other-1080p.mp4",
        ])
    }

    @Test func debridFirstRanksCachedLinksByQualityCloseness() {
        let ordered = DownloadSources.ordered(
            web: [web("1080p")],
            debrid: [realDebrid("1080p"), torbox("720p"), realDebrid("480p")],
            remembered: "Addon",
            rule: .debridFirst,
            quality: 720
        )
        // Closest to the 720 preference first, as web ranking already does: 720, then 480, then 1080.
        #expect(ordered.map(\.url) == [
            "yorin-torbox://720p",
            "yorin-realdebrid://480p",
            "yorin-realdebrid://1080p",
            "https://cdn.example/Addon-1080p.mp4",
        ])
    }

    @Test func webFirstPutsWebStreamsAheadOfDebrid() {
        let ordered = DownloadSources.ordered(
            web: [web("720p")],
            debrid: [torbox("720p")],
            remembered: nil,
            rule: .webFirst,
            quality: 720
        )
        #expect(ordered.map(\.url) == ["https://cdn.example/Addon-720p.mp4", "yorin-torbox://720p"])
    }

    @Test func batchRulesNeverOfferTorrentsOrMKV() {
        let magnet = MediaStream(url: "magnet:?xt=urn:btih:abc", label: "Addon")
        let mkv = MediaStream(
            url: "yorin-torbox://mkv",
            quality: "1080p",
            label: "TorBox · Addon",
            container: .mkv
        )
        for rule in DownloadSourceRule.allCases {
            let ordered = DownloadSources.ordered(
                web: [magnet, web("720p")],
                debrid: [mkv, torbox("720p")],
                remembered: nil,
                rule: rule,
                quality: 720
            )
            #expect(ordered.count == 2)
            #expect(!ordered.contains { $0.url.hasPrefix("magnet:") })
            #expect(!ordered.contains { $0.container == .mkv })
        }
    }

    private func item(episodeID: Int64, batchID: String? = nil, phase: MediaDownloadPhase = .preparing)
        -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: episodeID,
            mediaID: 1,
            sourceID: 2,
            mediaTitle: "Show",
            mediaKind: 1,
            episodeTitle: "S1·E\(episodeID)",
            episodeNumber: Double(episodeID),
            episodeURL: "series/tt0000000:1:\(episodeID)",
            queuedAt: 1_000 + episodeID
        )
        item.batchID = batchID
        item.batchTitle = batchID == nil ? nil : "Catalog · search"
        item.sourceRule = batchID == nil ? nil : DownloadSourceRule.debridFirst.rawValue
        item.phase = phase
        return item
    }

    @Test func retryKeepsBatchIdentityAndRule() {
        let fresh = item(episodeID: 3, batchID: "batch-1", phase: .failed).retried(at: 9_999)
        #expect(fresh.batchID == "batch-1")
        #expect(fresh.batchTitle == "Catalog · search")
        #expect(fresh.sourceRule == "debridFirst")
        #expect(fresh.phase == .preparing)
    }

    @Test func batchSummariesCountPhasesAndClear() {
        var queue = MediaDownloadQueue(items: [
            item(episodeID: 1, batchID: "b1", phase: .downloaded),
            item(episodeID: 2, batchID: "b1", phase: .failed),
            item(episodeID: 3, batchID: "b1", phase: .downloading),
            item(episodeID: 4, batchID: "b1", phase: .paused),
            item(episodeID: 5, phase: .downloading),
            item(episodeID: 6, batchID: "b2", phase: .downloaded),
        ])
        let summaries = queue.batchSummaries
        #expect(summaries.map(\.id) == ["b1", "b2"])
        #expect(summaries[0].title == "Catalog · search")
        #expect(summaries[0].total == 4)
        #expect(summaries[0].downloaded == 1)
        #expect(summaries[0].failed == 1)
        #expect(summaries[0].paused == 1)
        #expect(summaries[0].active == 1)
        #expect(!summaries[0].isFinished)
        #expect(summaries[1].isFinished)

        queue.clearBatch("b1")
        #expect(queue.batchSummaries.map(\.id) == ["b2"])
        #expect(queue.items.count == 6)
    }

    @Test func queueSavedBeforeBulkDownloadsStillDecodes() throws {
        // index.json as builds before catalog bulk wrote it: no batch fields at all.
        let json = """
        {"pausedAll":false,"items":[{
            "id":"media-episode-7-1000","episodeID":7,"mediaID":1,"sourceID":2,
            "mediaTitle":"Show","mediaKind":1,"episodeTitle":"S1·E7","episodeNumber":7,
            "episodeURL":"series/tt0000000:1:7","queuedAt":1000,"phase":"downloaded",
            "waitingForWiFi":false,"headers":{},"resources":[],"subtitles":[],"done":[],"bytes":123
        }]}
        """
        let queue = try JSONDecoder().decode(MediaDownloadQueue.self, from: Data(json.utf8))
        #expect(queue.items.count == 1)
        #expect(queue.items[0].batchID == nil)
        #expect(queue.items[0].sourceRule == nil)
        #expect(queue.batchSummaries.isEmpty)
    }
}
