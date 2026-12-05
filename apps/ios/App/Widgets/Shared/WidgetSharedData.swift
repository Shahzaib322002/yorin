import Foundation

/// The data the app publishes for its Home Screen widgets, in the App Group both targets read
/// (`group.app.yorin.ios`). Foundation only, so the app and the widget extension both compile it; the app formats
/// every string, the widget only draws them.
///
/// One file, `widget-data.json`, in the group container: Continue Watching (newest first) and the active
/// downloads. The widget reads it on its timeline; the app rewrites it whenever either list changes (throttled).
/// Nothing sensitive lives here: titles, progress and a media id to open, no keys or account data.
public enum WidgetSharedStore {
    /// The App Group the app and its widgets share.
    public static let groupIdentifier = "group.app.yorin.ios"
    /// The file in the group container.
    public static let fileName = "widget-data.json"

    /// The group container's URL, or nil without the App Group (an unsigned build without the entitlement, or
    /// the Friends build, which has no widget extension).
    public static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)
    }

    public static func fileURL(in container: URL? = containerURL()) -> URL? {
        container?.appendingPathComponent(fileName)
    }

    /// The last published data, or nil when nothing was ever published (or it can't be read).
    public static func read(from container: URL? = containerURL()) -> WidgetSharedData? {
        guard let url = fileURL(in: container),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(WidgetSharedData.self, from: data)
        else { return nil }
        return decoded
    }

    /// Replaces the published data (an atomic write, so the widget never reads half a file).
    public static func write(_ data: WidgetSharedData, to container: URL? = containerURL()) {
        guard let url = fileURL(in: container),
              let encoded = try? JSONEncoder().encode(data)
        else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? encoded.write(to: url, options: [.atomic])
    }
}

/// Everything the widgets show.
public struct WidgetSharedData: Codable, Sendable, Equatable {
    public var continueWatching: [WidgetContinueWatchingItem]
    public var downloads: [WidgetDownloadItem]
    public var updatedAt: Date

    public init(
        continueWatching: [WidgetContinueWatchingItem] = [],
        downloads: [WidgetDownloadItem] = [],
        updatedAt: Date = Date()
    ) {
        self.continueWatching = continueWatching
        self.downloads = downloads
        self.updatedAt = updatedAt
    }
}

/// One Continue Watching row: the title, its episode line ("S1·E5 · 12m left") and how far through the episode
/// the viewer is, and the link that opens the title (`yorin://media/<media id>`).
public struct WidgetContinueWatchingItem: Codable, Sendable, Hashable, Equatable, Identifiable {
    public var mediaID: Int64
    public var title: String
    public var detail: String
    /// 0…1 watched of the episode (0 when unknown).
    public var progress: Double

    public var id: Int64 { mediaID }

    public init(mediaID: Int64, title: String, detail: String, progress: Double) {
        self.mediaID = mediaID
        self.title = title
        self.detail = detail
        self.progress = progress
    }

    /// The URL tapping the row opens.
    public var deepLink: URL? {
        URL(string: "yorin://media/\(mediaID)")
    }
}

/// One active download: the title, its progress, and the speed and time left when known.
public struct WidgetDownloadItem: Codable, Sendable, Hashable, Equatable, Identifiable {
    public var id: String
    public var title: String
    /// 0…1 downloaded.
    public var progress: Double
    /// "2.4 MB/s", when the speed is known.
    public var speed: String?
    /// "3 min left", when the time left is known.
    public var timeLeft: String?
    /// "Downloading", "Queued", "Preparing", "Paused" or "Waiting for Wi-Fi".
    public var state: String

    public init(
        id: String,
        title: String,
        progress: Double,
        speed: String? = nil,
        timeLeft: String? = nil,
        state: String
    ) {
        self.id = id
        self.title = title
        self.progress = progress
        self.speed = speed
        self.timeLeft = timeLeft
        self.state = state
    }
}
