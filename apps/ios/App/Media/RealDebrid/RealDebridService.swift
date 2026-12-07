import Foundation
import MediaCore
import Observation

/// Real-Debrid (https://api.real-debrid.com/): Keychain API key, account-torrent matching, explicit add/cache action,
/// and direct-link playback. RD's global instant-availability endpoint is disabled, so Yorin can't automatically
/// identify arbitrary shared-cache hits. It can list downloaded torrents already in the account and add any returned
/// torrent when the user taps RD +; after the account reports it downloaded, playback uses an RD placeholder.
///
/// The key never leaves Keychain except into Real-Debrid requests: never logged, never in `UserDefaults`, a backup or
/// sync. Matching downloaded entries become `RealDebridStreams` placeholders and resolve only when one plays.
@MainActor
@Observable
final class RealDebridService {
    static let shared = RealDebridService()

    /// The Keychain account (the app's `Keychain` helper, as tracker and Jellyfin tokens).
    nonisolated static let keychainKey = "realdebrid.apiKey"
    /// The cache check runs while the stream list waits.
    nonisolated static let checkSeconds: Double = 8

    /// A key is stored.
    private(set) var connected = false
    /// The plan behind it, once asked (Settings).
    private(set) var account: RealDebridAccount?

    @ObservationIgnored private var client: RealDebridClient?
    @ObservationIgnored private let http: any MediaHTTP
    @ObservationIgnored private let readKey: () -> String?
    @ObservationIgnored private let writeKey: (String?) -> Void

    /// Placeholders listed: URL → the torrent and its episode.
    @ObservationIgnored private var offered: [String: (torrent: StremioTorrent, episode: (season: Int, number: Int)?)] =
        [:]
    /// Links resolved: direct URL → the torrent, for the player's Sources rows.
    @ObservationIgnored private var started: [String: StremioTorrent] = [:]

    init(
        http: (any MediaHTTP)? = nil,
        readKey: @escaping () -> String? = { Keychain.get(RealDebridService.keychainKey) },
        writeKey: @escaping (String?) -> Void = { Keychain.set($0, for: RealDebridService.keychainKey) }
    ) {
        self.http = http ?? URLSessionMediaHTTP(session: URLSession(configuration: .ephemeral))
        self.readKey = readKey
        self.writeKey = writeKey
        if let key = readKey(), !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            client = RealDebridClient(http: self.http, key: key)
            connected = true
        }
    }

    // MARK: Settings

    /// Checks `key` with Real-Debrid (`/user`) and stores it when Real-Debrid accepts it.
    func connect(key raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            throw RealDebridServiceError.notAKey
        }
        let candidate = RealDebridClient(http: http, key: key)
        let account = try await candidate.account()
        writeKey(key)
        client = candidate
        connected = true
        self.account = account
    }

    /// Asks Real-Debrid for the plan behind the stored key.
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

    /// The hashes among `torrents` already downloaded in this account. This is not a shared/global cache probe;
    /// empty without a key or when RD doesn't answer in time.
    func cached(_ torrents: [StremioTorrent]) async -> Set<String> {
        guard let client, !torrents.isEmpty else { return [] }
        let hashes = torrents.map(\.infoHash)
        return await (try? withTimeout(Self.checkSeconds) { try await client.cached(hashes) }) ?? []
    }

    /// Adds an uncached torrent chosen by the user to the Real-Debrid account and selects its video file.
    func enqueue(_ torrent: StremioTorrent, episode: (season: Int, number: Int)?) async throws -> Bool {
        guard let client else { throw RealDebridServiceError.notConnected }
        return try await client.enqueue(
            hash: torrent.infoHash,
            fileIdx: torrent.fileIdx,
            filename: torrent.filename,
            episode: episode
        )
    }

    /// The player's placeholders for the torrents Real-Debrid has downloaded in the account, and the torrents left
    /// for P2P. Nothing is resolved here.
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
            let stream = RealDebridStreams.stream(torrent)
            offered[stream.url] = (torrent, episode)
            streams.append(stream)
        }
        return (streams, rest)
    }

    /// A placeholder for a torrent picked in the stream picker (already known to be cached).
    func offer(_ torrent: StremioTorrent, episode: (season: Int, number: Int)?) -> MediaStream {
        let stream = RealDebridStreams.stream(torrent)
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

    /// Resolves a listed placeholder to Real-Debrid's direct link (adding the torrent to the account when needed).
    func start(offer url: String) async throws -> MediaStream {
        guard let offer = offered[url] else { throw RealDebridServiceError.notListed }
        guard let client else { throw RealDebridServiceError.notConnected }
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
            label: RealDebridStreams.label(addonName: torrent.addonName),
            container: torrent.container
        )
    }
}

enum RealDebridServiceError: LocalizedError {
    case notAKey
    case notConnected
    case notListed

    var errorDescription: String? {
        switch self {
        case .notAKey: "Paste the API key from real-debrid.com › API tokens."
        case .notConnected: "Real-Debrid isn't connected. Add your API key in Settings › Watching › Real-Debrid."
        case .notListed: "This Real-Debrid stream is no longer listed."
        }
    }
}
