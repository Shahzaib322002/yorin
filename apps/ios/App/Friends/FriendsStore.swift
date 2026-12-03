import Foundation
import Observation
import os

/// The Reading Arena's state for the whole app: the player, the Arena, the loaded snapshot,
/// celebrations and read uploads. Networking goes through `FriendsService`, off the main actor.
@MainActor
@Observable
final class FriendsStore {
    static let shared = FriendsStore(service: FriendsStore.liveService())

    enum Phase: Equatable {
        case notConfigured
        case loading
        case needsRegistration
        case ready
        case failed(String)
    }

    /// v1 remembered which league was open; there is only the Arena now.
    static let legacySelectedLeagueKey = "friends_selected_league"
    static let periodKey = "friends_period"

    private(set) var phase: Phase
    private(set) var profile: FriendsProfile?
    private(set) var league: FriendsLeague?
    /// The Arena: players, levels, tiers, rivalry, challenges and quests.
    private(set) var arena: ArenaSnapshot?
    /// The board for the selected period, built from `arena`.
    private(set) var snapshot: LeagueSnapshot?
    private(set) var loading = false
    private(set) var uploading = false
    var errorMessage: String?
    /// Celebrations waiting to be shown, oldest first.
    private(set) var celebrations: [ArenaCelebration] = []
    /// The Arena screen is open, so it shows celebrations rather than the library card.
    var arenaOnScreen = false
    /// The player whose profile the Arena shows (tap on any avatar or name).
    var viewedPlayer: ArenaPlayerRef?

    var period: LeaguePeriod {
        didSet {
            defaults.set(period.rawValue, forKey: Self.periodKey)
            rebuildBoard()
        }
    }

    @ObservationIgnored let service: (any FriendsService)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let uploader: ReadUploader
    @ObservationIgnored private let ledgers: ArenaLedgerStore
    @ObservationIgnored let socialCaches: ArenaSocialCacheStore
    @ObservationIgnored private var started = false
    @ObservationIgnored private var lastLoad = Date.distantPast
    @ObservationIgnored private let now: () -> Date
    private static let logger = Logger(subsystem: "Tachiyomi", category: "friends")

    init(
        service: (any FriendsService)?,
        defaults: UserDefaults = .standard,
        uploader: ReadUploader = .shared,
        ledgers: ArenaLedgerStore = ArenaLedgerStore(),
        socialCaches: ArenaSocialCacheStore = ArenaSocialCacheStore(),
        now: @escaping () -> Date = { Date() }
    ) {
        self.socialCaches = socialCaches
        self.service = service
        self.defaults = defaults
        self.uploader = uploader
        self.ledgers = ledgers
        self.now = now
        phase = service == nil ? .notConfigured : .loading
        defaults.removeObject(forKey: Self.legacySelectedLeagueKey)
        period = defaults.string(forKey: Self.periodKey).flatMap(LeaguePeriod.init(rawValue:)) ?? .today
    }

    /// Supabase when the build has a URL and key; in DEBUG, `-friends-demo` swaps in made-up
    /// data for looking at the screens.
    static func liveService() -> (any FriendsService)? {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-friends-demo") {
                return DemoFriendsService(trio: ProcessInfo.processInfo.arguments.contains("-friends-demo-trio"))
            }
        #endif
        return FriendsConfig.current.map { FriendsClient(config: $0) }
    }

    var isConfigured: Bool {
        service != nil
    }

    /// Registered and in the Arena: the state in which uploads and boards make sense.
    var isPlaying: Bool {
        phase == .ready && profile != nil && league != nil
    }

    // MARK: Player

    /// Finds out who the player is and loads the Arena. Runs once; later calls are free.
    func start() async {
        guard !started, let service else { return }
        started = true
        await reloadPlayer(service)
    }

    private func reloadPlayer(_ service: any FriendsService) async {
        guard let id = await service.userID() else {
            phase = .needsRegistration
            return
        }
        do {
            profile = try await service.profile(id: id)
            guard profile != nil else {
                phase = .needsRegistration
                return
            }
            league = try await Self.pickArena(service.leagues())
            phase = .ready
        } catch FriendsError.sessionExpired {
            phase = .failed(FriendsError.sessionExpired.localizedDescription)
        } catch {
            Self.logger.error("Arena start failed: \(error.localizedDescription, privacy: .public)")
            phase = .failed(error.localizedDescription)
        }
    }

    /// The Arena among the player's leagues (any league, should the id ever change).
    nonisolated static func pickArena(_ leagues: [FriendsLeague]) -> FriendsLeague? {
        leagues.first { $0.id == Arena.leagueID } ?? leagues.first
    }

    /// Tries again after a failed start.
    func retry() async {
        guard let service else { return }
        phase = .loading
        await reloadPlayer(service)
    }

    /// Signs in anonymously (unless already signed in) and saves the profile, which puts the
    /// player in the Arena. Uploads start from now: everyone starts at 0.
    func register(name: String, avatarJPEG: Data?) async -> Bool {
        guard let service, let name = FriendsProfile.validName(name) else { return false }
        do {
            let existing = await service.userID()
            let id = if let existing {
                existing
            } else {
                try await service.signUp()
            }
            let avatar = if let avatarJPEG {
                try await service.uploadAvatar(jpeg: avatarJPEG)
            } else {
                String?.none
            }
            profile = try await service.saveProfile(FriendsProfile(
                id: id,
                displayName: name,
                avatarURL: avatar,
                app: FriendsProfile.appName,
                title: nil
            ))
            if existing == nil {
                await uploader.begin(userID: id, at: now())
            }
            league = try await Self.pickArena(service.leagues())
            phase = .ready
            Haptics.play(.success)
            await loadArena(force: true)
            return true
        } catch {
            errorMessage = error.localizedDescription
            Haptics.play(.failure)
            return false
        }
    }

    /// Saves a new name, title or picture. `avatarJPEG` nil keeps the picture.
    func updateProfile(name: String, title: String?, avatarJPEG: Data?) async -> Bool {
        guard let service, var updated = profile, let name = FriendsProfile.validName(name) else { return false }
        do {
            if let avatarJPEG {
                updated.avatarURL = try await service.uploadAvatar(jpeg: avatarJPEG)
            }
            updated.displayName = name
            updated.title = title
            updated.app = FriendsProfile.appName
            profile = try await service.saveProfile(updated)
            Haptics.play(.success)
            await loadArena(force: true)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Forgets this player on this device; the next open registers a new one.
    func resetPlayer() async {
        guard let service else { return }
        if let id = await service.userID() {
            if let league {
                do {
                    try await service.leave(league: league.id)
                } catch {
                    Self.logger.error("Leaving the Arena failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            await uploader.reset(userID: id)
            ledgers.clear(id)
            socialCaches.clear(id)
        }
        await service.signOut()
        profile = nil
        league = nil
        arena = nil
        snapshot = nil
        celebrations = []
        phase = .needsRegistration
    }

    // MARK: Uploads

    /// Sends new reads, when registered. Runs off the main actor.
    func syncReads(app: AppModel) async {
        guard let service, isPlaying, let id = profile?.id, !uploading else { return }
        uploading = true
        defer { uploading = false }
        let localName = app.localSource.name
        let joined = arena?.player(id)?.joinedAt
        var uploaded = false
        do {
            let result = try await uploader.sync(
                database: app.database,
                service: service,
                userID: id,
                localSourceName: localName,
                start: joined,
                covers: Self.coverLookup(app: app, service: service)
            )
            if let result, result.changed {
                uploaded = true
                Self.logger.info("Uploaded \(result.sent) reads, removed \(result.deleted)")
            }
        } catch {
            Self.logger.error("Read upload failed: \(error.localizedDescription, privacy: .public)")
        }
        // Library stats: right after an upload, else at most every 30 minutes.
        await ArenaProfileExtras.shared.publish(app: app, me: id, force: uploaded)
    }

    /// App foreground and reader close: upload, then refresh the Arena.
    func appBecameActive(app: AppModel) async {
        await start()
        guard isPlaying else { return }
        if arena == nil {
            await loadArena()
        }
        await syncReads(app: app)
        await loadArena(force: true)
        await SuggestionsStore.shared.load(app: app)
    }

    /// Pull to refresh: upload, then reload everything.
    func refresh(app: AppModel) async {
        if phase != .ready {
            await retry()
        }
        await syncReads(app: app)
        await loadArena(force: true)
    }

    // MARK: Loading

    /// Loads the Arena. Skipped when it was loaded in the last two minutes, unless forced.
    func loadArena(force: Bool = false) async {
        guard let service, let league, let me = profile?.id, !loading else { return }
        let now = now()
        guard force || arena == nil || now.timeIntervalSince(lastLoad) > 120 else { return }
        loading = true
        defer { loading = false }
        let ledger = ledgers.load(me)
        do {
            let loader = ArenaLoader(service: service)
            let loaded = try await loader.load(league: league, me: me, now: now, ledger: ledger)
            var inputs = loaded.inputs
            var social = socialCaches.load(me)
            await loader.loadRecapBoards(&inputs, cached: &social.recapBoards)
            let made = ArenaSnapshot.make(inputs)
            var updated = loaded.ledger
            let (found, seen) = ArenaCelebrations.detect(made, seen: updated.seen)
            updated.seen = seen
            ledgers.save(updated, me)
            arena = made
            lastLoad = now
            errorMessage = nil
            rebuildBoard()
            if !found.isEmpty {
                celebrations.append(contentsOf: found)
                Haptics.play(.success)
            }
            await announce(made, social: social, me: me, service: service)
        } catch {
            Self.logger.error("Arena load failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
    }

    /// v6 alerts after a load: friends who passed you, then reactions and comments on your reads.
    /// State is saved before anything is posted, so each event is announced once; with a switch
    /// off the state still moves on.
    private func announce(
        _ made: ArenaSnapshot,
        social: ArenaSocialCache,
        me: String,
        service: any FriendsService
    ) async {
        var social = social
        let (overtakes, state) = ArenaOvertake.detect(OvertakeInput(made), state: social.overtake)
        social.overtake = state
        var messages: [String] = []
        let names = made.players.mapValues(\.name)
        if let remote = service as? any ArenaSocialService {
            if let state = social.alerts, let since = state.cursor {
                do {
                    async let reactions = remote.newReactions(since: since)
                    async let comments = remote.newComments(since: since)
                    let (newReactions, newComments) = try await (reactions, comments)
                    let outcome = SocialAlerts.check(
                        reactions: newReactions,
                        comments: newComments,
                        state: state,
                        names: names
                    )
                    social.alerts = outcome.state
                    messages = outcome.messages
                } catch {
                    Self.logger.error("Arena alerts failed: \(error.localizedDescription, privacy: .public)")
                }
            } else {
                // First check (or the old millisecond cursor): start from now, announce nothing.
                social.alerts = SocialAlertState(cursor: AlertStamp.make(now()))
                social.alertCursor = nil
            }
        }
        socialCaches.save(social, me)
        if ArenaAlertSettings.overtake(defaults), !overtakes.isEmpty {
            await ArenaNotifier.post(OvertakeAlerts.capped(overtakes.map(\.message)), kind: "overtake")
        }
        if ArenaAlertSettings.social(defaults), !messages.isEmpty {
            await ArenaNotifier.post(messages, kind: "social")
        }
    }

    /// Background app refresh: upload, reload the Arena (which checks the alerts).
    func backgroundRefresh(app: AppModel) async {
        await start()
        guard isPlaying else { return }
        await syncReads(app: app)
        await loadArena(force: true)
    }

    /// The selected period's board from the loaded Arena (no request needed).
    private func rebuildBoard() {
        guard let arena else {
            snapshot = nil
            return
        }
        snapshot = LeagueSnapshot.make(arena: arena, period: period)
    }

    /// Opens a player's profile on the Arena screen.
    func showPlayer(_ id: String) {
        guard arena?.player(id) != nil else { return }
        Haptics.play(.selection)
        viewedPlayer = ArenaPlayerRef(id: id)
    }

    /// Done showing a celebration (auto, tap, swipe or leaving the screen); it never comes back.
    func dismissCelebration(_ celebration: ArenaCelebration) {
        celebrations.removeAll { $0.id == celebration.id }
    }

    #if DEBUG
        /// DEBUG: queues a celebration, for screenshots (`-friends-celebrate`).
        func debugCelebrate() {
            celebrations.append(ArenaCelebration(
                kind: .tierUp(.gold),
                emoji: "🛡️",
                title: "Gold tier!",
                message: "You ranked up in Season 1"
            ))
        }
    #endif
}

/// A player to show, for `.sheet(item:)`.
struct ArenaPlayerRef: Identifiable, Equatable {
    let id: String
}
