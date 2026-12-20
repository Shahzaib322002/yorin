import Foundation
import MangaCore
import Observation
import UIKit

/// Discord Rich Presence (`docs/discord-presence.md`): the settings, the linked Discord account and the one place that
/// decides when the profile changes. The Continue on hooks (`NowPlayingVideoHooks`, `ReaderModel.shareNowPlaying`)
/// hand over what is playing or being read; `DiscordPresence.activity` (MangaCore, the fixture-tested rules) says what
/// to show; this sends it, never needing a Yorin account.
///
/// Updates go out only on change (play, pause, seek, unit change, a page debounced 15 s), newest wins, at most one per
/// 4 s (Discord allows 5 per 20 s; the SDK's `RetryAfter` is obeyed). No heartbeat: the timestamps run the clock.
/// Closing the player or reader clears it; so does 10 minutes of pause. Off by default, per device.
@MainActor
@Observable
final class DiscordPresenceCenter {
    /// Whether this build links the Discord Social SDK (`YORIN_DISCORD`, scripts/discord-sdk.sh).
    nonisolated static let isAvailable: Bool = {
        #if YORIN_DISCORD
            true
        #else
            false
        #endif
    }()

    static let minimumSpacing: Duration = .seconds(4)
    static let readingDebounce: Duration = .seconds(15)
    static let pauseLimit: Duration = .seconds(600)

    enum Link: Equatable {
        /// This build does not link the SDK.
        case unavailable
        case signedOut
        /// The browser sheet or the token exchange is running.
        case connecting
        case linked(name: String?)
        case failed(String)
    }

    // MARK: Settings (per device, off by default)

    var enabled: Bool {
        didSet { changed(\.enabled, enabled, oldValue, "enabled") }
    }

    var showTitles: Bool {
        didSet { changed(\.showTitles, showTitles, oldValue, "show_titles") }
    }

    var showCovers: Bool {
        didSet { changed(\.showCovers, showCovers, oldValue, "show_covers") }
    }

    var anilistButton: Bool {
        didSet { changed(\.anilistButton, anilistButton, oldValue, "anilist_button") }
    }

    var hideAdult: Bool {
        didSet { changed(\.hideAdult, hideAdult, oldValue, "hide_adult") }
    }

    var shareVideo: Bool {
        didSet { changed(\.shareVideo, shareVideo, oldValue, "share_video") }
    }

    var shareManga: Bool {
        didSet { changed(\.shareManga, shareManga, oldValue, "share_manga") }
    }

    var shareBooks: Bool {
        didSet { changed(\.shareBooks, shareBooks, oldValue, "share_books") }
    }

    private(set) var link: Link

    var rules: DiscordPresence.Settings {
        var rules = DiscordPresence.Settings()
        rules.enabled = enabled && Self.isAvailable && isLinked
        rules.showTitles = showTitles
        rules.showCovers = showCovers
        rules.anilistButton = anilistButton
        rules.hideAdult = hideAdult
        rules.shareVideo = shareVideo
        rules.shareManga = shareManga
        rules.shareBooks = shareBooks
        return rules
    }

    var isLinked: Bool {
        if case .linked = link {
            true
        } else {
            false
        }
    }

    // MARK: State

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var sink: (any DiscordSink)?
    @ObservationIgnored private var connected = false
    @ObservationIgnored private var connecting: Task<Bool, Never>?
    @ObservationIgnored private var pump: Task<Void, Never>?
    /// The newest event; nil means nothing should show.
    @ObservationIgnored private var current: DiscordPresence.Event?
    @ObservationIgnored private var lastSent: DiscordPresence.Activity?
    @ObservationIgnored private var nextAllowed = ContinuousClock.now
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var flushAt: ContinuousClock.Instant?
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var coverCache: [String: AniListCover?] = [:]
    @ObservationIgnored private var lookingUp: Set<String> = []
    /// The app is in the background: reading and paused video leave the profile (the SDK's socket does not run there).
    @ObservationIgnored private var inBackground = false
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private static let tokensKey = "discord.presence.tokens"
    private static let nameKey = "discord_presence_name"

    init(defaults: UserDefaults = .standard, sink: (any DiscordSink)? = nil) {
        self.defaults = defaults
        self.sink = sink
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: "discord_presence_" + key) as? Bool ?? fallback
        }
        enabled = flag("enabled", false)
        showTitles = flag("show_titles", true)
        showCovers = flag("show_covers", true)
        anilistButton = flag("anilist_button", true)
        hideAdult = flag("hide_adult", true)
        shareVideo = flag("share_video", true)
        shareManga = flag("share_manga", true)
        shareBooks = flag("share_books", true)
        if !Self.isAvailable, sink == nil {
            link = .unavailable
        } else if Self.tokens() != nil {
            link = .linked(name: defaults.string(forKey: Self.nameKey))
        } else {
            link = .signedOut
        }
    }

    private func changed(_ path: KeyPath<DiscordPresenceCenter, Bool>, _ value: Bool, _ old: Bool, _ key: String) {
        guard value != old else { return }
        defaults.set(value, forKey: "discord_presence_" + key)
        if path == \.enabled, !value {
            current = nil
            schedule(after: .zero)
            disconnectSDK()
        } else {
            schedule(after: .zero)
        }
    }

    // MARK: Account

    /// The browser sheet (the SDK's own, OAuth2 with PKCE as a public client), then the connection.
    func connectAccount() async {
        guard Self.isAvailable || sink != nil, link != .connecting else { return }
        link = .connecting
        let sink = ensureSink()
        startPump()
        let result = await sink.authorize()
        switch result {
        case .cancelled:
            link = .signedOut
            stopPumpIfIdle()
        case let .failed(message):
            link = .failed(message)
            stopPumpIfIdle()
        case let .tokens(tokens):
            Self.save(tokens)
            let name = await connect(tokens: tokens)
            if connected {
                defaults.set(name, forKey: Self.nameKey)
                link = .linked(name: name)
                schedule(after: .zero)
            } else {
                link = .failed("Discord did not connect.")
                Self.save(nil)
                stopPumpIfIdle()
            }
        }
    }

    /// Forgets the account on this device and clears the profile.
    func disconnectAccount() {
        sink?.clear()
        disconnectSDK()
        Self.save(nil)
        defaults.removeObject(forKey: Self.nameKey)
        link = Self.isAvailable || sink != nil ? .signedOut : .unavailable
        lastSent = nil
    }

    // MARK: Events (from the Continue on hooks)

    /// Something is playing or being read. `debounced`: a page turn within a chapter already shown (15 s).
    func update(_ event: DiscordPresence.Event, debounced: Bool = false) {
        guard !event.incognito, !event.friends else { return }
        pauseTask?.cancel()
        pauseTask = nil
        current = event
        lookUpCover(for: event)
        schedule(after: debounced && lastSent != nil ? Self.readingDebounce : .zero)
    }

    /// The player or reader closed.
    func stop() {
        pauseTask?.cancel()
        pauseTask = nil
        current = nil
        schedule(after: .zero)
    }

    func sceneChanged(background: Bool) {
        guard background != inBackground else { return }
        inBackground = background
        if background, lastSent != nil {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "discord-presence") { [weak self] in
                Task { @MainActor in self?.endBackgroundTask() }
            }
        }
        schedule(after: .zero)
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: Sending

    private func activity(for event: DiscordPresence.Event?) -> DiscordPresence.Activity? {
        guard let event else { return nil }
        if inBackground {
            let playing = event.playback == .playing && (event.kind == .episode || event.kind == .movie)
            if !playing {
                return nil
            }
        }
        return DiscordPresence.activity(event, rules, now: Int64(Date().timeIntervalSince1970 * 1000))
    }

    private func schedule(after delay: Duration) {
        let at = ContinuousClock.now.advanced(by: delay)
        if flushTask != nil, let flushAt, flushAt <= at {
            return
        }
        flushTask?.cancel()
        flushAt = at
        flushTask = Task { [weak self] in
            try? await Task.sleep(until: at)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    private func flush() async {
        flushTask = nil
        flushAt = nil
        // At most one update per 4 s: wait for the slot, newest event wins.
        let wait = nextAllowed - .now
        if wait > .zero {
            schedule(after: wait)
            return
        }
        let wanted = activity(for: current)
        if wanted == lastSent {
            endBackgroundTaskIfIdle()
            return
        }
        guard let wanted else {
            if lastSent != nil {
                sink?.clear()
                nextAllowed = .now.advanced(by: Self.minimumSpacing)
                lastSent = nil
            }
            stopPumpIfIdle()
            endBackgroundTaskIfIdle()
            return
        }
        guard rules.enabled, await ensureConnected(), let sink else { return }
        nextAllowed = .now.advanced(by: Self.minimumSpacing)
        switch await sink.send(wanted) {
        case .sent:
            lastSent = wanted
            if let event = current, event.playback == .paused, event.kind == .episode || event.kind == .movie {
                startPauseTimer()
            }
        case let .retry(seconds):
            nextAllowed = .now.advanced(by: .seconds(seconds))
            schedule(after: .seconds(seconds))
        }
    }

    private func endBackgroundTaskIfIdle() {
        if inBackground, lastSent == nil {
            endBackgroundTask()
        }
    }

    /// Paused for ten minutes: the profile is cleared (the next play brings it back).
    private func startPauseTimer() {
        pauseTask?.cancel()
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: Self.pauseLimit)
            guard !Task.isCancelled, let self else { return }
            current = nil
            schedule(after: .zero)
        }
    }

    // MARK: Covers

    private func lookUpCover(for event: DiscordPresence.Event) {
        var event = event
        let keys = AniListCoverResolver.keys(kind: event.kind, title: event.title, anilistID: event.anilistId)
        // An answer already known is used at once; otherwise the logo goes out first.
        if let hit = coverCache[keys.id ?? ""] ?? coverCache[keys.title], let cover = hit {
            apply(cover, to: &event)
            current = event
            return
        }
        let rules = rules
        let wants = rules.enabled && rules.showTitles && rules.showCovers
            && !event.title.trimmingCharacters(in: .whitespaces).isEmpty
            && !(event.cover.map(DiscordPresence.publicCover) ?? false)
            && !(rules.hideAdult && event.adult)
        guard wants, coverCache[keys.title] == nil, lookingUp.insert(keys.title).inserted else { return }
        let (kind, title, anilistID) = (event.kind, event.title, event.anilistId)
        Task { [weak self] in
            let answer = await AniListCoverResolver.shared.resolve(kind: kind, title: title, anilistID: anilistID)
            guard let self else { return }
            lookingUp.remove(keys.title)
            guard let answer else { return }
            coverCache[keys.title] = answer
            if let id = keys.id {
                coverCache[id] = answer
            }
            guard let cover = answer, var now = current, now.kind == kind, now.title == title else { return }
            apply(cover, to: &now)
            current = now
            schedule(after: .zero)
        }
    }

    private func apply(_ cover: AniListCover, to event: inout DiscordPresence.Event) {
        event.resolvedCover = cover.url
        event.adult = event.adult || cover.adult
    }

    // MARK: Connection

    private func ensureSink() -> any DiscordSink {
        if let sink {
            return sink
        }
        #if YORIN_DISCORD
            let made = BridgeSink()
            made.onTokenExpiring = { [weak self] in self?.tokenExpiring() }
            made.onDisconnected = { [weak self] in self?.connected = false }
            sink = made
            return made
        #else
            preconditionFailure("Discord presence is not in this build")
        #endif
    }

    private func ensureConnected() async -> Bool {
        if connected {
            return true
        }
        if let connecting {
            return await connecting.value
        }
        guard let tokens = Self.tokens(), Self.isAvailable || sink != nil else { return false }
        let task = Task { [weak self] () -> Bool in
            guard let self else { return false }
            _ = await connect(tokens: tokens)
            return connected
        }
        connecting = task
        let ok = await task.value
        connecting = nil
        return ok
    }

    /// Refreshes the token when it is close to expiring, hands it to the SDK and connects. Returns the display name.
    private func connect(tokens: DiscordTokens) async -> String? {
        let sink = ensureSink()
        startPump()
        var tokens = tokens
        if tokens.needsRefresh() {
            switch await sink.refresh(tokens.refreshToken) {
            case let .tokens(fresh):
                tokens = fresh
                Self.save(fresh)
            case .cancelled, .failed:
                // A refresh the account refuses means it was unlinked on Discord; a network error keeps it.
                if tokens.expiresAt < .now {
                    disconnectAccount()
                }
                stopPumpIfIdle()
                return nil
            }
        }
        switch await sink.connect(accessToken: tokens.accessToken) {
        case let .success(name):
            connected = true
            return name
        case .failure:
            connected = false
            stopPumpIfIdle()
            return nil
        }
    }

    private func tokenExpiring() {
        guard let tokens = Self.tokens() else { return }
        connected = false
        Task { [weak self] in
            guard let self else { return }
            var refreshed = tokens
            refreshed.expiresAt = .distantPast
            _ = await connect(tokens: refreshed)
        }
    }

    private func disconnectSDK() {
        sink?.disconnect()
        connected = false
        connecting = nil
        stopPumpIfIdle()
    }

    /// `RunCallbacks` on a timer while the SDK is signing in or connected.
    private func startPump() {
        guard pump == nil else { return }
        pump = Task { [weak self] in
            while !Task.isCancelled {
                self?.sink?.pump()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func stopPumpIfIdle() {
        guard !connected, link != .connecting, connecting == nil else { return }
        pump?.cancel()
        pump = nil
    }

    // MARK: Tokens (Keychain)

    private static func tokens() -> DiscordTokens? {
        Keychain.get(tokensKey).flatMap { try? JSONDecoder().decode(DiscordTokens.self, from: Data($0.utf8)) }
    }

    private static func save(_ tokens: DiscordTokens?) {
        let json = tokens.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        Keychain.set(json, for: tokensKey, thisDeviceOnly: true)
    }
}
