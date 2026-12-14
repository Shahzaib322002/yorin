import Foundation
import MediaCore
import Observation

/// Settings → Watching → Downloads and storage: how episodes download and how big the media caches may grow. The
/// names and defaults match Android's (`docs/media-offline.md`).
@MainActor
@Observable
final class MediaDownloadSettings {
    static let shared = MediaDownloadSettings()

    @ObservationIgnored let defaults: UserDefaults

    /// Download only on Wi-Fi (on by default): on mobile data items wait as "Waiting for Wi-Fi".
    var wifiOnly: Bool {
        didSet { defaults.set(wifiOnly, forKey: Keys.wifiOnly) }
    }

    /// Downloads at once: 1 to 20 (20 by default in this fork).
    var concurrent: Int {
        didSet { defaults.set(concurrent, forKey: Keys.concurrent) }
    }

    static let concurrentChoices = [1, 2, 3, 5, 10, 15, 20]

    /// Download quality as a height; nil is "Best available". 720p by default.
    var quality: Int? {
        didSet { defaults.set(quality ?? 0, forKey: Keys.quality) }
    }

    static let qualityChoices: [Int?] = [nil, 2160, 1080, 720, 480, 360]

    /// Save subtitles with downloads (on by default), up to 12 files per episode.
    var saveSubtitles: Bool {
        didSet { defaults.set(saveSubtitles, forKey: Keys.saveSubtitles) }
    }

    static let subtitleLimit = 12

    /// Delete after watching (off by default): once watched and the player moves on or closes.
    var deleteAfterWatching: Bool {
        didSet { defaults.set(deleteAfterWatching, forKey: Keys.deleteAfterWatching) }
    }

    /// Image cache limit in MB (covers, banners, stills); applies after a restart.
    var imageCacheMB: Int {
        didSet { defaults.set(imageCacheMB, forKey: Keys.imageCache) }
    }

    nonisolated static let imageCacheChoices = [100, 250, 500, 1000]

    /// Show info cache (AniList and ani.zip answers) limit in MB.
    var infoCacheMB: Int {
        didSet { defaults.set(infoCacheMB, forKey: Keys.infoCache) }
    }

    nonisolated static let infoCacheChoices = [25, 50, 100, 200]

    /// Stremio cache (catalogs, meta, streams) limit in MB.
    var stremioCacheMB: Int {
        didSet { defaults.set(stremioCacheMB, forKey: Keys.stremioCache) }
    }

    nonisolated static let stremioCacheChoices = [10, 25, 50, 100]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        wifiOnly = defaults.object(forKey: Keys.wifiOnly) as? Bool ?? true
        // Simultaneous downloads were capped at 3; this fork raises the cap to 20 and moves existing installs
        // to 20 once. After that the picker is the user's again and the stored value sticks.
        if defaults.bool(forKey: Keys.concurrentRaisedTo20) {
            let concurrent = defaults.integer(forKey: Keys.concurrent)
            self.concurrent = Self.concurrentChoices.contains(concurrent) ? concurrent : 20
        } else {
            self.concurrent = 20
            defaults.set(20, forKey: Keys.concurrent)
            defaults.set(true, forKey: Keys.concurrentRaisedTo20)
        }
        let quality = defaults.object(forKey: Keys.quality) as? Int ?? 720
        self.quality = quality > 0 ? quality : nil
        saveSubtitles = defaults.object(forKey: Keys.saveSubtitles) as? Bool ?? true
        deleteAfterWatching = defaults.bool(forKey: Keys.deleteAfterWatching)
        imageCacheMB = Self.stored(defaults, Keys.imageCache, choices: Self.imageCacheChoices, fallback: 250)
        infoCacheMB = Self.stored(defaults, Keys.infoCache, choices: Self.infoCacheChoices, fallback: 50)
        stremioCacheMB = Self.stored(defaults, Keys.stremioCache, choices: Self.stremioCacheChoices, fallback: 25)
    }

    /// The image cache limit read without the shared instance (the image loader starts before the UI).
    nonisolated static func storedImageCacheMB(_ defaults: UserDefaults = .standard) -> Int {
        stored(defaults, Keys.imageCache, choices: imageCacheChoices, fallback: 250)
    }

    private nonisolated static func stored(_ defaults: UserDefaults, _ key: String, choices: [Int], fallback: Int)
        -> Int {
        let value = defaults.integer(forKey: key)
        return choices.contains(value) ? value : fallback
    }

    enum Keys {
        static let wifiOnly = "media_download_wifi_only"
        static let concurrent = "media_download_concurrent"
        static let concurrentRaisedTo20 = "media_download_concurrent_raised_to_20"
        static let quality = "media_download_quality"
        static let saveSubtitles = "media_download_subtitles"
        static let deleteAfterWatching = "media_download_delete_after_watching"
        static let imageCache = "media_cache_images_mb"
        static let infoCache = "media_cache_info_mb"
        static let stremioCache = "media_cache_stremio_mb"
    }
}

/// The stream label a title last played on, per media id: Play (and downloads) try it first. A downloaded copy
/// never overwrites it.
@MainActor
final class StreamMemory {
    static let shared = StreamMemory()

    private let defaults: UserDefaults?
    private var labels: [String: String]
    private static let key = "media_stream_memory"

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        labels = defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func label(mediaID: Int64?) -> String? {
        mediaID.flatMap { labels[String($0)] }
    }

    func remember(_ label: String?, mediaID: Int64?) {
        guard let mediaID, let label, !label.isEmpty, labels[String(mediaID)] != label else { return }
        labels[String(mediaID)] = label
        defaults?.set(labels, forKey: Self.key)
    }

    // MARK: What the stream was (P2P or not, quality, size)

    private lazy var traits: [String: StreamTrait] = (defaults?.data(forKey: Self.traitKey))
        .flatMap { try? JSONDecoder().decode([String: StreamTrait].self, from: $0) } ?? [:]
    private static let traitKey = "media_stream_trait_memory"

    /// The kind and quality of the stream the title last played on (Continue with last source prefers the same).
    func trait(mediaID: Int64?) -> StreamTrait? {
        mediaID.flatMap { traits[String($0)] }
    }

    func remember(_ trait: StreamTrait, mediaID: Int64?) {
        guard let mediaID, traits[String(mediaID)] != trait else { return }
        traits[String(mediaID)] = trait
        if let data = try? JSONEncoder().encode(traits) {
            defaults?.set(data, forKey: Self.traitKey)
        }
    }
}
