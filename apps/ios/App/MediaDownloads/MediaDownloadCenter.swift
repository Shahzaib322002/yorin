import Foundation
import MangaData
import MediaCore
import Network
import Observation
import os

/// The episode download queue and what is on disk: the app's side of `MediaDownloadQueue`. It prepares items
/// (asks the source for streams, checks them, plans the files), hands them to the background sessions of
/// `MediaDownloadEngine`, follows the network for Wi-Fi only, and keeps everything in `index.json` next to the
/// downloads so the queue survives a relaunch. The player asks it for a downloaded copy first.
@MainActor
@Observable
final class MediaDownloadCenter {
    static let shared = MediaDownloadCenter()
    /// The label a downloaded copy plays under (never remembered as the title's stream).
    static let localLabel = "Downloaded"

    private(set) var queue: MediaDownloadQueue
    /// Online and whether the connection is expensive, as last seen.
    private(set) var network = DownloadNetwork(online: true, expensive: false)

    @ObservationIgnored let engine: MediaDownloadEngine
    @ObservationIgnored let settings: MediaDownloadSettings
    /// Finds an item's streams; set once the app model exists (`configure(app:)`).
    @ObservationIgnored var resolver: ((MediaDownloadItem) async throws -> [MediaStream])?
    @ObservationIgnored var preparer = MediaDownloadPreparer()
    /// Called when the device comes back online (the trackers' retry queue listens).
    @ObservationIgnored var onReconnect: [@MainActor () -> Void] = []
    @ObservationIgnored var now: () -> Date = Date.init

    @ObservationIgnored private let indexURL: URL
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var preparing: Set<String> = []
    /// The stream picked in "Download from…", by item id, for its first attempt.
    @ObservationIgnored private var pinned: [String: MediaStream] = [:]
    /// Batch items the user explicitly retried or resumed: they prepare at once instead of waiting for their
    /// place in the batch (see `pumpPrepares`).
    @ObservationIgnored private var urgentPrepares: Set<String> = []
    /// Transient download speeds, never persisted: the smoothed rate per item, the value last shown, and when
    /// it was shown (the display updates at most twice a second). Cleared whenever an item stops.
    @ObservationIgnored private var speedTrackers: [String: DownloadSpeedTracker] = [:]
    /// Read by the speed extension in MediaDownloadSpeed.swift, so this one is internal, not private.
    @ObservationIgnored var displayedSpeeds: [String: Double] = [:]
    @ObservationIgnored private var lastSpeedDisplayAt: [String: Date] = [:]
    /// Remuxes running right now; the system's background-session completion handler is held while any is.
    @ObservationIgnored private var remuxesInFlight = 0
    /// Items already being remuxed, so a second finish event cannot start a second export of the same files.
    @ObservationIgnored private var remuxing: Set<String> = []
    /// Remuxes waiting for a slot: at most two exports run at once, however many downloads finish together
    /// (with 20 at once, an uncapped burst of exports is a memory spike).
    @ObservationIgnored private var remuxQueue: [(id: String, folder: URL, entry: String, finishing: Bool)] = []
    /// When an item's progress last reached the queue, so 20 running downloads don't churn the UI per event.
    @ObservationIgnored private var lastProgressAt: [String: Date] = [:]
    /// A background wake's run was cut short by iOS; the wait loop in runBackgroundDownloads stops with it.
    @ObservationIgnored private var backgroundRunExpired = false
    private static let logger = Logger(subsystem: "Tachiyomi", category: "media-downloads")

    init(root: URL = MediaDownloadCenter.defaultRoot, settings: MediaDownloadSettings = .shared) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = root
        try? excluded.setResourceValues(values)
        engine = MediaDownloadEngine(root: root)
        self.settings = settings
        indexURL = root.appendingPathComponent("index.json")
        queue = (try? Data(contentsOf: root.appendingPathComponent("index.json")))
            .flatMap { try? JSONDecoder().decode(MediaDownloadQueue.self, from: $0) } ?? MediaDownloadQueue()
        engine.onEvent = { [weak self] event in self?.handle(event) }
        engine.shouldDelayBackgroundCompletion = { [weak self] _ in
            (self?.remuxesInFlight ?? 0) > 0 || !(self?.remuxQueue.isEmpty ?? true)
        }
        startMonitoring()
    }

    static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("MediaDownloads", isDirectory: true)
    }

    var items: [MediaDownloadItem] {
        queue.items
    }

    /// Unfinished items, in queue order.
    var active: [MediaDownloadItem] {
        queue.items.filter { $0.phase != .downloaded }
    }

    var downloaded: [MediaDownloadItem] {
        queue.items.filter { $0.phase == .downloaded }
    }

    func item(episodeID: Int64) -> MediaDownloadItem? {
        queue.item(episodeID: episodeID)
    }

    var totalBytes: Int64 {
        downloaded.reduce(0) { $0 + $1.bytes }
    }

    /// Space per title, biggest first.
    var bytesByTitle: [TitleUsage] {
        let groups = Dictionary(grouping: downloaded, by: \.mediaID)
        return groups.map { id, list in
            TitleUsage(
                mediaID: id,
                title: list[0].mediaTitle,
                kind: list[0].mediaKind,
                bytes: list.reduce(0) { $0 + $1.bytes }
            )
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// One title's downloads on disk.
    struct TitleUsage {
        var mediaID: Int64
        var title: String
        var kind: Int
        var bytes: Int64
    }

    // MARK: Setup

    /// Streams come from the title's source, or the Stremio add-ons for Stremio items. Called once at launch;
    /// unfinished downloads carry on.
    func configure(app: AppModel) {
        resolver = { [weak app] item in
            guard let app else { return [] }
            if item.sourceID == MediaRecord.stremioSourceID {
                await app.media.stremio.start()
                let loader = MediaDetailModel.stremioDownloadLoader(hub: app.media.stremio)
                return try await loader(item.episodeURL, nil)
            }
            if let client = try? await app.media.jellyfin.client(item.sourceID) {
                return try await JellyfinHub.loader(client: client, reporter: nil)(item.episodeURL, nil)
            }
            if let browser = try? await app.media.shares.browser(item.sourceID) {
                return try await ShareHub.loader(browser)(item.episodeURL, nil)
            }
            await app.media.start()
            guard let host = await app.media.host(for: item.sourceID) else {
                throw MediaPlaybackError.sourceMissing(app.media.sourceName(id: item.sourceID))
            }
            // Sources that read sub / dub from the episode address get the download's kind there too.
            return try await MediaPlaybackBuilder.loader(host: host, sourceID: item.sourceID)(
                SubDubChoice.episodeURL(item.episodeURL, kind: item.category.map { StreamKind(raw: $0) }),
                item.category
            )
        }
        for item in queue.items {
            switch item.phase {
            case .downloading: queue.update(item.id) { $0.phase = .queued }
            case .preparing: prepare(item.id)
            default: break
            }
        }
        // Downloads finished before the remux existed (or whose remux failed) are still segments; convert
        // them now so they play offline as one file, without re-downloading.
        for item in queue.items where item.phase == .downloaded {
            remuxCompletedItem(item.id)
        }
        schedule()
        onReconnect.append { [weak app] in
            guard let app else { return }
            Task { await app.mediaTracking.processQueue(force: true) }
        }
    }

    // MARK: Actions

    /// Queues an episode; nothing happens when it is already queued or downloaded.
    func download(_ item: MediaDownloadItem) {
        download(item, from: nil)
    }

    /// Queues an episode with the stream picked in "Download from…" tried first (the title's other downloadable
    /// streams stay behind it for failover).
    func download(_ item: MediaDownloadItem, from stream: MediaStream?) {
        if let stream {
            pinned[item.id] = stream
        }
        guard queue.enqueue(item) else { return }
        Haptics.play(.press)
        save()
        prepare(item.id)
        MediaDownloadBackgroundTask.schedule()
    }

    /// Queues a whole catalog batch at once: one save, one haptic. The items prepare as they near the front
    /// of the queue (`pumpPrepares`), not all at once.
    func downloadBatch(_ items: [MediaDownloadItem]) {
        var added = 0
        for item in items where queue.enqueue(item) {
            added += 1
        }
        guard added > 0 else { return }
        Haptics.play(.press)
        save()
        pumpPrepares()
        MediaDownloadBackgroundTask.schedule()
    }

    /// Catalog bulk downloads still in the queue, for the Downloads screen's batch cards.
    var batchSummaries: [DownloadBatchSummary] {
        queue.batchSummaries
    }

    /// Retries a batch's failed downloads, with fresh stream URLs, prepared at once.
    func retryFailed(batchID: String) {
        for item in queue.items where item.batchID == batchID && item.phase == .failed {
            retry(item.id)
        }
    }

    /// Removes a batch's card; the downloads themselves carry on.
    func dismissBatch(_ batchID: String) {
        queue.clearBatch(batchID)
        changed()
    }

    func pause(_ id: String) {
        engine.stop(id)
        clearSpeed(id)
        queue.pause(id)
        changed()
    }

    func resume(_ id: String) {
        clearSpeed(id)
        queue.resume(id)
        if queue[id]?.phase == .preparing {
            // An explicit resume prepares at once, even inside a batch.
            urgentPrepares.insert(id)
            prepare(id)
        }
        changed()
    }

    func pauseAll() {
        for item in queue.items where item.phase == .downloading {
            engine.stop(item.id)
            clearSpeed(item.id)
        }
        queue.pauseAll()
        changed()
    }

    func resumeAll() {
        for item in queue.items where item.phase == .paused {
            clearSpeed(item.id)
        }
        queue.resumeAll()
        for item in queue.items where item.phase == .preparing {
            prepare(item.id)
        }
        changed()
    }

    /// Starts over with fresh stream URLs (they expire).
    func retry(_ id: String) {
        engine.remove(id)
        clearSpeed(id)
        guard let fresh = queue.retry(id, at: Int64(now().timeIntervalSince1970 * 1000)) else { return }
        save()
        // An explicit retry prepares at once, even inside a batch.
        urgentPrepares.insert(fresh)
        prepare(fresh)
    }

    /// Cancels an unfinished download or deletes a finished one.
    func delete(_ id: String) {
        engine.remove(id)
        clearSpeed(id)
        queue.remove(id)
        changed()
    }

    func delete(episodeID: Int64) {
        for item in queue.items where item.episodeID == episodeID {
            delete(item.id)
        }
    }

    /// Every download of one title.
    func delete(mediaID: Int64) {
        for item in queue.items where item.mediaID == mediaID {
            engine.remove(item.id)
            clearSpeed(item.id)
            queue.remove(item.id)
        }
        changed()
    }

    func removeAll() {
        for item in queue.items {
            engine.remove(item.id)
            clearSpeed(item.id)
        }
        queue = MediaDownloadQueue()
        changed()
    }

    /// Delete after watching: the episode reached the watched mark and the player moved on or closed.
    func watchedAndLeft(episodeID: Int64) {
        guard settings.deleteAfterWatching, let item = queue.item(episodeID: episodeID), item.phase == .downloaded
        else { return }
        delete(item.id)
    }

    /// Wi-Fi only or the number at once changed: running items restart under the new rules.
    func settingsChanged() {
        for item in queue.items where item.phase == .downloading {
            engine.stop(item.id)
            clearSpeed(item.id)
            queue.update(item.id) { $0.phase = .queued }
        }
        changed()
    }

    // MARK: Offline playback

    /// The downloaded copy of an episode as a stream the player opens first, with its saved subtitles.
    func localStream(episodeID: Int64) -> MediaStream? {
        guard let item = queue.item(episodeID: episodeID), item.phase == .downloaded,
              let entry = item.entryPath else { return nil }
        let folder = engine.folder(for: item.id)
        let url = folder.appendingPathComponent(entry)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let subtitles = item.subtitles.compactMap { saved -> SubtitleRef? in
            let file = folder.appendingPathComponent(saved.path)
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return SubtitleRef(url: file.absoluteString, label: saved.label, lang: saved.lang, format: saved.format)
        }
        return MediaStream(
            url: url.absoluteString,
            quality: item.quality,
            label: Self.localLabel,
            container: entry.hasSuffix(".m3u8") ? .hls : .mp4,
            kind: StreamKind(raw: item.category),
            subtitles: subtitles
        )
    }

    static func isLocal(_ stream: MediaStream) -> Bool {
        stream.label == localLabel && stream.url.hasPrefix("file:")
    }

    // MARK: Preparing

    /// Asks for an item to be prepared. Downloads queued one by one (and a title page's episode bulk, which
    /// has no batch) prepare at once, as they always have. A catalog batch's items prepare only as they near
    /// the front of the queue: queueing fifty at once must not fire fifty stream lookups, add fifty torrents
    /// to the debrid accounts, and mint fifty links that expire long before their download slot.
    private func prepare(_ id: String) {
        pumpPrepares()
    }

    /// Starts preparing every item that may: non-batch items always, batch items when fewer than
    /// `concurrent + 1` active items are ahead of them (so the next downloads are ready as slots free) and
    /// fewer than four batch prepares are already running. Called whenever the queue changes.
    private func pumpPrepares() {
        let aheadLimit = settings.concurrent + 1
        var batchInFlight = preparing.count { queue[$0]?.batchID != nil }
        var activeAhead = 0
        for item in queue.items {
            if item.phase == .preparing, !preparing.contains(item.id) {
                if item.batchID == nil || urgentPrepares.contains(item.id) {
                    startPrepare(item.id)
                } else if !queue.pausedAll, activeAhead < aheadLimit, batchInFlight < 4 {
                    // Paused-all holds the batch where it is; without this, pausing everything would make
                    // every remaining batch item "near the front" and prepare the lot.
                    batchInFlight += 1
                    startPrepare(item.id)
                }
            }
            if item.phase.isActive {
                activeAhead += 1
            }
        }
    }

    private func startPrepare(_ id: String) {
        guard !preparing.contains(id), let item = queue[id], item.phase == .preparing else { return }
        preparing.insert(id)
        let settings = settings
        // A quality picked for this download (bulk sheet) wins over Settings; 0 there means Best available.
        let quality: Int? = item.qualityOverride.map { $0 > 0 ? $0 : nil } ?? settings.quality
        let preferences = StreamPreferences(
            kind: item.category.map { StreamKind(raw: $0) },
            rememberedLabel: StreamMemory.shared.label(mediaID: item.mediaID),
            quality: quality,
            supportsMKV: false
        )
        let subtitles = settings.saveSubtitles
        let preparer = preparer
        let folder = engine.folder(for: id)
        let picked = pinned.removeValue(forKey: id)
        let remembered = DownloadSourceMemory.shared.label(mediaID: item.mediaID)
        let rule = item.sourceRule.flatMap(DownloadSourceRule.init(rawValue:)) ?? .standard
        Task {
            defer {
                preparing.remove(id)
                urgentPrepares.remove(id)
                pumpPrepares()
            }
            do {
                guard let resolver else { throw MediaDownloadPreparer.Failure.noStream("Media isn't ready yet") }
                let streams = try await resolver(item)
                let candidates = Self.candidates(
                    streams,
                    picked: picked,
                    remembered: remembered,
                    preferences: preferences,
                    rule: rule
                )
                if candidates.isEmpty, let why = DownloadSources.unavailable(streams) {
                    throw MediaDownloadPreparer.Failure.unavailable(why)
                }
                let plan = try await preparer.plan(
                    candidates: candidates,
                    quality: quality,
                    subtitles: subtitles,
                    resolve: Self.resolveDebrid
                )
                try Self.write(plan.playlists, into: folder)
                guard queue[id]?.phase == .preparing || queue[id]?.phase == .paused else { return }
                queue.update(id) { item in
                    item.streamLabel = plan.stream.label
                    item.quality = plan.stream.quality
                    item.container = plan.entryPath.hasSuffix(".m3u8") ? .hls : .mp4
                    item.headers = plan.stream.headers
                    item.entryPath = plan.entryPath
                    item.resources = plan.resources
                    item.subtitles = plan.subtitles
                    item.expectedBytes = plan.expectedBytes
                    item.done = Set(plan.playlists.keys)
                }
                queue.prepared(id)
            } catch {
                guard queue[id] != nil else { return }
                Self.logger.error("Prepare failed: \(error.localizedDescription, privacy: .public)")
                queue.fail(id, error.localizedDescription)
            }
            changed()
        }
    }

    /// The order streams are tried in: the picked one first, then the batch rule's order (`.standard` is the
    /// remembered source's, then the rest best first). Web streams are ranked as before; torrents and MKV
    /// never download.
    static func candidates(
        _ streams: [MediaStream],
        picked: MediaStream?,
        remembered: String?,
        preferences: StreamPreferences,
        rule: DownloadSourceRule = .standard
    ) -> [MediaStream] {
        let web = DownloadStreamChoice.candidates(
            streams.filter { !DownloadSources.isDebridPlaceholder($0.url) },
            preferences: preferences
        ) { SharedMirrorHealth.shared.isDead(url: $0.url) }
        let debrid = streams.filter {
            DownloadSources.isDebridPlaceholder($0.url) && DownloadSources.isDownloadable($0)
        }
        var ordered = DownloadSources.ordered(
            web: web,
            debrid: debrid,
            remembered: remembered,
            rule: rule,
            quality: preferences.quality
        )
        if let picked, DownloadSources.isDownloadable(picked) {
            ordered = [picked] + ordered.filter { $0.url != picked.url }
        }
        return ordered
    }

    /// A TorBox or Real-Debrid placeholder becomes that service's HTTPS link (the torrent is added to the account
    /// if needed).
    nonisolated static func resolveDebrid(_ stream: MediaStream) async throws -> MediaStream {
        guard DownloadSources.isDebridPlaceholder(stream.url) else { return stream }
        if RealDebridStreams.isPlaceholder(stream.url) {
            return try await RealDebridService.shared.start(offer: stream.url)
        }
        return try await TorBoxService.shared.start(offer: stream.url)
    }

    private nonisolated static func write(_ playlists: [String: String], into folder: URL) throws {
        for (path, text) in playlists {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(text.utf8).write(to: file, options: .atomic)
        }
    }

    // MARK: Engine events

    private func handle(_ event: MediaDownloadEngine.Event) {
        switch event {
        case let .finished(id, path, bytes): fileFinished(id, path: path, bytes: bytes)
        case let .failed(id, path, message, _): fileFailed(id, path: path, message: message)
        case let .progress(id, _, written, expected): progressed(id, written: written, expected: expected)
        }
    }

    private func fileFinished(_ id: String, path: String, bytes: Int64) {
        do {
            guard queue[id] != nil else { return }
            queue.update(id) { item in
                guard item.done.insert(path).inserted else { return }
                if item.required.count <= 1, !item.isOptional(path) {
                    item.bytes = max(item.bytes, bytes)
                } else {
                    item.bytes += bytes
                }
            }
            if let total = queue[id]?.bytes {
                recordSpeed(id: id, bytes: total)
            }
            finishIfComplete(id)
        }
    }

    private func fileFailed(_ id: String, path: String, message: String) {
        do {
            guard let item = queue[id], item.phase == .downloading else { return }
            if item.isOptional(path) {
                queue.update(id) { item in
                    item.subtitles.removeAll { $0.path == path }
                    item.resources.removeAll { $0.path == path }
                }
                finishIfComplete(id)
                return
            }
            engine.stop(id, keepResumeData: false)
            clearSpeed(id)
            queue.fail(id, message)
            changed()
        }
    }

    private func progressed(_ id: String, written: Int64, expected: Int64) {
        do {
            recordSpeed(id: id, bytes: written)
            guard let item = queue[id], item.required.count <= 1 else { return }
            // Twenty running downloads report progress constantly; the queue (and any visible list) only
            // needs it twice a second per item. The finish event sets the final size.
            let at = now()
            if expected <= 0 || written < expected,
               let last = lastProgressAt[id], at.timeIntervalSince(last) < 0.5 {
                return
            }
            lastProgressAt[id] = at
            let before = item.progress
            queue.update(id) { item in
                item.bytes = written
                if expected > 0 {
                    item.expectedBytes = expected
                }
            }
            if let after = queue[id]?.progress, after - before >= 0.01 || after >= 1 {
                saveSoon()
            }
            publishWidgets()
        }
    }

    private func finishIfComplete(_ id: String) {
        guard let item = queue[id], item.phase == .downloading else { return }
        guard item.resources.allSatisfy({ item.done.contains($0.path) }) else {
            saveSoon()
            return
        }
        // HLS downloads finish as segments; turn them into one file before the episode counts as downloaded.
        if MediaDownloadRemuxer.isEligible(entryPath: item.entryPath) {
            remuxIfNeeded(id)
            return
        }
        completeDownload(id)
    }

    /// Marks the item downloaded, with the folder's size. The phase stays `.downloading` until this runs, so a
    /// remux (or a pause/delete in the meantime) cannot complete an item that is no longer finishing.
    private func completeDownload(_ id: String) {
        guard let item = queue[id], item.phase == .downloading else { return }
        let size = Self.size(of: engine.folder(for: id))
        queue.update(id) { $0.bytes = size }
        queue.complete(id, at: Int64(now().timeIntervalSince1970 * 1000))
        clearSpeed(id)
        changed()
    }

    /// Converts a finished HLS download to one file (`video.mp4`, or `video.ts` when the export fails and the
    /// segments are joined instead), then completes it. Only when both fail is the segmented copy kept —
    /// the conversion never fails a download. If the item was paused, retried or deleted while the (local,
    /// fast) conversion ran, nothing is applied and nothing is completed.
    private func remuxIfNeeded(_ id: String) {
        guard let item = queue[id], let entry = item.entryPath else {
            completeDownload(id)
            return
        }
        remux(id: id, folder: engine.folder(for: id), entry: entry, finishing: true)
    }

    /// Converts an already-downloaded HLS copy that is still segments — finished before the remux existed, or
    /// whose conversion failed and was completed as segments. The item stays downloaded; on success it points
    /// at the single file and the segments are deleted, so it plays offline without re-downloading. On failure
    /// it is left exactly as it is, and the next launch tries again.
    private func remuxCompletedItem(_ id: String) {
        guard let item = queue[id], item.phase == .downloaded,
              let entry = item.entryPath,
              MediaDownloadRemuxer.isEligible(entryPath: entry)
        else { return }
        remux(id: id, folder: engine.folder(for: id), entry: entry, finishing: false)
    }

    /// The shared single-file conversion: tries the AVFoundation export to `video.mp4`, and if that fails
    /// joins the segments into `video.ts` instead — either way the item points at one plain file and the
    /// segments are deleted. Only when both fail is the segmented copy kept. `finishing` items are completed
    /// afterwards; already-downloaded items are just saved.
    private func remux(id: String, folder: URL, entry: String, finishing: Bool) {
        guard !remuxing.contains(id), !remuxQueue.contains(where: { $0.id == id }) else { return }
        // At most two exports at once: with 20 downloads running, finishes bunch up, and a burst of
        // AVFoundation exports is a memory spike. The item stays `.downloading` while it waits its turn.
        guard remuxesInFlight < 2 else {
            remuxQueue.append((id: id, folder: folder, entry: entry, finishing: finishing))
            return
        }
        startRemux(id: id, folder: folder, entry: entry, finishing: finishing)
    }

    private func pumpRemuxes() {
        while remuxesInFlight < 2, !remuxQueue.isEmpty {
            let next = remuxQueue.removeFirst()
            guard queue[next.id] != nil else { continue }
            startRemux(id: next.id, folder: next.folder, entry: next.entry, finishing: next.finishing)
        }
    }

    private func startRemux(id: String, folder: URL, entry: String, finishing: Bool) {
        let remuxer = MediaDownloadRemuxer()
        remuxing.insert(id)
        remuxesInFlight += 1
        // Extra time to finish the export if the app is backgrounded. If the system ends it anyway, the item
        // stays .downloading and the next launch (or wake) remuxes again — nothing is half-applied.
        let backgroundTask = BackgroundTask.begin(name: "media-remux")
        Task { [weak self] in
            guard let self else {
                backgroundTask.end()
                return
            }
            defer {
                backgroundTask.end()
                remuxing.remove(id)
                remuxesInFlight -= 1
                pumpRemuxes()
                if remuxesInFlight == 0, remuxQueue.isEmpty {
                    engine.releaseAllDelayedBackgroundCompletions()
                }
            }
            do {
                let output: URL
                let single: String
                do {
                    output = try await remuxer.remux(folder: folder, entryPath: entry)
                    single = MediaDownloadRemuxer.outputPath
                } catch {
                    Self.logger.info(
                        "Remux export failed, joining segments instead: \(error.localizedDescription, privacy: .public)"
                    )
                    output = try remuxer.concatenate(folder: folder, entryPath: entry)
                    single = MediaDownloadRemuxer.fallbackPath
                }
                guard let current = queue[id],
                      finishing ? current.phase == .downloading : current.phase == .downloaded,
                      current.entryPath == entry
                else {
                    return
                }
                let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                    .map(Int64.init) ?? 0
                MediaDownloadRemuxer.removeSegmentFiles(
                    in: folder,
                    keeping: Set(current.subtitles.map(\.path)).union([single])
                )
                queue.update(id) { item in
                    item = MediaDownloadRemuxer.applySingleFile(to: item, folder: folder, output: single, size: size)
                }
                Self.logger.info("Remuxed HLS download to \(single, privacy: .public): \(id, privacy: .public)")
            } catch {
                Self.logger.error(
                    "Remux failed, keeping segmented copy: \(error.localizedDescription, privacy: .public)"
                )
            }
            if finishing {
                completeDownload(id)
            } else {
                save()
            }
        }
    }

    // MARK: Download speed

    /// Feeds a byte count into the item's smoothed rate. The displayed value only moves twice a second.
    private func recordSpeed(id: String, bytes: Int64) {
        let at = now()
        var tracker = speedTrackers[id] ?? DownloadSpeedTracker()
        tracker.record(bytes: bytes, at: at)
        speedTrackers[id] = tracker
        guard let rate = tracker.bytesPerSecond, rate > 0 else { return }
        if let last = lastSpeedDisplayAt[id], at.timeIntervalSince(last) < 0.5 {
            return
        }
        displayedSpeeds[id] = rate
        lastSpeedDisplayAt[id] = at
    }

    /// Forgets an item's speed: pause, stop, failure, retry, deletion and completion.
    private func clearSpeed(_ id: String) {
        speedTrackers.removeValue(forKey: id)
        displayedSpeeds.removeValue(forKey: id)
        lastSpeedDisplayAt.removeValue(forKey: id)
        lastProgressAt.removeValue(forKey: id)
    }

    // MARK: Background downloads

    /// Queued, preparing, downloading or waiting items: work a background wake should start.
    var hasUnfinishedDownloads: Bool {
        queue.hasUnfinishedDownloads
    }

    /// A background wake's work: re-prepare anything stuck in `.preparing` (its foreground playlist fetch
    /// may have been suspended with the app), start what is queued, then wait until nothing is running any
    /// more. Launch already does the re-prepare/start once; this covers wakes where the app was only
    /// suspended. Schedule (wifiOnly, network) is the same as in the foreground.
    func runBackgroundDownloads() async {
        backgroundRunExpired = false
        for item in queue.items where item.phase == .preparing {
            prepare(item.id)
        }
        schedule()
        // Wait only while work is actually running. Batch items still gated in `.preparing` (behind waiting
        // or paused items) must not hold the wake open until it expires; completions pump the next prepares
        // and downloads through `changed()`, so the chain keeps itself going.
        while !backgroundRunExpired,
              queue.items.contains(where: { $0.phase == .downloading }) || !preparing.isEmpty {
            if Task.isCancelled { break }
            try? await Task.sleep(for: .seconds(5))
        }
        MediaDownloadBackgroundTask.schedule()
    }

    /// The background wake is ending: stop running items without failing them, so the next wake (or launch)
    /// resumes them from `.queued`.
    func cancelBackgroundRun() {
        backgroundRunExpired = true
        for item in queue.items where item.phase == .downloading {
            engine.stop(item.id)
            clearSpeed(item.id)
            queue.update(item.id) { $0.phase = .queued }
        }
        save()
    }

    nonisolated static func size(of folder: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    // MARK: Scheduling and saving

    private func changed() {
        schedule()
        save()
        publishWidgets()
    }

    /// The Home Screen widget and the download Live Activity follow the queue: the widget's rows (throttled
    /// inside the publisher) and the one Live Activity for the first downloading item (throttled there).
    private func publishWidgets() {
        WidgetDataPublisher.shared.publishDownloads(center: self)
        let item = queue.items.first { $0.phase == .downloading }
        let rate = item.flatMap { speedBytesPerSecond(for: $0.id) }
        let eta = item.flatMap { item in rate.flatMap { DownloadETA.secondsRemaining(for: item, bytesPerSecond: $0) } }
        // The activity itself is not Sendable, so it is never sent into a task: only Sendable values
        // (the item, the rate, the ETA) cross into this Task, and the async sync awaits on the MainActor.
        Task { await DownloadLiveActivity.sync(item: item, rate: rate, etaSeconds: eta) }
    }

    private func schedule() {
        let wifiOnly = settings.wifiOnly
        let plan = queue.schedule(limit: settings.concurrent, network: network, wifiOnly: wifiOnly)
        for id in plan.stop {
            engine.stop(id)
            clearSpeed(id)
        }
        for id in plan.start {
            if let item = queue[id] {
                engine.start(item, wifiOnly: wifiOnly)
                // Everything may already be on disk (files that finished while paused).
                finishIfComplete(id)
            }
        }
        if !plan.start.isEmpty || !plan.stop.isEmpty {
            save()
        }
        // Slots may have freed (or filled): batch items prepare as they near the front.
        pumpPrepares()
    }

    private func save() {
        saveTask?.cancel()
        saveTask = nil
        guard let data = try? JSONEncoder().encode(queue) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// Progress is saved at most every two seconds.
    private func saveSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func startMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            let state = DownloadNetwork(
                online: path.status == .satisfied,
                expensive: path.isExpensive || path.usesInterfaceType(.cellular)
            )
            Task { @MainActor in self?.networkChanged(state) }
        }
        monitor.start(queue: DispatchQueue(label: "media-downloads-network"))
    }

    func networkChanged(_ state: DownloadNetwork) {
        let cameBack = state.online && !network.online
        guard state != network else { return }
        network = state
        schedule()
        if cameBack {
            for listener in onReconnect {
                listener()
            }
        }
    }
}

extension MediaDownloadItem {
    /// A download for one stored episode of `media`.
    init?(
        media: MediaRecord,
        episode: PlayerEpisode,
        url: String,
        category: String?,
        asMovie: Bool,
        now: Date = Date()
    ) {
        guard let mediaID = media.id else { return nil }
        let isMovie = asMovie || media.kind == .movie
        self.init(
            episodeID: episode.id,
            mediaID: mediaID,
            sourceID: media.sourceID,
            mediaTitle: media.title,
            mediaKind: media.kind.rawValue,
            episodeTitle: isMovie ? media.title : episode.subtitle,
            episodeNumber: episode.number,
            season: episode.season,
            episodeURL: url,
            category: category,
            artworkURL: episode.stillURL?.absoluteString ?? media.backgroundURL ?? media.thumbnailURL,
            queuedAt: Int64(now.timeIntervalSince1970 * 1000)
        )
    }
}
