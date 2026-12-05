import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

/// The widgets' shared store and the publisher's download mapping (pure: no center, no database).
@MainActor
struct WidgetDataTests {
    private func downloadingItem() -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: 7,
            mediaID: 3,
            sourceID: 1,
            mediaTitle: "Harbor Lights",
            mediaKind: 1,
            episodeTitle: "S1·E5 · The Long Night",
            episodeNumber: 5,
            season: 1,
            episodeURL: "/e/5",
            queuedAt: 1
        )
        item.phase = .downloading
        item.bytes = 420_000_000
        item.expectedBytes = 1_000_000_000
        return item
    }

    @Test func storeRoundTripsThroughJSON() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(WidgetSharedStore.read(from: dir) == nil)
        let data = WidgetSharedData(
            continueWatching: [
                WidgetContinueWatchingItem(mediaID: 3, title: "Harbor Lights", detail: "S1·E5 · 12m left", progress: 0.62)
            ],
            downloads: [
                WidgetDownloadItem(
                    id: "media-episode-7-1", title: "Harbor Lights · S1·E5", progress: 0.42,
                    speed: "2.4 MB/s", timeLeft: "3 min left", state: "Downloading"
                )
            ]
        )
        WidgetSharedStore.write(data, to: dir)
        let read = try #require(WidgetSharedStore.read(from: dir))
        #expect(read.continueWatching == data.continueWatching)
        #expect(read.downloads == data.downloads)
        #expect(read.continueWatching.first?.deepLink?.absoluteString == "yorin://media/3")
    }

    @Test func downloadMapping() {
        var item = downloadingItem()
        // `progress` is bytes / expectedBytes for a single file.
        #expect(item.progress == 0.42)
        let mapped = WidgetDataPublisher.downloadItems([item], rates: [item.id: 2_400_000])
        #expect(mapped.count == 1)
        #expect(mapped[0].title == "Harbor Lights · S1·E5 · The Long Night")
        #expect(mapped[0].speed == "2.4 MB/s")
        #expect(mapped[0].timeLeft == "4 min left")
        #expect(mapped[0].state == "Downloading")

        // A movie shows just its title; a finished, failed or paused item never appears.
        var movie = item
        movie.episodeTitle = "Harbor Lights"
        #expect(WidgetDataPublisher.downloadTitle(for: movie) == "Harbor Lights")
        item.phase = .downloaded
        #expect(WidgetDataPublisher.downloadItems([item], rates: [:]).isEmpty)
        item.phase = .paused
        #expect(WidgetDataPublisher.downloadItems([item], rates: [:]).isEmpty)
        item.phase = .waiting
        item.waitingForWiFi = true
        let waiting = WidgetDataPublisher.downloadItems([item], rates: [:])
        #expect(waiting.count == 1)
        #expect(waiting[0].state == "Waiting for Wi-Fi")
        #expect(waiting[0].speed == nil)
        #expect(waiting[0].timeLeft == nil)
    }
}
