import Foundation
import MangaCore

/// Tracker logins from Receive from iPhone, written to the Keychain items and preferences iOS reads them from, so a
/// tracker client on the TV finds them where it always looks.
enum TVTrackerLogins {
    static func store(_ logins: [TVTransferTracker], defaults: UserDefaults = .standard) -> Int {
        var stored = 0
        for login in logins {
            switch login.id {
            case "anilist":
                Keychain.set(login.accessToken, for: "tracker.anilist.token")
                if let id = login.userId.flatMap(Int.init) {
                    defaults.set(id, forKey: "anilist_user_id")
                }
            case "kitsu":
                var json: [String: Any] = [
                    "access_token": login.accessToken,
                    "token_type": login.tokenType ?? "Bearer",
                    "created_at": login.createdAt ?? Int64(Date().timeIntervalSince1970),
                    "expires_in": login.expiresIn ?? 2_592_000,
                ]
                json["refresh_token"] = login.refreshToken
                if let data = try? JSONSerialization.data(withJSONObject: json) {
                    Keychain.set(String(decoding: data, as: UTF8.self), for: "tracker.kitsu.oauth")
                }
                defaults.set(login.userId, forKey: "kitsu_user_id")
                defaults.set(login.userName, forKey: "kitsu_user_name")
            case "mangaupdates":
                Keychain.set(login.accessToken, for: "tracker.mangaupdates.session")
                defaults.set(login.userName, forKey: "mangaupdates_user_name")
            case "trakt":
                let json: [String: Any] = [
                    "accessToken": login.accessToken,
                    "refreshToken": login.refreshToken ?? "",
                    "expiresAt": login.expiresAt ?? 0,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: json) {
                    Keychain.set(String(decoding: data, as: UTF8.self), for: "tracker.trakt.oauth")
                }
                defaults.set(login.userName, forKey: "trakt_user_name")
                defaults.set(login.redirect, forKey: "trakt_login_redirect")
            case "simkl":
                Keychain.set(login.accessToken, for: "tracker.simkl.token")
                defaults.set(login.userName, forKey: "simkl_user_name")
            default:
                continue
            }
            stored += 1
        }
        return stored
    }
}
