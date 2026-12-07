import Foundation
import MediaCore
import Observation

/// TorBox, a debrid service (`docs/TORBOX.md`; the desktop's `media/torbox.rs`): the API key in the Keychain,
/// Settings › Watching › TorBox, the cache check over the add-ons' torrents, and the HTTPS link a TorBox stream plays.
///
/// The key never leaves the Keychain except into TorBox requests: never logged, never in `UserDefaults`, a backup or
/// sync. With a key, every add-on torrent can be shown as a TorBox choice. Cached ones become `TorBoxStreams`
/// placeholders (one `checkcached` call per lookup), resolved only when one plays; uncached ones are submitted only
/// when the user explicitly taps their TorBox row.
@MainActor
@Observable
final class TorBoxService {
    static let shared = TorBoxService()

    /// The Keychain account (the app's `Keychain` helper, as tracker and Jellyfin tokens).
    nonisolated static let keychainKey = "torbox.apiKey"
    /// The cache check runs while the stream list waits.
    nonisolated static let checkSeconds: Double = 8

    /// A key is stored.
    private(set) var connected = false
    /// The plan behind it, once asked (Settings).
    private(set) var account: TorBoxAccount?

    @ObservationIgnored private var client: TorBoxClient?
    @ObservationIgnored private let http: any MediaHTTP
    @ObservationIgnored private let readKey: () -> String?
    @ObservationIgnored private let writeKey: (String?) -> Void

    /// Placeholders listed: URL → the torrent and its episode.
    @ObservationIgnored private var offered: [String: (torrent: StremioTorrent, episode: (season: Int, number: Int)?)] =
        [:]
    /// Links resolved: CDN URL → the torrent, for the player's Sources rows.
    @ObservationIgnored private var started: [String: StremioTorrent] = [:]

    init(
        http: (any MediaHTTP)? = nil,
        readKey: @escaping () -> String? = { Keychain.get(TorBoxService.keychainKey) },
        writeKey: @escaping (String?) -> Void = { Keychain.set($0, for: TorBoxService.keychainKey) }
    ) {
        self.http = http ?? URLSessionMediaHTTP(session: URLSession(configuration: .ephemeral))
        self.readKey = readKey
        self.writeKey = writeKey
        if let key = readKey(), !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            client = TorBoxClient(http: self.http, key: key)
            connected = true
        }
    }

    // MARK: Settings

    /// Checks `key` with TorBox (`/user/me`) and stores it when TorBox accepts it.
    func connect(key raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            throw TorBoxServiceError.notAKey
        }
        let candidate = TorBoxClient(http: http, key: key)
        let account = try await candidate.account()
        writeKey(key)
        client = candidate
        connected = true
        self.account = account
    }

    /// Asks TorBox for the plan behind the stored key.
    func refreshAccount() async throws {
        guard let client else { return }
        account = try await client.account()
    }

    func disconnect() {
        writeKey(nil)
        client = nil
        connected = false
        account = nil
    }

    // MARK: Streams

    /// The info hashes among `torrents` TorBox has cached; empty without a key, or if TorBox doesn't answer in time.
    func cached(_ torrents: [StremioTorrent]) async -> Set<String> {
        guard let client, !torrents.isEmpty else { return [] }
        let hashes = torrents.map(\.infoHash)
        return await (try? withTimeout(Self.checkSeconds) { try await client.cached(hashes) }) ?? []
    }

    /// Creates a play placeholder for a torrent already verified cached. Uncached torrents use `enqueue` instead;
    /// nothing is resolved here.
    func offers(
        _ torrents: [StremioTorrent],
        episode: (season: Int, number: Int)?
    ) async -> (streams: [MediaStream], rest: [StremioTorrent]) {
        let cached = await cached(torrents)
        guard !cached.isEmpty else { return ([], torrents) }
        var streams: [MediaStream] = []
        var rest: [StremioTorrent] = []
        for torrent in torrents {
            guard cached.contains(torrent.infoHash) else {
                rest.append(torrent)
                continue
            }
            let stream = TorBoxStreams.stream(torrent)
            offered[stream.url] = (torrent, episode)
            streams.append(stream)
        }
        return (streams, rest)
    }

    /// Adds an uncached torrent only after the user explicitly picks its TorBox row. Returns false if it was
    /// already in the account; it is not started for playback until a later cache check confirms availability.
    func enqueue(_ torrent: StremioTorrent) async throws -> Bool {
        guard let client else { throw TorBoxServiceError.notConnected }
        let trackers = torrent.sources.compactMap { source -> String? in
            guard source.lowercased().hasPrefix("tracker:") else { return nil }
            return String(source.dropFirst("tracker:".count))
        }
        return try await client.enqueue(hash: torrent.infoHash, name: torrent.name, trackers: trackers)
    }

    /// A placeholder for a torrent picked in the stream picker (already known to be cached).
    func offer(_ torrent: StremioTorrent, episode: (season: Int, number: Int)?) -> MediaStream {
        let stream = TorBoxStreams.stream(torrent)
        offered[stream.url] = (torrent, episode)
        return stream
    }

    /// The torrent behind a listed placeholder or a resolved link.
    func torrent(for url: String) -> StremioTorrent? {
        offered[url]?.torrent ?? started[url]
    }

    func isStarted(_ url: String?) -> Bool {
        url.map { started[$0] != nil } ?? false
    }

    /// Resolves a listed placeholder to TorBox's HTTPS link (adding the torrent to the account when needed).
    func start(offer url: String) async throws -> MediaStream {
        guard let offer = offered[url] else { throw TorBoxServiceError.notListed }
        guard let client else { throw TorBoxServiceError.notConnected }
        let torrent = offer.torrent
        let link = try await client.link(
            hash: torrent.infoHash,
            fileIdx: torrent.fileIdx,
            filename: torrent.filename,
            episode: offer.episode
        )
        started[link] = torrent
        return MediaStream(
            url: link,
            quality: torrent.quality,
            label: TorBoxStreams.label(addonName: torrent.addonName),
            container: torrent.container
        )
    }
}

enum TorBoxServiceError: LocalizedError {
    case notAKey
    case notConnected
    case notListed

    var errorDescription: String? {
        switch self {
        case .notAKey: "Paste the API key from torbox.app › Settings."
        case .notConnected: "TorBox isn't connected. Add your API key in Settings › Watching › TorBox."
        case .notListed: "This TorBox stream is no longer listed."
        }
    }
}

/// The add-ons' torrents in the player's list (Play, failover, Sources), whichever way each plays: a TorBox or
/// Real-Debrid stream when that service has it cached (a key set), else a P2P offer (torrent streaming on).
/// Nothing starts here; the player's offer path (`PlayerModel.loadOffer`) starts the one that plays.
@MainActor
enum StreamOffers {
    static func offers(_ torrents: [StremioTorrent], episode: (season: Int, number: Int)?) async -> [MediaStream] {
        let (torbox, rest) = await TorBoxService.shared.offers(torrents, episode: episode)
        let (realDebrid, remaining) = await RealDebridService.shared.offers(rest, episode: episode)
        return torbox + realDebrid + TorrentStreaming.shared.offers(remaining, episode: episode)
    }

    /// A listed stream that starts only when it plays: a P2P torrent or a TorBox/Real-Debrid placeholder.
    nonisolated static func isOffer(_ url: String?) -> Bool {
        TorrentStreaming.isOffer(url) || TorBoxStreams.isPlaceholder(url) || RealDebridStreams.isPlaceholder(url)
    }

    /// The torrent behind any listed or started offer.
    static func torrent(for url: String) -> StremioTorrent? {
        TorrentStreaming.shared.torrent(for: url) ?? TorBoxService.shared.torrent(for: url)
            ?? RealDebridService.shared.torrent(for: url)
    }

    /// A stream an offer started (a torrent's loopback URL, a TorBox or Real-Debrid link).
    static func isStarted(_ url: String?) -> Bool {
        TorrentStreaming.shared.isTorrent(url) || TorBoxService.shared.isStarted(url)
            || RealDebridService.shared.isStarted(url)
    }

    static func start(offer url: String) async throws -> MediaStream {
        if TorBoxStreams.isPlaceholder(url) {
            return try await TorBoxService.shared.start(offer: url)
        }
        if RealDebridStreams.isPlaceholder(url) {
            return try await RealDebridService.shared.start(offer: url)
        }
        return try await TorrentStreaming.shared.start(offer: url)
    }
}
