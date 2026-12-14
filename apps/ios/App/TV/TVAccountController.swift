import Foundation
import MangaData
import Observation
import os
import UIKit
import YorinAccount

/// The optional Yorin account on the TV: the same backend, device sign-in (`yorin://login?code=` QR, device platform
/// `tv`) and `CloudSyncEngine` as the iOS `AccountController`, without friends or the feed (not on the TV). It keeps
/// that controller's UserDefaults keys, so the sync position behaves the same. Its cloud copy is what rebuilds the
/// library when tvOS purges Caches.
@MainActor
@Observable
final class TVAccountController {
    private static let logger = Logger(subsystem: "Yorin", category: "tv-account")

    private enum Keys {
        static let syncState = "yorin_account_sync_state"
        static let lastSync = "yorin_account_last_sync"
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Nil when this build has no project configured (Config/Account.xcconfig).
    @ObservationIgnored let api: AccountAPI?
    private(set) var session: AccountSession?
    private(set) var profile: AccountProfile?
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var beta: BetaStatus?

    @ObservationIgnored private weak var model: TVModel?
    @ObservationIgnored private var observation: AnyObject?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false

    init(defaults: UserDefaults, config: AccountConfig? = AccountConfig.fromBundle()) {
        self.defaults = defaults
        api = config.map { AccountAPI(config: $0, store: KeychainTokenStore()) }
        lastSync = defaults.object(forKey: Keys.lastSync) as? Date
    }

    var isAvailable: Bool {
        api != nil
    }

    var isSignedIn: Bool {
        session != nil
    }

    var isHeld: Bool {
        beta == .waitlist || beta == .blocked
    }

    var displayName: String {
        let name = profile?.displayName ?? ""
        return name.isEmpty ? session?.providerName ?? session?.email ?? "Yorin account" : name
    }

    /// This install, for the account's device list.
    var deviceID: String {
        if let id = defaults.string(forKey: TVStorage.installIDKey) {
            return id
        }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: TVStorage.installIDKey)
        return id
    }

    // MARK: Lifecycle

    /// A purged library with a remembered sync position would only pull what changed since: start over instead.
    func resetForFullPull(database: AppDatabase) async {
        guard defaults.data(forKey: Keys.syncState) != nil else { return }
        defaults.removeObject(forKey: Keys.syncState)
        try? await database.cloudForget()
    }

    func start(model: TVModel) async {
        self.model = model
        guard let api else { return }
        await api.setSignedOutHandler { [weak self] in
            Task { @MainActor in self?.sessionEnded() }
        }
        session = await api.session
        guard isSignedIn else { return }
        observeChanges()
        await refreshProfile()
        await sync(model: model, reason: "launch")
    }

    func appBecameActive(model: TVModel) {
        guard isSignedIn, Date().timeIntervalSince(lastSync ?? .distantPast) > 30 else { return }
        Task { await sync(model: model, reason: "foreground") }
    }

    private func observeChanges() {
        guard observation == nil, let model else { return }
        observation = model.database.observeCloudChanges { [weak self] in
            Task { @MainActor in self?.changed() }
        }
    }

    private func changed() {
        guard isSignedIn, !isSyncing, !isHeld, let model else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            await self?.sync(model: model, reason: "change")
        }
    }

    private func sessionEnded() {
        session = nil
        profile = nil
        observation = nil
        lastError = "You were signed out. Sign in again to keep syncing."
    }

    // MARK: Sign in and out

    func startDeviceLogin() async throws -> DeviceLoginStart {
        guard let api else { throw AccountError.signedOut }
        return try await api.startDeviceLogin(deviceName: UIDevice.current.name, platform: .tv)
    }

    func pollDeviceLogin(code: String) async throws -> DeviceLoginPoll {
        guard let api else { throw AccountError.signedOut }
        return try await api.pollDeviceLogin(code: code)
    }

    func completeDeviceSignIn(tokenHash: String, model: TVModel) async throws {
        guard let api else { return }
        self.model = model
        session = try await api.verifyMagicLink(tokenHash: tokenHash)
        lastError = nil
        beta = nil
        // A new account starts from scratch: this library is merged into it, then everything is pulled.
        defaults.set(try? JSONEncoder().encode(CloudSyncState()), forKey: Keys.syncState)
        try? await model.database.cloudForget()
        do {
            try await api.registerDevice(
                id: deviceID,
                name: UIDevice.current.name,
                platform: .tv,
                appVersion: Bundle.main.shortVersion
            )
        } catch {
            Self.logger.error("Device registration failed: \(error.localizedDescription, privacy: .public)")
        }
        await refreshProfile()
        observeChanges()
        await sync(model: model, reason: "sign-in")
    }

    func signOut(model: TVModel) async {
        observation = nil
        scheduled?.cancel()
        try? await api?.removeDevice(id: deviceID)
        await api?.signOut()
        try? await model.database.cloudForget()
        defaults.removeObject(forKey: Keys.syncState)
        defaults.removeObject(forKey: Keys.lastSync)
        session = nil
        profile = nil
        lastSync = nil
        lastError = nil
        beta = nil
    }

    func refreshProfile() async {
        guard let api, session != nil else { return }
        profile = try? await api.profile()
    }

    // MARK: Sync

    private func loadState() -> CloudSyncState {
        defaults.data(forKey: Keys.syncState).flatMap { try? JSONDecoder().decode(CloudSyncState.self, from: $0) }
            ?? CloudSyncState()
    }

    /// One sync at a time; a request while one runs makes it run once more.
    func sync(model: TVModel, reason: String) async {
        guard isSignedIn, let api else { return }
        if let running {
            runAgain = true
            await running.value
            return
        }
        let task = Task { await runSync(model: model, api: api, reason: reason) }
        running = task
        await task.value
        running = nil
        if runAgain {
            runAgain = false
            await sync(model: model, reason: "again")
        }
    }

    private func runSync(model: TVModel, api: AccountAPI, reason: String) async {
        isSyncing = true
        defer { isSyncing = false }
        let engine = CloudSyncEngine(local: model.database, remote: api)
        do {
            let (state, summary) = try await engine.sync(loadState())
            defaults.set(try? JSONEncoder().encode(state), forKey: Keys.syncState)
            lastSync = Date()
            defaults.set(lastSync, forKey: Keys.lastSync)
            lastError = nil
            beta = .approved
            Self.logger.info("Sync (\(reason, privacy: .public)): pulled \(summary.pulled), pushed \(summary.pushed)")
            try? await api.touchDevice(id: deviceID, appVersion: Bundle.main.shortVersion)
        } catch is CancellationError {
            return
        } catch let error as AccountError where error.betaStatus != nil {
            beta = error.betaStatus
            lastError = nil
        } catch AccountError.signedOut {
            sessionEnded()
        } catch {
            lastError = error.localizedDescription
            Self.logger.error("Sync failed: \(error.localizedDescription, privacy: .public)")
        }
        await model.refreshCounts()
    }
}

private extension Bundle {
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
