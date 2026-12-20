import Foundation
import MangaCore

/// What the presence centre needs from Discord: link an account, connect, set and clear the activity. The real one
/// wraps the Social SDK (`BridgeSink`, only when the build links it, `YORIN_DISCORD`); tests and builds without the
/// SDK have none.
@MainActor
protocol DiscordSink: AnyObject {
    func authorize() async -> DiscordAuthResult
    func refresh(_ refreshToken: String) async -> DiscordAuthResult
    /// Connects with an access token; the Discord display name when it worked.
    func connect(accessToken: String) async -> Result<String?, DiscordSinkError>
    func disconnect()
    func send(_ activity: DiscordPresence.Activity) async -> DiscordSendResult
    func clear()
    /// Pumps the SDK's callbacks (called on a timer while connecting or connected).
    func pump()
    /// The SDK says the connection dropped or the token is about to expire.
    var onTokenExpiring: (() -> Void)? { get set }
    var onDisconnected: (() -> Void)? { get set }
}

struct DiscordSinkError: Error, Equatable {
    var message: String
}

enum DiscordAuthResult: Equatable {
    case tokens(DiscordTokens)
    case cancelled
    case failed(String)
}

enum DiscordSendResult: Equatable {
    case sent
    /// Discord rate limited the update; try again after this many seconds.
    case retry(after: Double)
}

/// The linked account's tokens (public client: access token for 7 days, refresh token that does not expire).
struct DiscordTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date

    /// Refresh when less than a day is left.
    func needsRefresh(now: Date = .now) -> Bool {
        expiresAt.timeIntervalSince(now) < 24 * 3600
    }
}

#if YORIN_DISCORD

    /// The Social SDK behind `YorinDiscordBridge` (App/Discord/YorinDiscordBridge.mm).
    @MainActor
    final class BridgeSink: DiscordSink {
        private let bridge = YorinDiscordBridge(applicationID: UInt64(DiscordPresence.applicationID) ?? 0)
        var onTokenExpiring: (() -> Void)?
        var onDisconnected: (() -> Void)?

        init() {
            bridge.onTokenExpiring = { [weak self] in
                Task { @MainActor in self?.onTokenExpiring?() }
            }
            bridge.onDisconnected = { [weak self] _ in
                Task { @MainActor in self?.onDisconnected?() }
            }
        }

        func authorize() async -> DiscordAuthResult {
            await withCheckedContinuation { continuation in
                bridge.authorize { access, refresh, expiresIn, cancelled, error in
                    guard let access, let refresh, error == nil else {
                        continuation.resume(returning: cancelled ? .cancelled : .failed(error ?? "Sign-in failed"))
                        return
                    }
                    let expires = Date(timeIntervalSinceNow: TimeInterval(expiresIn))
                    continuation.resume(returning: .tokens(.init(
                        accessToken: access,
                        refreshToken: refresh,
                        expiresAt: expires
                    )))
                }
            }
        }

        func refresh(_ refreshToken: String) async -> DiscordAuthResult {
            await withCheckedContinuation { continuation in
                bridge.refreshToken(refreshToken) { access, refresh, expiresIn, error in
                    guard let access, error == nil else {
                        continuation.resume(returning: .failed(error ?? "Refresh failed"))
                        return
                    }
                    continuation.resume(returning: .tokens(.init(
                        accessToken: access,
                        refreshToken: refresh ?? refreshToken,
                        expiresAt: Date(timeIntervalSinceNow: TimeInterval(expiresIn))
                    )))
                }
            }
        }

        func connect(accessToken: String) async -> Result<String?, DiscordSinkError> {
            await withCheckedContinuation { continuation in
                bridge.connect(withAccessToken: accessToken) { connected, name, error in
                    continuation.resume(returning: connected ? .success(name) : .failure(.init(message: error ?? "")))
                }
            }
        }

        func disconnect() {
            bridge.disconnect()
        }

        func send(_ activity: DiscordPresence.Activity) async -> DiscordSendResult {
            await withCheckedContinuation { continuation in
                bridge.updateActivityType(
                    activity.type == .watching ? 3 : 0,
                    details: activity.details,
                    state: activity.state,
                    startMs: UInt64(max(activity.startMs ?? 0, 0)),
                    endMs: UInt64(max(activity.endMs ?? 0, 0)),
                    largeImage: activity.largeImage,
                    largeText: activity.largeText,
                    smallImage: activity.smallImage,
                    smallText: activity.smallText,
                    buttonLabels: activity.buttons.map(\.label),
                    buttonURLs: activity.buttons.map(\.url)
                ) { ok, retryAfter in
                    continuation.resume(returning: ok ? .sent : .retry(after: max(retryAfter, 1)))
                }
            }
        }

        func clear() {
            bridge.clearActivity()
        }

        func pump() {
            YorinDiscordBridge.runCallbacks()
        }
    }
#endif
