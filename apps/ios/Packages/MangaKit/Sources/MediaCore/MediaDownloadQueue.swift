import Foundation

/// Where an episode download stands (the Android names, so both apps say the same thing).
public enum MediaDownloadPhase: String, Codable, Sendable, CaseIterable {
    /// Asking the source for streams and checking them.
    case preparing
    case queued
    case downloading
    /// Wi-Fi only on mobile data, or no connection at all (`waitingForWiFi` says which).
    case waiting
    case paused
    case failed
    case downloaded

    /// Still on its way (not finished, failed or paused).
    public var isActive: Bool {
        self == .preparing || self == .queued || self == .downloading || self == .waiting
    }
}

/// A subtitle saved next to the video.
public struct SavedSubtitle: Codable, Sendable, Hashable {
    public var path: String
    public var label: String
    public var lang: String?
    public var format: String?

    public init(path: String, label: String, lang: String? = nil, format: String? = nil) {
        self.path = path
        self.label = label
        self.lang = lang
        self.format = format
    }
}

/// One episode (or movie) download: what it is, which stream it saves and how far it got. Each attempt has its own
/// id (`media-episode-<episodeId>-<queuedAt>`), so a retry never inherits the failed attempt's URLs.
public struct MediaDownloadItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var episodeID: Int64
    public var mediaID: Int64
    public var sourceID: Int64
    public var mediaTitle: String
    /// `MediaKind` raw value (0 anime, 1 TV, 2 movie).
    public var mediaKind: Int
    /// "S1·E5 · Title", or the movie's title.
    public var episodeTitle: String
    public var episodeNumber: Double
    public var season: Int?
    /// The source's episode URL (or the Stremio video ref), resolved again on every attempt.
    public var episodeURL: String
    /// "sub" / "dub", passed to the source.
    public var category: String?
    public var artworkURL: String?
    public var queuedAt: Int64
    /// The catalog bulk download this item belongs to, when it came from one: the Downloads screen's batch card
    /// groups by it. Nil for downloads queued one by one or from a title's page. Optional so queues saved
    /// before bulk downloads existed still decode.
    public var batchID: String?
    public var batchTitle: String?
    /// The batch's source rule (`DownloadSourceRule` raw value); nil is `.standard`.
    public var sourceRule: String?
    /// Quality picked for this download as a height (2160, 1080, …); 0 is "Best available" and nil inherits
    /// Settings → Downloads quality. Optional so older queues still decode.
    public var qualityOverride: Int?

    public var phase: MediaDownloadPhase = .preparing
    public var waitingForWiFi = false
    public var error: String?
    public var completedAt: Int64?

    // The chosen stream.
    public var streamLabel: String?
    public var quality: String?
    public var container: StreamContainer?
    public var headers: [String: String] = [:]
    /// The file the player opens, relative to the item's folder (`index.m3u8`, `video.mp4`).
    public var entryPath: String?
    public var resources: [DownloadResource] = []
    public var subtitles: [SavedSubtitle] = []
    /// Paths already on disk.
    public var done: Set<String> = []
    /// Bytes on disk, and the full size when the server said (single files).
    public var bytes: Int64 = 0
    public var expectedBytes: Int64?

    public init(
        episodeID: Int64,
        mediaID: Int64,
        sourceID: Int64,
        mediaTitle: String,
        mediaKind: Int,
        episodeTitle: String,
        episodeNumber: Double,
        season: Int? = nil,
        episodeURL: String,
        category: String? = nil,
        artworkURL: String? = nil,
        queuedAt: Int64
    ) {
        id = Self.makeID(episodeID: episodeID, queuedAt: queuedAt)
        self.episodeID = episodeID
        self.mediaID = mediaID
        self.sourceID = sourceID
        self.mediaTitle = mediaTitle
        self.mediaKind = mediaKind
        self.episodeTitle = episodeTitle
        self.episodeNumber = episodeNumber
        self.season = season
        self.episodeURL = episodeURL
        self.category = category
        self.artworkURL = artworkURL
        self.queuedAt = queuedAt
    }

    public static func makeID(episodeID: Int64, queuedAt: Int64) -> String {
        "media-episode-\(episodeID)-\(queuedAt)"
    }

    /// Subtitles are optional: one missing file never fails the episode.
    public func isOptional(_ path: String) -> Bool {
        subtitles.contains { $0.path == path }
    }

    /// The files that must arrive before the item is complete.
    public var required: [DownloadResource] {
        resources.filter { !isOptional($0.path) }
    }

    /// 0 … 1: bytes for a single file whose size is known, else files done.
    public var progress: Double {
        if phase == .downloaded {
            return 1
        }
        if let expectedBytes, expectedBytes > 0, required.count <= 1 {
            return min(1, Double(bytes) / Double(expectedBytes))
        }
        let total = required.count
        guard total > 0 else { return 0 }
        return Double(required.count(where: { done.contains($0.path) })) / Double(total)
    }

    public var isComplete: Bool {
        !required.isEmpty && required.allSatisfy { done.contains($0.path) }
    }

    /// A fresh attempt: same episode, new id, nothing chosen yet.
    public func retried(at now: Int64) -> MediaDownloadItem {
        var item = MediaDownloadItem(
            episodeID: episodeID,
            mediaID: mediaID,
            sourceID: sourceID,
            mediaTitle: mediaTitle,
            mediaKind: mediaKind,
            episodeTitle: episodeTitle,
            episodeNumber: episodeNumber,
            season: season,
            episodeURL: episodeURL,
            category: category,
            artworkURL: artworkURL,
            queuedAt: now
        )
        item.phase = .preparing
        item.batchID = batchID
        item.batchTitle = batchTitle
        item.sourceRule = sourceRule
        item.qualityOverride = qualityOverride
        return item
    }
}

/// The network as the queue cares about it.
public struct DownloadNetwork: Sendable, Equatable {
    public var online: Bool
    /// Cellular, a hotspot or Low Data Mode.
    public var expensive: Bool

    public init(online: Bool, expensive: Bool) {
        self.online = online
        self.expensive = expensive
    }
}

/// The queue's rules, apart from URLSession: which items run, wait or pause. `schedule` says what to start and
/// what to stop; the download center does the work and reports back.
public struct MediaDownloadQueue: Codable, Sendable, Equatable {
    public var items: [MediaDownloadItem] = []
    /// Pause all (the Downloads screen's button).
    public var pausedAll = false

    public init(items: [MediaDownloadItem] = [], pausedAll: Bool = false) {
        self.items = items
        self.pausedAll = pausedAll
    }

    public subscript(id: String) -> MediaDownloadItem? {
        items.first { $0.id == id }
    }

    /// The download for an episode (the newest attempt).
    public func item(episodeID: Int64) -> MediaDownloadItem? {
        items.last { $0.episodeID == episodeID }
    }

    public mutating func update(_ id: String, _ change: (inout MediaDownloadItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    /// Adds a new download unless the episode already has one that isn't failed. Returns whether it was added.
    @discardableResult
    public mutating func enqueue(_ item: MediaDownloadItem) -> Bool {
        if let existing = self.item(episodeID: item.episodeID), existing.phase != .failed {
            return false
        }
        items.removeAll { $0.episodeID == item.episodeID }
        var item = item
        item.phase = .preparing
        items.append(item)
        return true
    }

    /// Preparing is done: the item waits for its turn.
    public mutating func prepared(_ id: String) {
        update(id) { item in
            if item.phase == .preparing {
                item.phase = .queued
            }
        }
    }

    public mutating func pause(_ id: String) {
        update(id) { item in
            if item.phase.isActive {
                item.phase = .paused
                item.waitingForWiFi = false
            }
        }
    }

    /// Resuming one item while everything is paused resumes the whole queue.
    public mutating func resume(_ id: String) {
        if pausedAll {
            resumeAll()
        }
        update(id) { item in
            if item.phase == .paused {
                item.phase = item.resources.isEmpty ? .preparing : .queued
            }
        }
    }

    public mutating func pauseAll() {
        pausedAll = true
        for index in items.indices where items[index].phase.isActive && items[index].phase != .preparing {
            items[index].phase = .paused
            items[index].waitingForWiFi = false
        }
    }

    public mutating func resumeAll() {
        pausedAll = false
        for index in items.indices where items[index].phase == .paused {
            items[index].phase = items[index].resources.isEmpty ? .preparing : .queued
        }
    }

    public mutating func fail(_ id: String, _ message: String) {
        update(id) { item in
            item.phase = .failed
            item.error = message
            item.waitingForWiFi = false
        }
    }

    public mutating func complete(_ id: String, at now: Int64) {
        update(id) { item in
            item.phase = .downloaded
            item.completedAt = now
            item.error = nil
            item.waitingForWiFi = false
        }
    }

    /// Replaces a failed (or any unfinished) attempt with a fresh one; returns its id.
    @discardableResult
    public mutating func retry(_ id: String, at now: Int64) -> String? {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].phase != .downloaded else {
            return nil
        }
        let fresh = items[index].retried(at: now)
        items[index] = fresh
        return fresh.id
    }

    @discardableResult
    public mutating func remove(_ id: String) -> MediaDownloadItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    /// Queued, preparing, downloading or waiting items: work a background wake should start.
    public var hasUnfinishedDownloads: Bool {
        items.contains { [.preparing, .queued, .downloading, .waiting].contains($0.phase) }
    }

    /// What to start and what to stop, given how many may run at once and the network. Items that can't run on
    /// this network wait (and running ones stop); waiting ones go back in line once it allows them.
    public mutating func schedule(limit: Int, network: DownloadNetwork, wifiOnly: Bool) -> (
        start: [String],
        stop: [String]
    ) {
        let allowed = network.online && !(wifiOnly && network.expensive)
        var stop: [String] = []
        var start: [String] = []
        for index in items.indices {
            let phase = items[index].phase
            if !allowed, phase == .downloading || phase == .queued || phase == .waiting {
                if phase == .downloading {
                    stop.append(items[index].id)
                }
                items[index].phase = .waiting
                items[index].waitingForWiFi = network.online
            } else if allowed, phase == .waiting {
                items[index].phase = .queued
                items[index].waitingForWiFi = false
            }
        }
        guard allowed, !pausedAll else { return (start, stop) }
        var running = items.count { $0.phase == .downloading }
        for index in items.indices where items[index].phase == .queued {
            guard running < max(1, limit) else { break }
            items[index].phase = .downloading
            running += 1
            start.append(items[index].id)
        }
        return (start, stop)
    }

    /// Every catalog bulk download still represented in the queue, oldest first.
    public var batchSummaries: [DownloadBatchSummary] {
        var order: [String] = []
        var groups: [String: [MediaDownloadItem]] = [:]
        for item in items {
            guard let batchID = item.batchID else { continue }
            if groups[batchID] == nil {
                order.append(batchID)
            }
            groups[batchID, default: []].append(item)
        }
        return order.map { batchID in
            let list = groups[batchID] ?? []
            return DownloadBatchSummary(
                id: batchID,
                title: list.first?.batchTitle,
                total: list.count,
                downloaded: list.count { $0.phase == .downloaded },
                failed: list.count { $0.phase == .failed },
                paused: list.count { $0.phase == .paused },
                active: list.count { $0.phase.isActive }
            )
        }
    }

    /// Forgets a batch: its card goes away, the downloads themselves carry on.
    public mutating func clearBatch(_ batchID: String) {
        for index in items.indices where items[index].batchID == batchID {
            items[index].batchID = nil
            items[index].batchTitle = nil
        }
    }
}

/// One catalog bulk download's standing, for the Downloads screen's batch card.
public struct DownloadBatchSummary: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String?
    public var total: Int
    public var downloaded: Int
    public var failed: Int
    public var paused: Int
    /// Preparing, queued, downloading or waiting.
    public var active: Int

    public init(id: String, title: String?, total: Int, downloaded: Int, failed: Int, paused: Int, active: Int) {
        self.id = id
        self.title = title
        self.total = total
        self.downloaded = downloaded
        self.failed = failed
        self.paused = paused
        self.active = active
    }

    /// Nothing is still on its way or paused: the batch is done, one way or another.
    public var isFinished: Bool {
        active == 0 && paused == 0
    }
}
