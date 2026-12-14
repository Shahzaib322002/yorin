import AuthenticationServices
import Foundation
import MangaData
import Observation
import SwiftUI

/// A recommended movie or show, opened through Cinemeta by its IMDb id (`movie/tt…` / `series/tt…`).
struct TVRecommendation: Hashable, Sendable, Identifiable {
    /// "movie" or "series", as Stremio types.
    var type: String
    var imdbID: String
    var title: String
    var year: Int?
    var traktID: Int64?

    var id: String {
        "\(type)/\(imdbID)"
    }

    var isMovie: Bool {
        type == "movie"
    }

    /// The Stremio item url.
    var stremioURL: String {
        "\(type)/\(imdbID)"
    }

    /// Cinemeta's poster for the IMDb id.
    var posterURL: String {
        Self.poster(forIMDb: imdbID)
    }

    static func poster(forIMDb imdbID: String) -> String {
        "https://images.metahub.space/poster/medium/\(imdbID)/img"
    }

    init(type: String, imdbID: String, title: String, year: Int? = nil, traktID: Int64? = nil) {
        self.type = type
        self.imdbID = imdbID
        self.title = title
        self.year = year
        self.traktID = traktID
    }

    /// nil when Trakt has no IMDb id for it (it couldn't be opened).
    init?(_ item: TraktItem) {
        guard let imdb = item.ids["imdb"], imdb.hasPrefix("tt") else { return nil }
        self.init(
            type: item.kind == .movie ? "movie" : "series", imdbID: imdb, title: item.title, year: item.year,
            traktID: item.traktID
        )
    }
}

/// The Movies & TV trackers, Trakt and Simkl, with their logins (`AppModel.tvTracking`, also inside
/// `TrackingManager`). What the media tracking calls goes through here per tracker; Discover and the detail page use
/// `recommendations()` and `related(imdbID:movie:)`.
@MainActor
@Observable
final class TVTracking {
    let trakt: TraktClient
    let simkl: SimklClient
    @ObservationIgnored var onLoginExpired: @MainActor (TrackerID) -> Void = { _ in }
    @ObservationIgnored var onLoggedIn: @MainActor (TrackerID) -> Void = { _ in }

    init(defaults: UserDefaults = .standard, transport: @escaping TVTransport = TVHTTP.live, keychain: Bool = true) {
        trakt = TraktClient(defaults: defaults, transport: transport, loadKeychain: keychain)
        simkl = SimklClient(defaults: defaults, transport: transport, loadKeychain: keychain)
        trakt.onExpired = { [weak self] in self?.onLoginExpired(.trakt) }
        simkl.onExpired = { [weak self] in self?.onLoginExpired(.simkl) }
    }

    func isLoggedIn(_ tracker: TrackerID) -> Bool {
        switch tracker {
        case .trakt: trakt.isLoggedIn
        case .simkl: simkl.isLoggedIn
        default: false
        }
    }

    func logOut(_ tracker: TrackerID) {
        switch tracker {
        case .trakt: trakt.logOut()
        case .simkl: simkl.logOut()
        default: break
        }
    }

    // MARK: Logins

    #if !os(tvOS)
        /// Trakt in a browser sheet (PKCE, back to `tachiyomi://trakt-auth`).
        func logInToTrakt(with session: WebAuthenticationSession) async throws {
            try await trakt.logIn(with: session)
            onLoggedIn(.trakt)
        }

    #endif

    /// "Paste a code instead": the authorize page with the out-of-band redirect; then `finishTraktLogin(code:)`.
    func traktCodeLoginURL() -> URL {
        trakt.startLogin(oob: true)
    }

    func finishTraktLogin(code: String) async throws {
        try await trakt.finishLogin(code: code)
        onLoggedIn(.trakt)
    }

    /// One Simkl device-code poll; a token logs in.
    func pollSimkl(_ deviceCode: String) async throws -> SimklRequests.PollResult {
        let result = try await simkl.pollDeviceCode(deviceCode)
        if case .token = result {
            onLoggedIn(.simkl)
        }
        return result
    }

    func username(_ tracker: TrackerID) -> String? {
        switch tracker {
        case .trakt: trakt.username
        case .simkl: simkl.username
        default: nil
        }
    }

    /// A stored 0–10 score as a 1–10 rating, nil for none.
    nonisolated static func personalScore(_ score: Double) -> Int? {
        guard score > 0 else { return nil }
        return min(max(Int(score.rounded()), 1), 10)
    }

    /// The kind a stored link is for, from its URL.
    nonisolated static func kind(of track: MediaTrackRecord) -> MediaKind {
        track.trackerID == TrackerID.simkl.rawValue
            ? SimklRequests.kind(ofURL: track.remoteURL) : TraktRequests.kind(ofURL: track.remoteURL)
    }

    // MARK: Tracking calls

    func search(_ query: String, tracker: TrackerID) async throws -> [TrackerMedia] {
        switch tracker {
        case .trakt: try await trakt.search(query).map(\.searchResult)
        case .simkl: try await simkl.search(query)
        default: []
        }
    }

    func lookup(_ tracker: TrackerID, kind: MediaKind, ids: [String: String]) async throws -> TrackerMedia? {
        switch tracker {
        case .trakt: try await trakt.lookup(kind: kind, ids: ids)?.searchResult
        case .simkl: try await simkl.lookup(kind: kind, ids: ids)
        default: nil
        }
    }

    func entry(_ tracker: TrackerID, remoteID: Int64, kind: MediaKind) async throws -> RemoteAnimeEntry? {
        switch tracker {
        case .trakt: try await trakt.entry(traktID: remoteID, kind: kind)
        case .simkl: try await simkl.entry(simklID: remoteID, kind: kind)
        default: nil
        }
    }

    func save(_ track: MediaTrackRecord) async throws -> (MediaTrackRecord, Millis) {
        switch track.tracker {
        case .trakt: try await (track, trakt.save(track))
        case .simkl: try await (track, simkl.save(track))
        default: throw TrackerError.api("This tracker doesn't track movies and shows.")
        }
    }

    func remove(_ track: MediaTrackRecord) async throws {
        switch track.tracker {
        case .trakt: try await trakt.remove(track)
        case .simkl: try await simkl.remove(track)
        default: break
        }
    }

    func scrobble(_ track: MediaTrackRecord, action: ScrobbleAction, code: Int, progress: Double) async throws {
        switch track.tracker {
        case .trakt: try await trakt.scrobble(track, action: action, code: code, progress: progress)
        case .simkl: try await simkl.scrobble(track, action: action, code: code, progress: progress)
        default: break
        }
    }

    func addPlay(_ track: MediaTrackRecord) async throws {
        switch track.tracker {
        case .trakt: try await trakt.addPlay(track)
        case .simkl: try await simkl.addPlay(track)
        default: break
        }
    }

    /// Undo of a play; Simkl only moved its watch date, so there is nothing to take back.
    func removeLastPlay(_ track: MediaTrackRecord) async throws {
        if track.tracker == .trakt {
            try await trakt.removeLastPlay(track)
        }
    }

    func hasRemoteChanges(_ tracker: TrackerID) async -> Bool {
        switch tracker {
        case .trakt: await trakt.hasRemoteChanges()
        case .simkl: await simkl.hasRemoteChanges()
        default: true
        }
    }

    // MARK: Recommendations

    /// Discover's "Recommended for you": Trakt's shows and movies interleaved; empty when not logged in.
    func recommendations() async -> [TVRecommendation] {
        guard trakt.isLoggedIn else { return [] }
        let shows = await (try? trakt.recommendations(kind: .tv)) ?? []
        let movies = await (try? trakt.recommendations(kind: .movie)) ?? []
        return Self.interleave(shows.compactMap { TVRecommendation($0) }, movies.compactMap { TVRecommendation($0) })
    }

    /// "More like this": Trakt's related titles for an IMDb id (no login needed).
    func related(imdbID: String, movie: Bool) async -> [TVRecommendation] {
        let kind: MediaKind = movie ? .movie : .tv
        guard let item = try? await trakt.lookup(kind: kind, ids: ["imdb": imdbID]),
              let related = try? await trakt.related(kind: kind, traktID: item.traktID) else { return [] }
        return related.compactMap { TVRecommendation($0) }.filter { $0.imdbID != imdbID }
    }

    nonisolated static func interleave<T>(_ first: [T], _ second: [T]) -> [T] {
        var result: [T] = []
        for index in 0 ..< max(first.count, second.count) {
            if index < first.count {
                result.append(first[index])
            }
            if index < second.count {
                result.append(second[index])
            }
        }
        return result
    }
}
