import AuthenticationServices
import Foundation
import MangaData
import Observation
import Security
import SwiftUI

/// A tracker's logo on its coloured rounded tile, as J2K's tracker rows and tracking sheet.
struct TrackerLogo: View {
    let tracker: TrackerID
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(tracker.logoColor)
            .frame(width: size, height: size)
            .overlay {
                if let asset = tracker.logoAsset {
                    Image(asset)
                        .resizable()
                        .scaledToFit()
                        .padding(tracker.logoColor == .clear ? 0 : size * 0.12)
                } else {
                    Text(tracker.logoInitials)
                        .font(.system(size: size * (tracker.logoInitials.count > 1 ? 0.38 : 0.5), weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A search result from any tracker, as J2K's `TrackSearch`.
struct TrackerMedia: Identifiable, Hashable, Codable {
    let tracker: TrackerID
    let id: Int64
    let title: String
    let cover: String?
    let format: String?
    let status: String?
    let chapters: Int?
    let summary: String?
    let url: String
    /// The year it started, when the tracker says.
    var year: Int?
    /// Other names the tracker knows it by (romaji, English, native, synonyms), for matching.
    var altTitles: [String] = []
    /// The MyAnimeList id an AniList anime result maps to, for binding both from one pick.
    var malID: Int64?
}

/// Logs in to trackers and keeps manga entries in sync with them. Mirrors J2K's `TrackManager`
/// plus the tracking sheet's presenter. MyAnimeList's half is in `TrackingManager+MyAnimeList`.
@MainActor
@Observable
final class TrackingManager {
    private(set) var aniListUserID: Int?
    private(set) var aniListScoreFormat: AniListScoreFormat = .point10
    private(set) var aniListToken: String?
    /// MyAnimeList's tokens and user name; set by the MyAnimeList extension.
    var malOAuth: MALOAuth?
    var malUserName: String?
    @ObservationIgnored var malRefresh: Task<MALOAuth, Error>?
    /// Kitsu's tokens, user ID and name; set by the password-tracker extension.
    var kitsuOAuth: KitsuOAuth?
    var kitsuUserID: String?
    var kitsuUserName: String?
    /// MangaUpdates' session token and user name.
    var mangaUpdatesToken: String?
    var mangaUpdatesUserName: String?
    /// The Tracking page's switches.
    let options: TrackingOptions
    /// Trackers whose saved login was rejected; they're logged out and Settings asks to log in again.
    private(set) var expiredLogins: Set<TrackerID> = []
    /// Goes up when entries change from a refresh or read sync, for views showing tracker state.
    var trackRevision = 0
    /// When each manga's entries were last pulled from the trackers, so opening the page and
    /// then the sheet doesn't ask twice.
    @ObservationIgnored var lastRefreshed: [Int64: Date] = [:]
    /// Spaces and caps refresh requests per tracker.
    @ObservationIgnored let refreshLimiter = TrackerRequestLimiter()
    /// Marked-as-read updates waiting to be sent, per manga, with the chapter they'll send.
    @ObservationIgnored var pendingMarkedRead: [Int64: (task: Task<Void, Never>, chapter: Double)] = [:]
    @ObservationIgnored let defaults: UserDefaults
    /// Trakt and Simkl, for movies and shows; their logins live here with the others.
    let tv: TVTracking
    /// Hardcover, for books: a pasted API token.
    let hardcover = HardcoverTracker()
    /// Novel Updates and NovelList, for novels: websites logged in on their own page.
    let novelSites = NovelSiteTrackers()
    @ObservationIgnored private let tokenKey = "tracker.anilist.token"
    @ObservationIgnored let malTokenKey = "tracker.myanimelist.oauth"
    static let kitsuTokenKey = "tracker.kitsu.oauth"
    static let kitsuUserIDKey = "kitsu_user_id"
    static let kitsuUserNameKey = "kitsu_user_name"
    static let mangaUpdatesTokenKey = "tracker.mangaupdates.session"
    static let mangaUpdatesUserNameKey = "mangaupdates_user_name"
    static let expiredLoginsKey = "tracker_expired_logins"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = TrackingOptions(defaults: defaults)
        tv = TVTracking(defaults: defaults)
        kitsuOAuth = Keychain.get(Self.kitsuTokenKey)
            .flatMap { try? JSONDecoder().decode(KitsuOAuth.self, from: Data($0.utf8)) }
        kitsuUserID = defaults.string(forKey: Self.kitsuUserIDKey)
        kitsuUserName = defaults.string(forKey: Self.kitsuUserNameKey)
        mangaUpdatesToken = Keychain.get(Self.mangaUpdatesTokenKey)
        mangaUpdatesUserName = defaults.string(forKey: Self.mangaUpdatesUserNameKey)
        aniListToken = Keychain.get(tokenKey)
        aniListUserID = defaults.object(forKey: "anilist_user_id") as? Int
        aniListScoreFormat = defaults.string(forKey: "anilist_score_type")
            .flatMap(AniListScoreFormat.init(rawValue:)) ?? .point10
        malOAuth = Keychain.get(malTokenKey).flatMap { try? JSONDecoder().decode(MALOAuth.self, from: Data($0.utf8)) }
        malUserName = defaults.string(forKey: "myanimelist_user_name")
        expiredLogins = Set((defaults.array(forKey: Self.expiredLoginsKey) as? [Int] ?? []).compactMap(TrackerID.init))
        tv.onLoginExpired = { [weak self] tracker in self?.expireLogin(tracker) }
        tv.onLoggedIn = { [weak self] tracker in self?.clearExpiredLogin(tracker) }
    }

    func isLoggedIn(_ tracker: TrackerID) -> Bool {
        switch tracker {
        case .aniList: aniListToken != nil && aniListUserID != nil
        case .myAnimeList: malOAuth != nil
        case .kitsu: kitsuOAuth != nil && kitsuUserID != nil
        case .mangaUpdates: mangaUpdatesToken != nil
        case .trakt, .simkl: tv.isLoggedIn(tracker)
        case .hardcover: hardcover.isLoggedIn
        case .novelUpdates, .novelList: novelSites.isLoggedIn(tracker)
        default: false
        }
    }

    var aniList: AniListAPI? {
        aniListToken.map { AniListAPI(token: $0) }
    }

    /// Runs an AniList call; a rejected token logs out and marks the login expired, so later
    /// calls stop at "not logged in" instead of failing against AniList again and again.
    func aniListCall<Result>(_ call: (AniListAPI) async throws -> Result) async throws -> Result {
        guard let api = aniList else { throw TrackerError.notLoggedIn }
        do {
            return try await call(api)
        } catch is AniListAPI.Unauthorized {
            expireLogin(.aniList)
            throw TrackerError.loginExpired(.aniList)
        }
    }

    /// The tracker rejected its saved login: log out and remember to ask for a new one.
    func expireLogin(_ tracker: TrackerID) {
        logOut(tracker)
        expiredLogins.insert(tracker)
        defaults.set(expiredLogins.map(\.rawValue).sorted(), forKey: Self.expiredLoginsKey)
    }

    /// Clears the expired mark after the user logs in or out themselves.
    func clearExpiredLogin(_ tracker: TrackerID) {
        guard expiredLogins.remove(tracker) != nil else { return }
        defaults.set(expiredLogins.map(\.rawValue).sorted(), forKey: Self.expiredLoginsKey)
    }

    // MARK: Login

    #if !os(tvOS)
        func logIn(_ tracker: TrackerID, with session: WebAuthenticationSession) async throws {
            switch tracker {
            case .aniList: try await logInToAniList(with: session)
            case .myAnimeList: try await logInToMyAnimeList(with: session)
            case .trakt: try await tv.logInToTrakt(with: session)
            default: break
            }
            clearExpiredLogin(tracker)
        }

        /// AniList's implicit OAuth in a browser sheet, as J2K's `AnilistLoginActivity`.
        func logInToAniList(with session: WebAuthenticationSession) async throws {
            let callback = try await session.authenticate(
                using: AniListAPI.authorizeURL,
                callbackURLScheme: AniListAPI.redirectScheme,
                preferredBrowserSession: .shared
            )
            guard let token = AniListAPI.token(fromRedirect: callback) else {
                throw TrackerError.api("AniList did not return a token.")
            }
            let viewer = try await AniListAPI(token: token).viewer()
            Keychain.set(token, for: tokenKey)
            aniListToken = token
            aniListUserID = viewer.id
            aniListScoreFormat = viewer.scoreFormat
            defaults.set(viewer.id, forKey: "anilist_user_id")
            defaults.set(viewer.scoreFormat.rawValue, forKey: "anilist_score_type")
        }

    #endif
    func logOut(_ tracker: TrackerID) {
        switch tracker {
        case .aniList:
            Keychain.set(nil, for: tokenKey)
            aniListToken = nil
            aniListUserID = nil
            defaults.removeObject(forKey: "anilist_user_id")
        case .myAnimeList:
            setMALOAuth(nil)
            malUserName = nil
            defaults.removeObject(forKey: "myanimelist_user_name")
        case .trakt, .simkl:
            tv.logOut(tracker)
        case .hardcover:
            hardcover.logOut()
        case .novelUpdates, .novelList:
            if let account = novelSites.account(tracker) {
                Task { await account.logOut() }
            }
        default:
            logOutOfPasswordTracker(tracker)
        }
    }

    // MARK: Scores

    /// The tracker's score choices, J2K's `getScoreList`.
    func scoreChoices(for tracker: TrackerID) -> [String] {
        switch tracker {
        case .myAnimeList, .trakt, .simkl, .hardcover, .novelList: (0 ... 10).map(String.init)
        case .kitsu: KitsuStatus.scoreChoices
        case .mangaUpdates: MangaUpdatesStatus.scoreChoices
        default: aniListScoreFormat.choices
        }
    }

    func scoreIndex(_ score: Double, tracker: TrackerID) -> Int {
        switch tracker {
        case .myAnimeList, .trakt, .simkl, .hardcover, .novelList: min(max(Int(score), 0), 10)
        case .kitsu: KitsuStatus.index(forScore: score)
        case .mangaUpdates: MangaUpdatesStatus.index(forScore: score)
        default: aniListScoreFormat.index(forScore: score)
        }
    }

    func score(forIndex index: Int, tracker: TrackerID) -> Double {
        switch tracker {
        case .myAnimeList, .trakt, .simkl, .hardcover, .novelList: Double(index)
        case .kitsu: KitsuStatus.score(forIndex: index)
        case .mangaUpdates: MangaUpdatesStatus.score(forIndex: index)
        default: aniListScoreFormat.score(forIndex: index)
        }
    }

    // MARK: Entries

    func search(_ query: String, on tracker: TrackerID) async throws -> [TrackerMedia] {
        switch tracker {
        case .aniList:
            try await aniListCall { try await $0.search(query) }.map(\.media)
        case .myAnimeList:
            try await myAnimeList { try await $0.search(query) }
        case .kitsu:
            try await kitsu { try await $0.search(query) }
        case .mangaUpdates:
            try await MangaUpdatesAPI.search(query)
        default:
            []
        }
    }

    /// The entry after reading `chapter`, or nil if nothing changes. Pure, for tests.
    nonisolated static func progressed(_ track: TrackRecord, chapter: Double) -> TrackRecord? {
        guard chapter > track.lastChapterRead else { return nil }
        let tracker = TrackerID(rawValue: track.syncID) ?? .aniList
        var track = track
        track.lastChapterRead = chapter.rounded(.down)
        if track.status == tracker.planningStatus || track.status == tracker.pausedStatus {
            track.status = tracker.readingStatus
        }
        if track.startDate == 0 {
            track.startDate = Millis.now
        }
        if track.totalChapters > 0, Int(track.lastChapterRead) >= track.totalChapters {
            track.status = tracker.completedStatus
            if track.finishDate == 0 {
                track.finishDate = Millis.now
            }
        }
        return track
    }
}

/// The outcome of sending reading progress to one tracker.
struct TrackSyncResult: Equatable {
    let tracker: TrackerID
    let chapter: Double
    /// Why it failed, or nil when the tracker accepted it.
    let error: String?

    /// One line for the reader's toast, e.g. "Synced to AniList · ch 144", or nil with nothing to say.
    static func message(for results: [TrackSyncResult]) -> String? {
        guard let first = results.first else { return nil }
        let failed = results.filter { $0.error != nil }.map(\.tracker.name)
        if !failed.isEmpty {
            return "Couldn't sync to \(failed.joined(separator: ", "))"
        }
        let names = results.map(\.tracker.name).joined(separator: ", ")
        return "Synced to \(names) · ch \(chapterLabel(first.chapter))"
    }

    private static func chapterLabel(_ chapter: Double) -> String {
        chapter.rounded() == chapter ? String(Int(chapter)) : String(chapter)
    }
}
