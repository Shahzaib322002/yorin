import Foundation
import MangaData

/// Kitsu and MangaUpdates: the trackers you log in to with a username and password, from the
/// native login sheet. Mirrors J2K's `Kitsu.kt` and `MangaUpdates.kt`.
extension TrackingManager {
    // MARK: Login

    func logIn(_ tracker: TrackerID, username: String, password: String) async throws {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !password.isEmpty else {
            throw TrackerError.api("Enter your \(tracker.name) username and password.")
        }
        switch tracker {
        case .kitsu: try await logInToKitsu(username: username, password: password)
        case .mangaUpdates: try await logInToMangaUpdates(username: username, password: password)
        default: throw TrackerError.api("\(tracker.name) doesn't use a password login.")
        }
        clearExpiredLogin(tracker)
    }

    /// J2K's `Kitsu.login`: the password grant, then the user's ID.
    private func logInToKitsu(username: String, password: String) async throws {
        let oauth = try await KitsuAPI.fetchToken(
            KitsuAPI.loginRequest(username: username, password: password), step: "Logging in to Kitsu"
        )
        let userID = try await KitsuAPI(token: oauth.accessToken).currentUser()
        setKitsuOAuth(oauth)
        kitsuUserID = userID
        kitsuUserName = username
        defaults.set(userID, forKey: Self.kitsuUserIDKey)
        defaults.set(username, forKey: Self.kitsuUserNameKey)
    }

    /// J2K's `MangaUpdates.login`: the session token is the credential.
    private func logInToMangaUpdates(username: String, password: String) async throws {
        let session = try await MangaUpdatesAPI.logIn(username: username, password: password)
        Keychain.set(session.sessionToken, for: Self.mangaUpdatesTokenKey)
        mangaUpdatesToken = session.sessionToken
        mangaUpdatesUserName = username
        defaults.set(username, forKey: Self.mangaUpdatesUserNameKey)
    }

    func logOutOfPasswordTracker(_ tracker: TrackerID) {
        switch tracker {
        case .kitsu:
            setKitsuOAuth(nil)
            kitsuUserID = nil
            kitsuUserName = nil
            defaults.removeObject(forKey: Self.kitsuUserIDKey)
            defaults.removeObject(forKey: Self.kitsuUserNameKey)
        case .mangaUpdates:
            Keychain.set(nil, for: Self.mangaUpdatesTokenKey)
            mangaUpdatesToken = nil
            mangaUpdatesUserName = nil
            defaults.removeObject(forKey: Self.mangaUpdatesUserNameKey)
        default:
            break
        }
    }

    func setKitsuOAuth(_ oauth: KitsuOAuth?) {
        kitsuOAuth = oauth
        let json = oauth.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        Keychain.set(json, for: Self.kitsuTokenKey)
    }

    // MARK: Kitsu

    /// Runs a Kitsu call with a fresh token, as J2K's `KitsuInterceptor`: refreshed when it's
    /// about to expire, and once more if Kitsu says it's unauthorized.
    func kitsu<Result>(_ call: (KitsuAPI) async throws -> Result) async throws -> Result {
        guard var oauth = kitsuOAuth else { throw TrackerError.notLoggedIn }
        if oauth.isExpired(), oauth.refreshToken != nil {
            oauth = await (try? refreshKitsuToken(oauth)) ?? oauth
        }
        do {
            return try await call(KitsuAPI(token: oauth.accessToken))
        } catch is KitsuAPI.Unauthorized {
            oauth = try await refreshKitsuToken(oauth)
            do {
                return try await call(KitsuAPI(token: oauth.accessToken))
            } catch is KitsuAPI.Unauthorized {
                expireLogin(.kitsu)
                throw TrackerError.loginExpired(.kitsu)
            }
        }
    }

    private func refreshKitsuToken(_ oauth: KitsuOAuth) async throws -> KitsuOAuth {
        guard let refreshToken = oauth.refreshToken else {
            expireLogin(.kitsu)
            throw TrackerError.loginExpired(.kitsu)
        }
        do {
            let refreshed = try await KitsuAPI.fetchToken(
                KitsuAPI.refreshRequest(refreshToken: refreshToken), step: "Refreshing the Kitsu login"
            )
            setKitsuOAuth(refreshed)
            return refreshed
        } catch let TrackerError.api(message) where message.contains("invalid") {
            expireLogin(.kitsu)
            throw TrackerError.loginExpired(.kitsu)
        }
    }

    /// J2K's Kitsu `bind`: the user's entry if there is one (sent back with any local progress),
    /// otherwise added as Reading.
    func bindKitsu(_ media: TrackerMedia, mangaID: Int64) async throws -> TrackRecord {
        guard let userID = kitsuUserID else { throw TrackerError.notLoggedIn }
        let local = TrackRecord(
            mangaID: mangaID,
            syncID: TrackerID.kitsu.rawValue,
            mediaID: media.id,
            title: media.title,
            totalChapters: media.chapters ?? 0,
            status: KitsuStatus.reading.rawValue,
            trackingURL: media.url
        )
        if var found = try await kitsu({ try await $0.findEntry(mangaID: media.id, userID: userID) }) {
            found.trackingURL = media.url
            if found.totalChapters == 0 {
                found.totalChapters = local.totalChapters
            }
            return found
        }
        let libraryID = try await kitsu { try await $0.add(local, mangaID: media.id, userID: userID) }
        var track = local
        track.mediaID = libraryID
        track.libraryID = libraryID
        return track
    }

    /// J2K's Kitsu `refresh`: the entry by its library ID.
    func refreshedKitsu(_ track: TrackRecord) async throws -> TrackRecord? {
        guard var remote = try await kitsu({ try await $0.entry(libraryID: track.mediaID) }) else { return nil }
        if remote.trackingURL.isEmpty {
            remote.trackingURL = track.trackingURL
        }
        return remote
    }

    // MARK: MangaUpdates

    func mangaUpdates<Result>(_ call: (MangaUpdatesAPI) async throws -> Result) async throws -> Result {
        guard let token = mangaUpdatesToken else { throw TrackerError.notLoggedIn }
        do {
            return try await call(MangaUpdatesAPI(token: token))
        } catch is MangaUpdatesAPI.Unauthorized {
            expireLogin(.mangaUpdates)
            throw TrackerError.loginExpired(.mangaUpdates)
        }
    }

    /// J2K's MangaUpdates `bind`: the user's list entry if the series is on a list, otherwise
    /// added to the reading list.
    func bindMangaUpdates(_ media: TrackerMedia, mangaID: Int64) async throws -> TrackRecord {
        let track = TrackRecord(
            mangaID: mangaID,
            syncID: TrackerID.mangaUpdates.rawValue,
            mediaID: media.id,
            title: media.title,
            status: MangaUpdatesStatus.reading.rawValue,
            trackingURL: media.url
        )
        if let found = try await mangaUpdates({ try await $0.entry(for: track) }) {
            return found
        }
        try await mangaUpdates { try await $0.add(track) }
        return track
    }
}
