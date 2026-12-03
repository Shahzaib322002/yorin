import AuthenticationServices
import Foundation
import MangaData
import Observation
import Security
import SwiftUI

/// J2K's trackers (`TrackManager`), with its IDs: they are stored in the database and backups.
enum TrackerID: Int, CaseIterable, Identifiable, Codable {
    case myAnimeList = 1
    case aniList = 2
    case kitsu = 3
    case shikimori = 4
    case bangumi = 5
    case komga = 6
    case mangaUpdates = 7
    case kavita = 8
    case suwayomi = 9
    case hikka = 10
    case mangaBaka = 11
    /// Movies & TV (the Android build's ids, also in `media_track` and backups).
    case simkl = 101
    case trakt = 7701

    var id: Int {
        rawValue
    }

    var name: String {
        switch self {
        case .myAnimeList: "MyAnimeList"
        case .aniList: "AniList"
        case .kitsu: "Kitsu"
        case .shikimori: "Shikimori"
        case .bangumi: "Bangumi"
        case .komga: "Komga"
        case .mangaUpdates: "MangaUpdates"
        case .kavita: "Kavita"
        case .suwayomi: "Suwayomi"
        case .hikka: "Hikka"
        case .mangaBaka: "MangaBaka"
        case .simkl: "Simkl"
        case .trakt: "Trakt"
        }
    }

    /// The manga trackers: everything but the Movies & TV ones. Manga screens and logic use this, never `allCases`.
    static let mangaTrackers: [TrackerID] = allCases.filter { !tvTrackers.contains($0) }

    /// The Movies & TV trackers, in the order chips and settings use.
    static let tvTrackers: [TrackerID] = [.trakt, .simkl]

    /// Trackers that work so far; the rest show as coming soon.
    var isAvailable: Bool {
        [.aniList, .myAnimeList, .kitsu, .mangaUpdates].contains(self)
    }

    /// Logged in with a username and password in the app, rather than in a browser sheet.
    var usesPasswordLogin: Bool {
        self == .kitsu || self == .mangaUpdates
    }

    /// The tracker's statuses in J2K's order, as (stored value, title).
    var statuses: [(value: Int, title: String)] {
        switch self {
        case .myAnimeList: MALStatus.ordered.map { ($0.rawValue, $0.title) }
        case .kitsu: KitsuStatus.ordered.map { ($0.rawValue, $0.title) }
        case .mangaUpdates: MangaUpdatesStatus.ordered.map { ($0.rawValue, $0.title) }
        default: AniListStatus.ordered.map { ($0.rawValue, $0.title) }
        }
    }

    /// J2K's `readingStatus()`, `completedStatus()`, `planningStatus()` and the paused status.
    var readingStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.reading.rawValue
        case .kitsu: KitsuStatus.reading.rawValue
        case .mangaUpdates: MangaUpdatesStatus.reading.rawValue
        default: AniListStatus.reading.rawValue
        }
    }

    var completedStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.completed.rawValue
        case .kitsu: KitsuStatus.completed.rawValue
        case .mangaUpdates: MangaUpdatesStatus.complete.rawValue
        default: AniListStatus.completed.rawValue
        }
    }

    var planningStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.planToRead.rawValue
        case .kitsu: KitsuStatus.planToRead.rawValue
        case .mangaUpdates: MangaUpdatesStatus.wishList.rawValue
        default: AniListStatus.planToRead.rawValue
        }
    }

    var pausedStatus: Int {
        switch self {
        case .myAnimeList: MALStatus.onHold.rawValue
        case .kitsu: KitsuStatus.onHold.rawValue
        case .mangaUpdates: MangaUpdatesStatus.onHold.rawValue
        default: AniListStatus.paused.rawValue
        }
    }

    /// The tracker's logo in the asset catalog, from J2K's `getLogo()`. Hikka's is a vector
    /// with a gradient in J2K and has no bitmap here.
    var logoAsset: String? {
        switch self {
        case .myAnimeList: "TrackerMyAnimeList"
        case .aniList: "TrackerAniList"
        case .kitsu: "TrackerKitsu"
        case .shikimori: "TrackerShikimori"
        case .bangumi: "TrackerBangumi"
        case .komga: "TrackerKomga"
        case .mangaUpdates: "TrackerMangaUpdates"
        case .kavita: "TrackerKavita"
        case .suwayomi: "TrackerSuwayomi"
        case .hikka, .simkl, .trakt: nil
        case .mangaBaka: "TrackerMangaBaka"
        }
    }

    /// What the logo tile shows when there is no bitmap: the service's initials.
    var logoInitials: String {
        switch self {
        case .trakt: "TR"
        default: String(name.prefix(1))
        }
    }

    /// The tile behind the logo, J2K's `getLogoColor()`; clear where J2K's is transparent.
    var logoColor: Color {
        switch self {
        case .myAnimeList: Color(red: 46 / 255, green: 82 / 255, blue: 162 / 255)
        case .aniList: Color(red: 18 / 255, green: 25 / 255, blue: 35 / 255)
        case .kitsu: Color(red: 51 / 255, green: 37 / 255, blue: 50 / 255)
        case .shikimori: Color(red: 40 / 255, green: 40 / 255, blue: 40 / 255)
        case .bangumi: Color(red: 240 / 255, green: 145 / 255, blue: 153 / 255)
        case .hikka: Color(red: 34 / 255, green: 108 / 255, blue: 187 / 255)
        case .mangaBaka: Color(red: 124 / 255, green: 77 / 255, blue: 255 / 255)
        case .trakt: Color(red: 237 / 255, green: 28 / 255, blue: 36 / 255)
        case .simkl: Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
        case .komga, .mangaUpdates, .kavita, .suwayomi: .clear
        }
    }
}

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

/// Keychain storage for tracker tokens.
enum Keychain {
    static func set(_ value: String?, for key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        guard let value else { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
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
        default:
            logOutOfPasswordTracker(tracker)
        }
    }

    // MARK: Scores

    /// The tracker's score choices, J2K's `getScoreList`.
    func scoreChoices(for tracker: TrackerID) -> [String] {
        switch tracker {
        case .myAnimeList, .trakt, .simkl: (0 ... 10).map(String.init)
        case .kitsu: KitsuStatus.scoreChoices
        case .mangaUpdates: MangaUpdatesStatus.scoreChoices
        default: aniListScoreFormat.choices
        }
    }

    func scoreIndex(_ score: Double, tracker: TrackerID) -> Int {
        switch tracker {
        case .myAnimeList, .trakt, .simkl: min(max(Int(score), 0), 10)
        case .kitsu: KitsuStatus.index(forScore: score)
        case .mangaUpdates: MangaUpdatesStatus.index(forScore: score)
        default: aniListScoreFormat.index(forScore: score)
        }
    }

    func score(forIndex index: Int, tracker: TrackerID) -> Double {
        switch tracker {
        case .myAnimeList, .trakt, .simkl: Double(index)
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

    /// Links a manga to a tracker entry: reuses the user's list entry if there is one,
    /// otherwise adds it as Reading (J2K's `bind`).
    func bind(_ media: TrackerMedia, mangaID: Int64, app: AppModel) async throws -> TrackRecord {
        var track = switch media.tracker {
        case .myAnimeList: try await bindMyAnimeList(media, mangaID: mangaID)
        case .kitsu: try await bindKitsu(media, mangaID: mangaID)
        case .mangaUpdates: try await bindMangaUpdates(media, mangaID: mangaID)
        default: try await bindAniList(media, mangaID: mangaID)
        }
        track.mangaID = mangaID
        return try await app.database.saveTrack(track)
    }

    private func bindAniList(_ media: TrackerMedia, mangaID: Int64) async throws -> TrackRecord {
        guard let userID = aniListUserID else { throw TrackerError.notLoggedIn }
        if let existing = try await aniListCall({ try await $0.libraryEntry(mediaID: media.id, userID: userID) }) {
            return existing
        }
        var track = TrackRecord(
            mangaID: mangaID,
            syncID: TrackerID.aniList.rawValue,
            mediaID: media.id,
            title: media.title,
            totalChapters: media.chapters ?? 0,
            status: AniListStatus.reading.rawValue,
            trackingURL: media.url
        )
        track.libraryID = try await aniListCall { try await $0.add(track) }
        return track
    }

    /// Saves a changed entry locally and on the tracker.
    func update(_ track: TrackRecord, app: AppModel) async throws -> TrackRecord {
        switch TrackerID(rawValue: track.syncID) {
        case .myAnimeList:
            let saved = try await myAnimeList { try await $0.update(track) }
            return try await app.database.saveTrack(saved.applied(to: track))
        case .kitsu:
            let saved = try await kitsu { try await $0.update(track) }
            return try await app.database.saveTrack(saved)
        case .mangaUpdates:
            try await mangaUpdates { try await $0.update(track) }
            return try await app.database.saveTrack(track)
        default:
            try await aniListCall { try await $0.update(track) }
            return try await app.database.saveTrack(track)
        }
    }

    /// Unlinks the manga, optionally removing the entry from the tracker too.
    func remove(_ track: TrackRecord, fromTracker: Bool, app: AppModel) async throws {
        if fromTracker {
            switch TrackerID(rawValue: track.syncID) {
            case .aniList:
                if let listID = track.libraryID {
                    try await aniListCall { try await $0.remove(listID: listID) }
                }
            case .myAnimeList:
                try await myAnimeList { try await $0.remove(mediaID: track.mediaID) }
            case .kitsu:
                try await kitsu { try await $0.remove(libraryID: track.mediaID) }
            case .mangaUpdates:
                try await mangaUpdates { try await $0.remove(seriesID: track.mediaID) }
            default:
                break
            }
        }
        try await app.database.deleteTrack(mangaID: track.mangaID, syncID: track.syncID)
    }

    /// After a chapter is finished in the reader, unless "Update progress after reading" is off
    /// (J2K's `updateTrackChapterAfterReading`). Returns what was sent to each tracker, empty when
    /// nothing was, so the reader can say whether it synced.
    @discardableResult
    func chapterRead(mangaID: Int64, chapterNumber: Double, app: AppModel) async -> [TrackSyncResult] {
        guard options.autoUpdateTrack else { return [] }
        return await pushProgress(mangaID: mangaID, chapterNumber: chapterNumber, app: app)
    }

    /// Raises progress (never lowers it), marks Reading, and Completed when the last chapter is
    /// read, on every logged-in tracker. Mirrors J2K's `updateTrackChapterRead`.
    @discardableResult
    func pushProgress(mangaID: Int64, chapterNumber: Double, app: AppModel) async -> [TrackSyncResult] {
        guard chapterNumber > 0, TrackerID.mangaTrackers.contains(where: isLoggedIn) else { return [] }
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        var results: [TrackSyncResult] = []
        for track in tracks {
            guard let tracker = TrackerID(rawValue: track.syncID), isLoggedIn(tracker),
                  let updated = Self.progressed(track, chapter: chapterNumber) else { continue }
            do {
                _ = try await update(updated, app: app)
                results.append(TrackSyncResult(tracker: tracker, chapter: updated.lastChapterRead, error: nil))
            } catch {
                results.append(TrackSyncResult(
                    tracker: tracker,
                    chapter: updated.lastChapterRead,
                    error: error.localizedDescription
                ))
            }
        }
        return results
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
