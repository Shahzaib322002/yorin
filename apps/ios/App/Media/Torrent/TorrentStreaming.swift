import CFNetwork
import Foundation
import OSLog
import MediaCore
import Observation
import YorinTorrentFFI

/// Settings › Watching › Torrent streaming, in UserDefaults. On by default, "Only with a VPN" off by default (when on,
/// torrent streams stay hidden without a VPN); a one-time explanation (P2P, your IP address) before the first torrent
/// a viewer picks; no upload; a 2 GB cache cap.
@MainActor
@Observable
final class TorrentSettings {
    static let shared = TorrentSettings()

    @ObservationIgnored let defaults: UserDefaults

    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Keys.enabled)
            TorrentStreaming.shared.settingsChanged()
        }
    }

    /// The explanation sheet was accepted, the first time a torrent stream was picked.
    var acknowledged: Bool {
        didSet { defaults.set(acknowledged, forKey: Keys.acknowledged) }
    }

    /// Torrent streams are offered and start only while a VPN is detected (off by default).
    var requireVPN: Bool {
        didSet {
            defaults.set(requireVPN, forKey: Keys.requireVPN)
            TorrentStreaming.shared.settingsChanged()
        }
    }

    /// KB/s shared back while a torrent plays; 0 is no upload at all. One of `uploadChoices`.
    var uploadKbps: Int {
        didSet {
            defaults.set(uploadKbps, forKey: Keys.uploadKbps)
            TorrentStreaming.shared.settingsChanged()
        }
    }

    /// The cache cap in GB. One of `cacheChoices`.
    var cacheGB: Int {
        didSet {
            defaults.set(cacheGB, forKey: Keys.cacheGB)
            TorrentStreaming.shared.settingsChanged()
        }
    }

    static let uploadChoices = [0, 1, 5, 10, 20]
    static let cacheChoices = [1, 2, 5, 10]

    enum Keys {
        static let enabled = "torrent_streaming"
        static let acknowledged = "torrent_streaming_acknowledged"
        static let requireVPN = "torrent_require_vpn"
        static let uploadKbps = "torrent_upload_kbps"
        static let cacheGB = "torrent_cache_gb"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        acknowledged = defaults.bool(forKey: Keys.acknowledged)
        requireVPN = defaults.object(forKey: Keys.requireVPN) as? Bool ?? false
        let upload = defaults.integer(forKey: Keys.uploadKbps)
        uploadKbps = Self.uploadChoices.contains(upload) ? upload : 0
        let cache = defaults.integer(forKey: Keys.cacheGB)
        cacheGB = Self.cacheChoices.contains(cache) ? cache : 2
    }
}

enum TorrentStreamingError: LocalizedError {
    case off
    case needsVPN
    /// The one-time explanation hasn't been accepted yet (the picker shows it first).
    case notAcknowledged
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .off: "Torrent streaming is off. Turn it on in Settings › Watching › Torrent streaming."
        case .needsVPN:
            "Needs a VPN: connect your VPN, or allow torrents without one in "
                + "Settings › Watching › Torrent streaming."
        case .notAcknowledged: "Read and accept how torrent streaming works first."
        case let .failed(reason): reason
        }
    }
}

/// A torrent's state for the player's P2P chip.
struct TorrentStreamStatus: Equatable, Sendable {
    enum Phase: Int32, Sendable {
        case findingPeers = 0
        case streaming = 1
        case complete = 2
        case paused = 3
        case failed = 4
    }

    var phase: Phase
    var peers: Int
    var seeders: Int
    var downBps: Int64
    var have: Int64
    var length: Int64
    var error: String?
    /// Paused because the VPN went away.
    var vpnLost = false

    /// "Finding peers…", "12 peers · 3.4 MB/s", "VPN lost: paused".
    var line: String {
        if vpnLost {
            return "VPN lost: paused"
        }
        switch phase {
        case .findingPeers: return "Finding peers…"
        case .complete: return "Downloaded"
        case .paused: return "Paused"
        case .failed: return error ?? "Failed"
        case .streaming:
            let speed = ByteCountFormatter.string(fromByteCount: downBps, countStyle: .file)
            return "\(peers) \(peers == 1 ? "peer" : "peers") · \(speed)/s"
        }
    }
}

/// Torrent streaming (the desktop's `TorrentService`, on the shared Rust engine in apps/ios/TorrentCore).
///
/// - **Gate**: a torrent starts only with the setting on and, when "Only with a VPN" is on, a VPN detected
///   (`VPNDetector` over `CFNetworkCopySystemProxySettings`). The picker checks it before listing torrents and
///   `start` checks it again, along with the one-time explanation having been accepted.
/// - **Playback**: the engine serves the chosen file on `http://127.0.0.1:<port>/t/<token>/<name>` with ranges; the
///   player opens that like any stream (mpv for MKV, AVPlayer for MP4).
/// - **No seeding**: the session never listens, upload is off unless a small cap is chosen, and when the player
///   closes (or moves to another stream) the torrent is removed with its data. The engine stops a minute later.
/// - **VPN watchdog**: while a torrent is open the VPN is checked every few seconds; when it goes away every torrent
///   pauses, and resumes when it is back.
/// - **Cache**: `<Caches>/torrents`, emptied at launch, capped (older torrents' data goes first).
@MainActor
@Observable
final class TorrentStreaming {
    static let shared = TorrentStreaming()

    /// Open streams: loopback URL → engine id.
    private(set) var open: [String: UInt64] = [:]
    /// When each open stream started, until a player loads it (`keepOnly`). One no player took is closed.
    @ObservationIgnored private var unclaimed: [String: Date] = [:]
    private(set) var vpnPaused = false
    /// The last VPN check (Settings shows it).
    private(set) var vpn = VPNDetector.Check(active: false, interface: nil)

    @ObservationIgnored var vpnCheck: @Sendable () -> VPNDetector.Check = TorrentStreaming.liveVPNCheck
    /// Free bytes where torrents download (tests set it).
    @ObservationIgnored var freeSpace: @Sendable () -> Int64? = TorrentStreaming.liveFreeSpace
    /// The library blocks: its calls run here, one at a time, off the main thread.
    @ObservationIgnored private let queue = DispatchQueue(label: "app.yorin.torrent", qos: .userInitiated)
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var launched = false

    static let watchInterval: Duration = .seconds(4)
    /// A started torrent no player loaded in this long is closed (the playback never opened).
    static let unclaimedAfter: TimeInterval = 30

    private var settings: TorrentSettings {
        TorrentSettings.shared
    }

    nonisolated static var cacheDirectory: URL {
        URL.cachesDirectory.appending(path: "torrents", directoryHint: .isDirectory)
    }

    /// The VPN check on this device now.
    nonisolated static func liveVPNCheck() -> VPNDetector.Check {
        let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
        return VPNDetector.check(proxySettings: settings)
    }

    /// Free space on the device for a download the viewer asked for (what iOS can clear for it counts too).
    nonisolated static func liveFreeSpace() -> Int64? {
        let values = try? URL.cachesDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Why `torrent` can't play here before anything starts: its video (whole file, downloaded while it plays)
    /// doesn't fit with the engine's margin. nil when it fits or its size is unknown.
    func spaceProblem(_ torrent: StremioTorrent) -> String? {
        guard let size = TorrentSpace.size(of: torrent) else { return nil }
        let free = freeSpace()
        return TorrentSpace.fits(size, free: free) ? nil : TorrentSpace.message(size: size, free: free)
    }

    /// The same for a listed torrent (`yorin-torrent://…`).
    func spaceProblem(offer url: String) -> String? {
        offered[url].flatMap { spaceProblem($0.torrent) }
    }

    /// At launch: the cache folder is emptied (whatever a killed run left). Nothing else starts.
    func launch() {
        guard !launched else { return }
        launched = true
        let path = Self.cacheDirectory.path(percentEncoded: false)
        let upload = UInt32(settings.uploadKbps)
        let cache = UInt32(settings.cacheGB)
        queue.async {
            path.withCString { yorin_torrent_init($0) }
            yorin_torrent_configure(upload, cache)
        }
    }

    /// Re-checks the VPN (only when the rule needs it).
    @discardableResult
    func refreshVPN() -> VPNDetector.Check {
        vpn = vpnCheck()
        return vpn
    }

    /// Whether torrents may be offered and started now.
    var availability: TorrentAvailability {
        let active = settings.enabled && settings.requireVPN ? refreshVPN().active : vpn.active
        return .gate(enabled: settings.enabled, requireVPN: settings.requireVPN, vpnActive: active)
    }

    /// Starts `torrent` (after the gate) and returns the stream the player opens. Returns as soon as the engine has
    /// the torrent; the player then waits for peers.
    func start(_ torrent: StremioTorrent, episode: (season: Int, number: Int)?) async throws -> MediaStream {
        switch availability {
        case .off: throw TorrentStreamingError.off
        case .needsVPN: throw TorrentStreamingError.needsVPN
        case .allowed: break
        }
        guard settings.acknowledged else { throw TorrentStreamingError.notAcknowledged }
        if let problem = spaceProblem(torrent) {
            torrentLog.info("Not started, too big: \(problem, privacy: .public)")
            throw TorrentStreamingError.failed(problem)
        }
        launch()
        let sources = torrent.sources.joined(separator: "\n")
        let (season, number) = episode.map { (UInt32(max(0, $0.season)), UInt32(max(0, $0.number))) } ?? (0, 0)
        let result: Result<(UInt64, String), TorrentStreamingError> = await withCheckedContinuation { done in
            queue.async {
                let capacity = 4096
                var out = [CChar](repeating: 0, count: capacity)
                let id = torrent.infoHash.withCString { hash in
                    sources.withCString { sources in
                        withOptionalCString(torrent.filename) { filename in
                            withOptionalCString(torrent.name) { name in
                                yorin_torrent_open(
                                    hash,
                                    Int64(torrent.fileIdx ?? -1),
                                    sources,
                                    filename,
                                    season,
                                    number,
                                    name,
                                    &out,
                                    capacity
                                )
                            }
                        }
                    }
                }
                let text = out.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                done.resume(returning: id > 0 ? .success((id, text)) : .failure(.failed(text)))
            }
        }
        let (id, url) = try result.get()
        let quality = torrent.quality ?? "?"
        torrentLog.info("Started torrent \(id) (\(quality, privacy: .public), file \(torrent.fileIdx ?? -1))")
        open[url] = id
        unclaimed[url] = Date()
        startedTorrents[url] = torrent
        startWatchdog()
        return MediaStream(
            url: url,
            quality: torrent.quality,
            label: torrent.addonName,
            container: torrent.container
        )
    }

    func isTorrent(_ url: String?) -> Bool {
        url.map { open[$0] != nil } ?? false
    }

    // MARK: Torrents in the player's list

    /// Torrents the player's list offers before they start: `yorin-torrent://<key>` → the torrent and its episode.
    @ObservationIgnored private var offered: [String: (torrent: StremioTorrent, episode: (season: Int, number: Int)?)] =
        [:]

    /// The torrent behind each started stream (loopback URL), for the player's Sources list.
    @ObservationIgnored private var startedTorrents: [String: StremioTorrent] = [:]

    nonisolated static let offerScheme = "yorin-torrent"

    /// A torrent the player lists (after every web and debrid stream) but hasn't started: it starts when it plays.
    nonisolated static func isOffer(_ url: String?) -> Bool {
        url?.hasPrefix("\(offerScheme)://") ?? false
    }

    /// The torrents for the player's list (Play, failover, Sources), none while torrent streaming is off. Nothing
    /// starts here.
    func offers(_ torrents: [StremioTorrent], episode: (season: Int, number: Int)?) -> [MediaStream] {
        guard settings.enabled else { return [] }
        return torrents.map { torrent in
            let url = "\(Self.offerScheme)://\(torrent.key)"
            offered[url] = (torrent, episode)
            return MediaStream(
                url: url,
                quality: torrent.quality,
                label: "\(torrent.addonName) · P2P",
                container: torrent.container
            )
        }
    }

    /// The torrent a listed or started stream is, for its row in the player's Sources list.
    func torrent(for url: String) -> StremioTorrent? {
        offered[url]?.torrent ?? startedTorrents[url]
    }

    /// Starts a listed torrent (the gate applies as for a picked one).
    func start(offer url: String) async throws -> MediaStream {
        guard let offer = offered[url] else { throw TorrentStreamingError.failed("This torrent is no longer listed.") }
        return try await start(offer.torrent, episode: offer.episode)
    }

    /// The player now plays `url`: every other torrent closes (removed with its data).
    func keepOnly(_ url: String?) {
        if let url {
            unclaimed[url] = nil
        }
        let others = open.filter { $0.key != url }
        guard !others.isEmpty else { return }
        torrentLog.info("Closing \(others.count) torrent(s) the player moved away from")
        for (key, id) in others {
            open[key] = nil
            unclaimed[key] = nil
            queue.async { yorin_torrent_close(id) }
        }
        if open.isEmpty {
            stopWatchdog()
        }
    }

    /// The player closed: every torrent is removed with its data; the engine stops a minute later.
    func playerClosed() {
        guard !open.isEmpty else { return }
        torrentLog.info("Player closed: \(self.open.count) torrent(s) closed")
        open = [:]
        unclaimed = [:]
        stopWatchdog()
        queue.async { yorin_torrent_close_all() }
    }

    /// The player's chip, a second or so behind.
    func status(url: String) async -> TorrentStreamStatus? {
        guard let id = open[url] else { return nil }
        let vpnLost = vpnPaused
        return await withCheckedContinuation { done in
            queue.async {
                var raw = YorinTorrentStatus()
                let capacity = 512
                var error = [CChar](repeating: 0, count: capacity)
                guard yorin_torrent_status(id, &raw, &error, capacity),
                      let phase = TorrentStreamStatus.Phase(rawValue: raw.phase) else {
                    done.resume(returning: nil)
                    return
                }
                let message = error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                done.resume(returning: TorrentStreamStatus(
                    phase: phase,
                    peers: Int(raw.peers),
                    seeders: Int(raw.seeders),
                    downBps: Int64(clamping: raw.down_bps),
                    have: Int64(clamping: raw.have),
                    length: Int64(clamping: raw.len),
                    error: message.isEmpty ? nil : message,
                    vpnLost: vpnLost && phase == .paused
                ))
            }
        }
    }

    /// Settings changed: off stops everything now (and empties the cache); the caps apply from the next start.
    func settingsChanged() {
        guard launched else { return }
        if !settings.enabled {
            open = [:]
            unclaimed = [:]
            vpnPaused = false
            stopWatchdog()
            queue.async { yorin_torrent_stop() }
            return
        }
        let upload = UInt32(settings.uploadKbps)
        let cache = UInt32(settings.cacheGB)
        queue.async { yorin_torrent_configure(upload, cache) }
        if !open.isEmpty {
            Task { await watchTick() }
        }
    }

    func cacheBytes() async -> Int64 {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: Int64(clamping: yorin_torrent_cache_bytes())) }
        }
    }

    /// Deletes the cache (everything but what plays); the bytes freed.
    func clearCache() async -> Int64 {
        launch()
        return await withCheckedContinuation { done in
            queue.async { done.resume(returning: Int64(clamping: yorin_torrent_clear_cache())) }
        }
    }

    // MARK: VPN watchdog

    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.watchInterval)
                guard let self, !Task.isCancelled else { return }
                await watchTick()
            }
        }
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    /// One pass: torrents no player took are closed; the VPN went away → pause every torrent; it came back → resume
    /// them.
    func watchTick() async {
        let orphans = unclaimed.filter { -$0.value.timeIntervalSinceNow > Self.unclaimedAfter }.map(\.key)
        for url in orphans {
            torrentLog.info("A started torrent no player took is closed")
            unclaimed[url] = nil
            if let id = open.removeValue(forKey: url) {
                queue.async { yorin_torrent_close(id) }
            }
        }
        guard !open.isEmpty else {
            stopWatchdog()
            return
        }
        let needsVPN = settings.requireVPN
        let active = needsVPN ? refreshVPN().active : true
        if !active, !vpnPaused {
            vpnPaused = true
            queue.async { yorin_torrent_pause_all() }
        } else if active, vpnPaused {
            vpnPaused = false
            queue.async { yorin_torrent_resume_all() }
        }
    }
}

private func withOptionalCString<T>(_ text: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
    guard let text else { return body(nil) }
    return text.withCString { body($0) }
}

private let torrentLog = Logger(subsystem: "app.yorin", category: "torrent")
