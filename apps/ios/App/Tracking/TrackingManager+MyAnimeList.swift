import AuthenticationServices
import Foundation
import MangaData
import SwiftUI

/// MyAnimeList's login, token refresh (J2K's `MyAnimeListInterceptor`) and entry handling.
extension TrackingManager {
    #if !os(tvOS)
        /// OAuth2 authorization code with PKCE "plain" in a browser sheet, as J2K's MAL login.
        func logInToMyAnimeList(with session: WebAuthenticationSession) async throws {
            let verifier = MyAnimeListAPI.makeCodeVerifier()
            let state = UUID().uuidString
            let callback = try await session.authenticate(
                using: MyAnimeListAPI.authorizeURL(codeVerifier: verifier, state: state),
                callbackURLScheme: MyAnimeListAPI.redirectScheme,
                preferredBrowserSession: .shared
            )
            if let reason = MyAnimeListAPI.authError(fromRedirect: callback) {
                throw TrackerError.api("MyAnimeList refused the login: \(reason)")
            }
            guard let code = MyAnimeListAPI.authCode(fromRedirect: callback, state: state) else {
                throw TrackerError.api("MyAnimeList did not return an authorization code.")
            }
            let oauth: MALOAuth
            do {
                oauth = try await MyAnimeListAPI.fetchToken(
                    MyAnimeListAPI.tokenRequest(code: code, codeVerifier: verifier),
                    step: "Exchanging the MyAnimeList login code for a token"
                )
            } catch is MyAnimeListAPI.Unauthorized {
                throw TrackerError.api("MyAnimeList refused the login code (HTTP 401). Try logging in again.")
            } catch let TrackerError.api(message) where message.hasPrefix("MyAnimeList returned") {
                throw TrackerError.api("Exchanging the MyAnimeList login code for a token failed. \(message)")
            }
            // Keep the login even if the profile can't be loaded: the name is only for display.
            setMALOAuth(oauth)
            do {
                let name = try await MyAnimeListAPI(token: oauth.accessToken).currentUser()
                malUserName = name
                defaults.set(name, forKey: "myanimelist_user_name")
            } catch {
                malUserName = nil
                throw TrackerError.api(
                    "Logged in to MyAnimeList, but your user name couldn't be loaded. " + error.localizedDescription
                )
            }
        }

    #endif

    func setMALOAuth(_ oauth: MALOAuth?) {
        malOAuth = oauth
        let json = oauth.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        Keychain.set(json, for: malTokenKey)
    }

    /// Runs a MAL call with a fresh token: refreshes it when expired, and once more if MAL says
    /// it's unauthorized. A refresh MAL rejects logs out.
    func myAnimeList<Result>(_ call: (MyAnimeListAPI) async throws -> Result) async throws -> Result {
        guard var oauth = malOAuth else { throw TrackerError.notLoggedIn }
        if oauth.isExpired() {
            oauth = try await refreshMALToken(oauth)
        }
        do {
            return try await call(MyAnimeListAPI(token: oauth.accessToken))
        } catch is MyAnimeListAPI.Unauthorized {
            oauth = try await refreshMALToken(oauth)
            do {
                return try await call(MyAnimeListAPI(token: oauth.accessToken))
            } catch is MyAnimeListAPI.Unauthorized {
                expireLogin(.myAnimeList)
                throw TrackerError.loginExpired(.myAnimeList)
            }
        }
    }

    /// One refresh at a time: MAL rotates refresh tokens, so parallel refreshes would race.
    private func refreshMALToken(_ oauth: MALOAuth) async throws -> MALOAuth {
        if let malRefresh {
            return try await malRefresh.value
        }
        let task = Task { try await MyAnimeListAPI.fetchToken(MyAnimeListAPI.refreshRequest(oauth)) }
        malRefresh = task
        defer { malRefresh = nil }
        do {
            let refreshed = try await task.value
            setMALOAuth(refreshed)
            return refreshed
        } catch is MyAnimeListAPI.Unauthorized {
            expireLogin(.myAnimeList)
            throw TrackerError.loginExpired(.myAnimeList)
        } catch let TrackerError.api(message) where message.contains("HTTP 400") {
            expireLogin(.myAnimeList)
            throw TrackerError.loginExpired(.myAnimeList)
        }
    }

    /// J2K's MAL `bind`: the user's list entry if there is one, otherwise added as Reading.
    func bindMyAnimeList(_ media: TrackerMedia, mangaID: Int64) async throws -> TrackRecord {
        let found = try await myAnimeList { try await $0.listEntry(mediaID: media.id) }
        let track = TrackRecord(
            mangaID: mangaID,
            syncID: TrackerID.myAnimeList.rawValue,
            mediaID: media.id,
            title: media.title,
            totalChapters: media.chapters ?? found.totalChapters,
            status: MALStatus.reading.rawValue,
            trackingURL: media.url
        )
        if let entry = found.entry {
            return entry.applied(to: track)
        }
        let saved = try await myAnimeList { try await $0.update(track) }
        return saved.applied(to: track)
    }

    /// J2K's MAL `refresh`: the list entry from MAL. Nil when it's no longer on the user's list;
    /// unlike J2K the local entry isn't sent back then, as a refresh only reads.
    func refreshedMyAnimeList(_ track: TrackRecord) async throws -> TrackRecord? {
        let found = try await myAnimeList { try await $0.listEntry(mediaID: track.mediaID) }
        var track = track
        if found.totalChapters > 0 {
            track.totalChapters = found.totalChapters
        }
        return found.entry?.applied(to: track)
    }
}
