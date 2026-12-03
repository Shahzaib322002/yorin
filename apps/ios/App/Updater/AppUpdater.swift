import Foundation
import Observation
import UIKit

/// The in-app update check (the Android app's `AppUpdateChecker`): lists the releases repo on launch
/// (at most hourly) and on every return to the foreground (at most every six hours), and offers the
/// newest release carrying this build's IPA. Rate limits and being offline are silent unless the
/// check was asked for.
///
/// An update found by a check stays known (`pending`, kept across launches) until it's installed,
/// skipped or replaced, so it still shows once the screen is free even when no check is due.
@MainActor
@Observable
final class AppUpdater {
    static let shared = AppUpdater()

    static let automaticKey = "app_update_automatic"
    static let lastCheckKey = "app_update_last_check"
    static let skippedKey = "app_update_skipped_tags"
    static let pendingKey = "app_update_pending"
    static let snoozedKey = "app_update_snoozed_until"

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppUpdate)
        case failed(String)
    }

    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private(set) var status: Status = .idle
    /// The update on show in the sheet, or nil.
    var presented: AppUpdate?
    /// The newest update the last check found, waiting to be shown when the screen is free.
    private(set) var pending: AppUpdate?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let repo: String
    @ObservationIgnored private let assetName: String
    @ObservationIgnored private let bundleID: String?
    @ObservationIgnored private let installedBuild: Int
    @ObservationIgnored private let now: () -> Date

    init(
        defaults: UserDefaults = .standard,
        repo: String = UpdateConfig.repo,
        assetName: String = UpdateVariant.assetName(),
        bundleID: String? = Bundle.main.bundleIdentifier,
        installedBuild: Int = Bundle.main.buildNumber,
        now: @escaping () -> Date = Date.init,
        fetch: @escaping Fetch = { try await URLSession.shared.data(for: $0) }
    ) {
        self.defaults = defaults
        self.repo = repo
        self.assetName = assetName
        self.bundleID = bundleID
        self.installedBuild = installedBuild
        self.now = now
        self.fetch = fetch
        // A stored update this build already has (it was installed) is dropped.
        if let stored = defaults.data(forKey: Self.pendingKey).flatMap(AppUpdate.decode),
           stored.build > installedBuild {
            pending = stored
            status = .available(stored)
        } else {
            defaults.removeObject(forKey: Self.pendingKey)
        }
    }

    var automaticEnabled: Bool {
        get {
            access(keyPath: \.automaticEnabled)
            return defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.automaticEnabled) {
                defaults.set(newValue, forKey: Self.automaticKey)
            }
        }
    }

    var lastCheck: Date? {
        defaults.object(forKey: Self.lastCheckKey) as? Date
    }

    var skippedTags: Set<String> {
        Set(defaults.stringArray(forKey: Self.skippedKey) ?? [])
    }

    var snoozedUntil: Date? {
        defaults.object(forKey: Self.snoozedKey) as? Date
    }

    var isConfigured: Bool {
        UpdateConfig.isConfigured(repo)
    }

    /// The known update, when it may show without being asked for: automatic checks on, not
    /// skipped and not put off with "Later".
    var presentable: AppUpdate? {
        guard automaticEnabled, let pending, UpdateRules.shouldPresent(
            pending,
            installedBuild: installedBuild,
            skipped: skippedTags,
            snoozedUntil: snoozedUntil,
            now: now()
        ) else { return nil }
        return pending
    }

    /// This variant's SideStore source (`sidestore/<asset>.json` in the releases repo).
    var sourceURL: URL? {
        UpdateVariant.sourceURL(assetName: assetName)
    }

    /// Checks when due (or always when `force`). Returns the update found, if any; an automatic
    /// check leaves it in `pending` for the presenter, a forced one shows it straight away.
    @discardableResult
    func check(force: Bool = false, throttle: TimeInterval = UpdateConfig.throttle) async -> AppUpdate? {
        guard isConfigured, status != .checking, UpdateRules.shouldCheck(
            now: now(),
            lastCheck: lastCheck,
            force: force,
            automaticEnabled: automaticEnabled,
            throttle: throttle
        ), let url = UpdateConfig.releasesURL(repo: repo) else { return nil }
        let previous = status
        status = .checking
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        do {
            let (data, response) = try await fetch(request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            // Counted as a check even when rate limited, so the next foreground doesn't hit it again.
            defaults.set(now(), forKey: Self.lastCheckKey)
            guard (200 ..< 300).contains(code) else {
                let message = code == 403 || code == 429
                    ? "GitHub's rate limit was reached. Try again later."
                    : "The update server answered with error \(code)."
                status = force ? .failed(message) : restored(previous)
                return nil
            }
            let releases = try GitHubRelease.decodeList(data)
            let update = UpdateRules.pick(
                releases,
                assetName: assetName,
                installedBuild: installedBuild,
                bundleID: bundleID,
                skipped: force ? [] : skippedTags
            )
            setPending(update)
            if let update {
                status = .available(update)
                if force {
                    presented = update
                }
            } else {
                status = .upToDate
            }
            return update
        } catch {
            status = force ? .failed(Self.describe(error)) : restored(previous)
            return nil
        }
    }

    /// "Skip this version": hides only this tag; a later tag is offered again.
    func skip(_ update: AppUpdate) {
        var tags = skippedTags
        tags.insert(update.release.tagName)
        defaults.set(tags.sorted(), forKey: Self.skippedKey)
        setPending(nil)
        presented = nil
    }

    func dismiss() {
        presented = nil
    }

    /// The sheet went away ("Later", a swipe, or off to SideStore): it doesn't come back on its own
    /// for `UpdateConfig.snooze`.
    func snooze() {
        defaults.set(now().addingTimeInterval(UpdateConfig.snooze), forKey: Self.snoozedKey)
    }

    /// Opens SideStore with the `<bundle ID>.ipa` copy, else AltStore, else the release page in Safari.
    func install(_ update: AppUpdate) {
        Self.openFirst(SideStoreLink.candidates(for: update))
    }

    /// Adds this variant's source to SideStore (else AltStore), which then lists and updates Yorin.
    func addSource() {
        guard let sourceURL else { return }
        Self.openFirst(SideStoreLink.sourceCandidates(source: sourceURL))
    }

    private func setPending(_ update: AppUpdate?) {
        pending = update
        if let update, let data = AppUpdate.encode(update) {
            defaults.set(data, forKey: Self.pendingKey)
        } else {
            defaults.removeObject(forKey: Self.pendingKey)
        }
    }

    /// A silent failure leaves the earlier result (a known update stays listed in Settings).
    private func restored(_ previous: Status) -> Status {
        if case .available = previous {
            return previous
        }
        return .idle
    }

    /// The first URL an installed app can open; the last one (a web page) always opens.
    private static func openFirst(_ urls: [URL]) {
        let app = UIApplication.shared
        if let target = urls.dropLast().first(where: { app.canOpenURL($0) }) ?? urls.last {
            app.open(target)
        }
    }

    private static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "You're offline."
            case .timedOut:
                return "The update server didn't answer in time."
            default:
                break
            }
        }
        if error is DecodingError {
            return "The release list couldn't be read."
        }
        return error.localizedDescription
    }
}
