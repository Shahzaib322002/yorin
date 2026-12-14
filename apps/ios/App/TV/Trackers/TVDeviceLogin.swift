import Foundation
import MangaData
import Observation

/// What Trakt's device-code login (`/oauth/device/code`, then `/oauth/device/token`) answers, on top of the same
/// client iOS logs in with. Trakt's answer to a poll is its status code: 200 token, 400 not yet, 404 unknown code,
/// 409 already used, 410 expired, 418 declined, 429 too fast.
extension TraktClient {
    struct DeviceCode: Equatable, Sendable {
        var deviceCode: String
        var userCode: String
        var verificationURL: String
        var expiresIn: Int
        var interval: Int
    }

    func requestDeviceCode() async throws -> DeviceCode {
        let request = TraktRequests.authorized(
            TraktRequests.post("\(TraktRequests.api)/oauth/device/code", ["client_id": TraktRequests.clientID]),
            accessToken: nil
        )
        let (data, response) = try await transport(request)
        let root = TraktRequests.object(data)
        guard (200 ..< 300).contains(response.statusCode), let device = root["device_code"] as? String,
              let code = root["user_code"] as? String
        else { throw TrackerError.api("Trakt didn't return a code (HTTP \(response.statusCode)). Try again.") }
        return DeviceCode(
            deviceCode: device,
            userCode: code,
            verificationURL: root["verification_url"] as? String ?? "https://trakt.tv/activate",
            expiresIn: TraktRequests.int(root["expires_in"]) ?? 600,
            interval: TraktRequests.int(root["interval"]) ?? 5
        )
    }

    /// One poll. A token logs in (and stores the user name, as the browser login does).
    func pollDeviceCode(_ deviceCode: String) async throws -> TVDeviceLogin.Poll {
        let request = TraktRequests.authorized(
            TraktRequests.post("\(TraktRequests.api)/oauth/device/token", [
                "code": deviceCode, "client_id": TraktRequests.clientID,
            ]),
            accessToken: nil
        )
        let (data, response) = try await transport(request)
        switch response.statusCode {
        case 200 ..< 300:
            try setToken(TraktRequests.parseToken(data, now: now()))
            defaults.set(TraktRequests.redirect, forKey: Keys.loginRedirect)
            if let body = try? await call(TraktRequests.settings()), let name = TraktRequests.parseUsername(body) {
                setUsername(name)
            }
            return .token
        case 400: return .pending
        case 429: return .slowDown
        case 404, 409, 410: return .expired
        case 418: return .denied
        default: throw TrackerError.api("Trakt returned HTTP \(response.statusCode).")
        }
    }

    func setUsername(_ name: String) {
        username = name
        defaults.set(name, forKey: Keys.username)
    }
}

/// The TV's sign-in to Trakt and Simkl: a code shown on the screen, entered on trakt.tv/activate or simkl.com/pin on
/// the phone; the TV polls until it is approved. Restarts with a fresh code when one expires.
@MainActor
@Observable
final class TVDeviceLogin {
    enum Poll: Equatable, Sendable {
        case token
        case pending
        case slowDown
        case expired
        case denied
    }

    enum Phase: Equatable {
        case requesting
        case waiting(code: String, url: String)
        case done
        case failed(String)
    }

    let tracker: TrackerID
    private(set) var phase = Phase.requesting
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let model: TVModel

    init(tracker: TrackerID, model: TVModel) {
        self.tracker = tracker
        self.model = model
    }

    func start() {
        stop()
        phase = .requesting
        task = Task { await run() }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func requestCode(_ tv: TVTracking) async throws -> TraktClient.DeviceCode {
        if tracker == .trakt {
            return try await tv.trakt.requestDeviceCode()
        }
        let code = try await tv.simkl.requestDeviceCode()
        return TraktClient.DeviceCode(
            deviceCode: code.deviceCode, userCode: code.userCode, verificationURL: code.verificationURL,
            expiresIn: code.expiresIn, interval: code.interval
        )
    }

    private func run() async {
        let tv = model.tracking.tv
        while !Task.isCancelled {
            do {
                let code = try await requestCode(tv)
                let device = code.deviceCode
                phase = .waiting(code: code.userCode, url: code.verificationURL)
                var wait = max(code.interval, 1)
                let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
                while !Task.isCancelled, Date() < deadline {
                    try await Task.sleep(for: .seconds(wait))
                    let poll: Poll
                    if tracker == .trakt {
                        poll = try await tv.trakt.pollDeviceCode(device)
                        if poll == .token {
                            tv.onLoggedIn(.trakt)
                        }
                    } else {
                        switch try await tv.pollSimkl(device) {
                        case .token: poll = .token
                        case .pending: poll = .pending
                        case .slowDown: poll = .slowDown
                        case .expired: poll = .expired
                        case .denied: poll = .denied
                        }
                    }
                    switch poll {
                    case .token:
                        model.trackerLoggedIn(tracker)
                        phase = .done
                        return
                    case .pending: continue
                    case .slowDown: wait += 5
                    case .expired: break
                    case .denied:
                        phase = .failed("The \(tracker.name) sign-in was declined.")
                        return
                    }
                    if poll == .expired {
                        break
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                phase = .failed(error.localizedDescription)
                return
            }
        }
    }
}
