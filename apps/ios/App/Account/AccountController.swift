import Foundation
import MangaData
import Observation
import os
import UIKit
import YorinAccount

/// The optional Yorin account (both builds, behind Settings › Yorin account (beta)): the session, the profile and
/// devices, cloud sync of the library (on launch, on coming back, 10 s after a change, and "Sync now"), friends,
/// recommendations and the feed. The contract is `contracts/fixtures/sync/README.md`; the client is the
/// `YorinAccount` module.
@MainActor
@Observable
final class AccountController {
    private static let logger = Logger(subsystem: "Tachiyomi", category: "account")

    enum Keys {
        static let enabled = "yorin_account_beta"
        static let syncState = "yorin_account_sync_state"
        static let lastSync = "yorin_account_last_sync"
        static let posted = "yorin_account_posted_activity"
    }

    /// Seconds between a change and the sync it triggers.
    static let debounce: Duration = .seconds(10)

    @ObservationIgnored private let defaults: UserDefaults
    /// Nil when this build has no project configured (Config/Account.xcconfig).
    @ObservationIgnored let api: AccountAPI?

    /// The beta switch. Off hides everything and stops syncing; signing out is separate.
    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Keys.enabled)
            if !enabled {
                stopObserving()
            }
        }
    }

    private(set) var session: AccountSession?
    private(set) var profile: AccountProfile?
    private(set) var devices: [AccountDevice] = []
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var lastSummary: CloudSyncSummary?
    private(set) var lastError: String?
    /// The closed beta as the last sync found it; nil before the first one.
    private(set) var beta: BetaStatus?
    private(set) var counts: CloudLocalCounts?
    private(set) var friends: [AccountFriend] = []
    private(set) var inbox: [AccountRecommendation] = []
    private(set) var feed: [AccountActivity] = []
    /// A `yorin://login?code=` link opened while signed in: Settings shows the approval for it.
    var pendingApprovalCode: String?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var observation: AnyObject?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var lastSocialRefresh: Date?

    init(defaults: UserDefaults = .standard, config: AccountConfig? = AccountConfig.fromBundle()) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Keys.enabled)
        api = config.map { AccountAPI(config: $0, store: KeychainTokenStore()) }
        lastSync = defaults.object(forKey: Keys.lastSync) as? Date
    }

    var isAvailable: Bool {
        api != nil
    }

    /// Waitlisted or refused: no syncing on changes and no friends; Settings shows the waitlist instead.
    var isHeld: Bool {
        beta == .waitlist || beta == .blocked
    }

    #if DEBUG
        /// A signed-in account without the network, for the simulator's debug seeds (`SetupDebugSeed`).
        func debugSignIn() {
            enabled = true
            session = AccountSession(
                accessToken: "debug", refreshToken: "debug", expiresAt: .distantFuture, userID: "debug",
                email: "you@example.org"
            )
            beta = .approved
            debugOffline = true
        }

        /// The debug seed's fake account never syncs (its token would be refused and sign it out).
        @ObservationIgnored var debugOffline = false
    #endif

    var isSignedIn: Bool {
        enabled && session != nil
    }

    var displayName: String {
        let name = profile?.displayName ?? ""
        return name.isEmpty ? session?.providerName ?? session?.email ?? "Yorin account" : name
    }

    var avatarURL: URL? {
        (profile?.avatarURL ?? session?.providerAvatar).flatMap(URL.init(string:))
    }

    var friendRequests: [AccountFriend] {
        friends.filter { !$0.isFriend }
    }

    var acceptedFriends: [AccountFriend] {
        friends.filter(\.isFriend)
    }

    var unseenRecommendations: Int {
        let dismissed = DismissedRecommendations.load()
        return inbox.filter { !$0.seen && !dismissed.contains($0.id) }.count
    }

    var incomingRequests: Int {
        friends.filter { !$0.isFriend && $0.incoming }.count
    }

    /// Unseen recommendations plus incoming friend requests: the Settings tab's and Friends row's badge.
    var badgeCount: Int {
        isSignedIn ? unseenRecommendations + incomingRequests : 0
    }

    /// Unseen recommendations for one library: manga in Manga (every kind while the media modes are off, so nothing
    /// is out of sight), anime in Anime, movies and shows in Movies & TV. Newest first.
    func unseenInbox(for mode: MediaMode, mediaEnabled: Bool) -> [AccountRecommendation] {
        guard isSignedIn else { return [] }
        let dismissed = DismissedRecommendations.load()
        return inbox.filter { recommendation in
            guard !recommendation.seen, !dismissed.contains(recommendation.id) else { return false }
            let manga = recommendation.kind == "manga" || recommendation.item.isManga
            switch mode {
            case .manga: return manga || !mediaEnabled
            case .anime: return !manga && recommendation.kind == "anime"
            case .moviesTV: return recommendation.kind == "movie" || recommendation.kind == "tv"
            case .novels: return false
            }
        }
        .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    /// A friend's name (or mine) for a user id.
    func name(of userID: String) -> String {
        if userID == session?.userID {
            return "You"
        }
        return friends.first { $0.userID == userID }?.displayName ?? "A friend"
    }

    // MARK: Lifecycle

    /// Launch: picks up a saved session and syncs.
    func start(app: AppModel) async {
        self.app = app
        guard let api else { return }
        await api.setSignedOutHandler { [weak self] in
            Task { @MainActor in self?.sessionEnded() }
        }
        session = await api.session
        guard isSignedIn else { return }
        app.continueOn.appBecameActive(app: app)
        observeChanges()
        await sync(app: app, reason: "launch")
        await refreshSocial()
        pollSocial()
    }

    /// Back in the foreground: a sync when the last one is older than 30 s, and friends' counts when they are older
    /// than 15 s.
    func appBecameActive(app: AppModel) {
        guard isSignedIn else { return }
        let syncDue = Date().timeIntervalSince(lastSync ?? .distantPast) > 30
        let socialDue = Date().timeIntervalSince(lastSocialRefresh ?? .distantPast) > 15
        guard syncDue || socialDue else { return }
        Task {
            if syncDue {
                await sync(app: app, reason: "foreground")
            }
            await refreshSocial()
        }
    }

    /// New recommendations and friend requests every 2 minutes while the app is in use (no Realtime channel yet).
    private func pollSocial() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                guard let self, !Task.isCancelled else { return }
                guard isSignedIn else { continue }
                if UIApplication.shared.applicationState == .active {
                    await refreshSocial()
                }
            }
        }
    }

    private func observeChanges() {
        guard observation == nil, let app else { return }
        observation = app.database.observeCloudChanges { [weak self] in
            Task { @MainActor in self?.changed() }
        }
    }

    private func stopObserving() {
        observation = nil
        scheduled?.cancel()
        scheduled = nil
    }

    /// A tracked change: sync 10 s after the last one.
    private func changed() {
        guard isSignedIn, !isSyncing, !isHeld, let app else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            await self?.sync(app: app, reason: "change")
        }
    }

    private func sessionEnded() {
        app?.continueOn.reset()
        session = nil
        profile = nil
        stopObserving()
        lastError = "You were signed out. Sign in again to keep syncing."
    }

    // MARK: Sign in and out

    /// Google or Discord through `ASWebAuthenticationSession`; `authenticate` opens the page and returns the
    /// `yorin://auth-callback` URL.
    func signIn(
        provider: AccountProvider,
        app: AppModel,
        authenticate: (URL) async throws -> URL
    ) async throws {
        guard let api else { return }
        let pkce = PKCE.random()
        let callback = try await authenticate(api.authorizeURL(provider: provider, pkce: pkce))
        session = try await api.completeSignIn(callback: callback, pkce: pkce)
        await didSignIn(app: app)
    }

    /// The QR sign-in finished on this device.
    func completeDeviceSignIn(tokenHash: String, app: AppModel) async throws {
        guard let api else { return }
        session = try await api.verifyMagicLink(tokenHash: tokenHash)
        await didSignIn(app: app)
    }

    private func didSignIn(app: AppModel) async {
        self.app = app
        lastError = nil
        beta = nil
        // A new account starts from scratch: everything here is pushed (merged, never replaced), then pulled.
        saveState(CloudSyncState())
        try? await app.database.cloudForget()
        await app.setup.forget()
        await registerDevice(app: app)
        await refreshProfile()
        app.continueOn.appBecameActive(app: app)
        observeChanges()
        await sync(app: app, reason: "sign-in")
        await refreshSocial()
        pollSocial()
    }

    private func registerDevice(app: AppModel) async {
        do {
            try await api?.registerDevice(
                id: deviceID(app),
                name: deviceName(app),
                platform: .ios,
                appVersion: Bundle.main.shortVersion
            )
        } catch {
            Self.logger.error("Device registration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Server clock minus this device's clock, as the last sync found it (0 before the first).
    var clockOffset: Int64 {
        loadState().offset
    }

    func deviceID(_ app: AppModel) -> String {
        app.sync.installID.lowercased()
    }

    private func deviceName(_ app: AppModel) -> String {
        let name = app.sync.deviceName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? UIDevice.current.name : name
    }

    /// Signs out; the library stays on this device and this device leaves the account's list.
    func signOut(app: AppModel) async {
        stopObserving()
        // Removing the device also deletes its now-playing row.
        app.continueOn.reset()
        try? await api?.removeDevice(id: deviceID(app))
        await api?.signOut()
        await forgetLocally(app: app)
    }

    /// Deletes the account and all its data on the server. The library stays here.
    func deleteAccount(app: AppModel) async throws {
        try await api?.deleteAccount()
        stopObserving()
        app.continueOn.reset()
        await forgetLocally(app: app)
    }

    /// Everything the account holds, as a JSON file to share or save.
    func exportData() async throws -> URL {
        guard let api else { throw AccountError.signedOut }
        let data = try await api.exportAccount()
        let date = Date().formatted(.iso8601.year().month().day())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Yorin account \(date).json")
        try data.write(to: file, options: .atomic)
        return file
    }

    private func forgetLocally(app: AppModel) async {
        try? await app.database.cloudForget()
        await app.setup.forget()
        defaults.removeObject(forKey: Keys.syncState)
        defaults.removeObject(forKey: Keys.lastSync)
        defaults.removeObject(forKey: Keys.posted)
        session = nil
        profile = nil
        devices = []
        friends = []
        inbox = []
        feed = []
        lastSync = nil
        lastSummary = nil
        lastError = nil
        beta = nil
    }

    // MARK: Profile and devices

    func refreshProfile() async {
        guard let api, session != nil else { return }
        do {
            profile = try await api.profile()
            devices = try await api.devices()
        } catch {
            report(error)
        }
    }

    func rename(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != profile?.displayName else { return }
        do {
            try await api?.updateProfile(displayName: trimmed)
            profile?.displayName = String(trimmed.prefix(40))
        } catch {
            report(error)
        }
    }

    func setShareActivity(_ on: Bool) async {
        let previous = profile?.shareActivity
        profile?.shareActivity = on
        do {
            try await api?.updateProfile(shareActivity: on)
        } catch {
            profile?.shareActivity = previous ?? false
            report(error)
        }
    }

    func removeDevice(_ device: AccountDevice) async {
        do {
            try await api?.removeDevice(id: device.id)
            devices.removeAll { $0.id == device.id }
        } catch {
            report(error)
        }
    }

    private func report(_ error: any Error) {
        if case AccountError.signedOut = error {
            sessionEnded()
            return
        }
        lastError = error.localizedDescription
        Self.logger.error("Account: \(error.localizedDescription, privacy: .public)")
    }

    // MARK: Sync

    private func loadState() -> CloudSyncState {
        defaults.data(forKey: Keys.syncState).flatMap { try? JSONDecoder().decode(CloudSyncState.self, from: $0) }
            ?? CloudSyncState()
    }

    private func saveState(_ state: CloudSyncState) {
        defaults.set(try? JSONEncoder().encode(state), forKey: Keys.syncState)
    }

    /// Settings › Sync now.
    func syncNow(app: AppModel) async {
        await sync(app: app, reason: "manual")
    }

    /// One sync at a time; a request while one runs makes it run once more.
    func sync(app: AppModel, reason: String) async {
        guard isSignedIn, let api else { return }
        #if DEBUG
            if debugOffline {
                return
            }
        #endif
        if let running {
            runAgain = true
            await running.value
            return
        }
        let task = Task { await runSync(app: app, api: api, reason: reason) }
        running = task
        await task.value
        running = nil
        if runAgain {
            runAgain = false
            await sync(app: app, reason: "again")
        }
    }

    private func runSync(app: AppModel, api: AccountAPI, reason: String) async {
        isSyncing = true
        defer { isSyncing = false }
        let engine = CloudSyncEngine(local: app.database, remote: api, setup: app.setup.hooks(app: app))
        let start = loadState()
        do {
            let (state, summary) = try await engine.sync(start)
            saveState(state)
            lastSummary = summary
            lastSync = Date()
            defaults.set(lastSync, forKey: Keys.lastSync)
            lastError = nil
            beta = .approved
            Self.logger.info(
                "Sync (\(reason, privacy: .public)): pulled \(summary.pulled), pushed \(summary.pushed)"
            )
            await app.setup.synced(summary.setup, app: app)
            try? await api.touchDevice(id: deviceID(app), appVersion: Bundle.main.shortVersion)
            if start.pushedUntil != nil {
                await postAdded(summary.pushedLibrary)
            }
        } catch is CancellationError {
            return
        } catch let error as AccountError where error.betaStatus != nil {
            // The waitlist isn't a sync failure: Settings shows it with the invite-code field.
            beta = error.betaStatus
            lastError = nil
        } catch {
            report(error)
        }
        counts = try? await app.database.cloudCounts()
    }

    func refreshCounts(app: AppModel) async {
        counts = try? await app.database.cloudCounts()
    }

    /// The feed: titles added to the library since the last sync, while sharing is on. The first sync never posts,
    /// so signing in doesn't announce the whole library.
    private func postAdded(_ rows: [CloudRow]) async {
        guard profile?.shareActivity == true, let api else { return }
        var posted = Set(defaults.stringArray(forKey: Keys.posted) ?? [])
        let dayAgo = Date().addingTimeInterval(-86400).millis
        let fresh = rows.filter { row in
            guard row.data["favorite"]?.bool == true, !posted.contains(row.itemKey),
                  let added = row.data["added_at"]?.string.flatMap(CloudTime.parse) else { return false }
            return added > dayAgo
        }
        for row in fresh.prefix(5) {
            do {
                try await api.postActivity(kind: "added", item: SharedTitle(libraryRow: row))
                posted.insert(row.itemKey)
            } catch {
                break
            }
        }
        defaults.set(Array(posted.suffix(500)), forKey: Keys.posted)
    }

    // MARK: Friends, recommendations, feed

    /// Redeems a closed-beta invite code; once approved, syncs and loads friends at once.
    func redeemInvite(code: String, app: AppModel) async throws -> InviteResult {
        guard let api else { throw AccountError.signedOut }
        let result = try await api.redeemInvite(code: code)
        switch result {
        case .approved:
            beta = .approved
            await sync(app: app, reason: "invite")
            await refreshSocial()
        case .blocked:
            beta = .blocked
        default:
            break
        }
        return result
    }

    func refreshSocial() async {
        guard let api, isSignedIn, !isHeld else { return }
        async let friends = api.friendList()
        async let inbox = api.inbox()
        async let feed = api.feed()
        do {
            self.friends = try await friends
            self.inbox = try await inbox
            self.feed = try await feed
            lastSocialRefresh = Date()
        } catch {
            report(error)
        }
    }

    func addFriend(code: String) async throws -> FriendRequestResult {
        guard let api else { throw AccountError.signedOut }
        let result = try await api.requestFriend(code: code)
        await refreshSocial()
        return result
    }

    func accept(_ friend: AccountFriend) async {
        do {
            try await api?.acceptFriend(friend.userID)
            await refreshSocial()
        } catch {
            report(error)
        }
    }

    func remove(_ friend: AccountFriend) async {
        do {
            try await api?.removeFriend(friend.userID)
            friends.removeAll { $0.userID == friend.userID }
        } catch {
            report(error)
        }
    }

    func recommend(_ title: SharedTitle, kind: String, to friends: [AccountFriend], note: String) async throws {
        guard let api else { throw AccountError.signedOut }
        for friend in friends {
            try await api.recommend(to: friend.userID, kind: kind, item: title, note: note)
        }
    }

    func markSeen(_ recommendation: AccountRecommendation) async {
        guard !recommendation.seen, let index = inbox.firstIndex(where: { $0.id == recommendation.id }) else { return }
        inbox[index].seen = true
        try? await api?.markSeen(recommendation.id)
    }

    /// The library's From friends row dismissed: everything it showed counts as seen (still listed under Friends ›
    /// For you).
    func markSeen(_ recommendations: [AccountRecommendation]) async {
        for recommendation in recommendations {
            await markSeen(recommendation)
        }
    }

    // MARK: QR sign-in

    func approve(code: String) async throws -> DeviceLoginApproval {
        guard let api else { throw AccountError.signedOut }
        let approval = try await api.approveDeviceLogin(code: code)
        Task { await refreshProfile() }
        return approval
    }

    func startDeviceLogin() async throws -> DeviceLoginStart {
        guard let api else { throw AccountError.signedOut }
        return try await api.startDeviceLogin(deviceName: UIDevice.current.name, platform: .ios)
    }

    func pollDeviceLogin(code: String) async throws -> DeviceLoginPoll {
        guard let api else { throw AccountError.signedOut }
        return try await api.pollDeviceLogin(code: code)
    }

    /// `yorin://login?code=…` opened from outside (a QR scanned with the Camera app).
    func handle(url: URL) -> Bool {
        guard let code = DeviceLoginStart.code(from: url.absoluteString) else { return false }
        pendingApprovalCode = code
        return true
    }
}

extension SharedTitle {
    /// The title a library row describes.
    init(libraryRow row: CloudRow) {
        var ids: [String: String] = [:]
        for (key, value) in row.data["external_ids"]?.object ?? [:] {
            if let text = value.string {
                ids[key] = text
            }
        }
        let parsed = CloudKeys.parseItem(row.itemKey)
        self.init(
            title: row.data["title"]?.string ?? "",
            cover: row.data["cover"]?.string,
            itemKey: row.itemKey,
            externalIDs: ids,
            sourceID: parsed?.source,
            url: parsed?.url
        )
    }
}
