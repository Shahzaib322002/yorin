import Foundation
import MangaData
import MediaCore
import Observation
import WidgetKit

/// Publishes Continue Watching and active download progress to the widgets' shared store (`docs/WIDGETS.md`).
/// Writes are throttled to one every 0.5 s (the speed display's cadence): progress ticks arrive far more often
/// than a widget can use. Each publish also reloads the widget timelines. Without the App Group (an unsigned
/// build without the entitlement, or the Friends build, which has no widget extension) publishing is a no-op.
@MainActor
@Observable
final class WidgetDataPublisher {
    static let shared = WidgetDataPublisher()
    /// At most one publish this often; the newest data is held and flushed when the window passes.
    static let throttle: TimeInterval = 0.5
    /// How many rows each widget list carries at most.
    static let maxItems = 8

    private var lastData = WidgetSharedData()
    private var lastWrite = Date.distantPast
    private var pending: WidgetSharedData?
    private var flushTask: Task<Void, Never>?

    private init() {}

    // MARK: Mapping (pure, so the tests cover it)

    /// The Continue Watching rows for the widget, newest first: the title, its episode line ("S1·E5 · 12m left")
    /// and how far through the episode the viewer is.
    static func continueWatchingItems(_ items: [MediaHistoryItem]) -> [WidgetContinueWatchingItem] {
        let mapped: [WidgetContinueWatchingItem] = items.compactMap { item in
            guard let mediaID = item.media.id else { return nil }
            let episode = item.episode
            let detail = MediaTimeText.caption(
                kind: item.media.kind,
                number: episode.episodeNumber,
                season: episode.seasonNumber > 0 ? episode.seasonNumber : nil,
                remainingMs: item.remainingMs
            )
            let progress: Double
            if episode.durationMs > 0 {
                progress = min(1, max(0, Double(episode.positionMs) / Double(episode.durationMs)))
            } else {
                progress = 0
            }
            return WidgetContinueWatchingItem(
                mediaID: mediaID, title: item.media.title, detail: detail, progress: progress
            )
        }
        return Array(mapped.prefix(maxItems))
    }

    /// The widget's title for a download: the show and its episode, or just the movie's title.
    static func downloadTitle(for item: MediaDownloadItem) -> String {
        item.episodeTitle == item.mediaTitle ? item.mediaTitle : "\(item.mediaTitle) · \(item.episodeTitle)"
    }

    /// "Downloading", "Queued", "Preparing", "Waiting for Wi-Fi" or "Waiting".
    static func stateText(for item: MediaDownloadItem) -> String {
        switch item.phase {
        case .downloading: "Downloading"
        case .queued: "Queued"
        case .preparing: "Preparing"
        case .waiting: item.waitingForWiFi ? "Waiting for Wi-Fi" : "Waiting"
        case .paused: "Paused"
        case .failed: "Failed"
        case .downloaded: "Downloaded"
        }
    }

    /// The active downloads for the widget, in queue order, with the speed and time left when known.
    /// `rates` is the smoothed bytes per second per item id, from the download center.
    static func downloadItems(_ items: [MediaDownloadItem], rates: [String: Double]) -> [WidgetDownloadItem] {
        items.filter(\.phase.isActive).prefix(maxItems).map { item in
            let rate = rates[item.id]
            let eta = rate.flatMap { DownloadETA.secondsRemaining(for: item, bytesPerSecond: $0) }
            return WidgetDownloadItem(
                id: item.id,
                title: downloadTitle(for: item),
                progress: item.progress,
                speed: rate.map(DownloadETA.formatRate),
                timeLeft: eta.map(DownloadETA.formatDuration),
                state: stateText(for: item)
            )
        }
    }

    // MARK: Publishing

    /// Refreshes the Continue Watching rows from the database (all modes, newest first).
    func publishContinueWatching(database: AppDatabase) async {
        guard WidgetSharedStore.containerURL() != nil else { return }
        let items = (try? await database.continueWatching(limit: Self.maxItems, kinds: nil)) ?? []
        publish(continueWatching: Self.continueWatchingItems(items))
    }

    /// Refreshes the active downloads from the download center.
    func publishDownloads(center: MediaDownloadCenter) {
        guard WidgetSharedStore.containerURL() != nil else { return }
        var rates: [String: Double] = [:]
        for item in center.active where item.phase == .downloading {
            if let rate = center.speedBytesPerSecond(for: item.id) {
                rates[item.id] = rate
            }
        }
        publish(downloads: Self.downloadItems(center.active, rates: rates))
    }

    /// Publishes one side now (throttled); the other side keeps its last published rows.
    func publish(
        continueWatching: [WidgetContinueWatchingItem]? = nil,
        downloads: [WidgetDownloadItem]? = nil
    ) {
        var data = lastData
        if let continueWatching { data.continueWatching = continueWatching }
        if let downloads { data.downloads = downloads }
        data.updatedAt = Date()
        let now = Date()
        guard now.timeIntervalSince(lastWrite) < Self.throttle else {
            write(data)
            return
        }
        pending = data
        flushTask?.cancel()
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if let pending { write(pending) }
            pending = nil
        }
    }

    private func write(_ data: WidgetSharedData) {
        lastWrite = Date()
        lastData = data
        WidgetSharedStore.write(data)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
