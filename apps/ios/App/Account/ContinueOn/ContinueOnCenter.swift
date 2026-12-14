import Foundation
import MangaData
import Observation
import os
import YorinAccount

/// Continue on, the receiving side: what the account's other devices are playing or reading, as cards. Reads the
/// rows when the app comes to the foreground, listens on Realtime while it stays there, and polls every 30 s
/// while the socket is down. Nothing runs in the background. The choice of cards is `ContinueOn.pick`.
@MainActor
@Observable
final class ContinueOnCenter {
    struct Item: Identifiable, Equatable {
        let card: ContinueOnCard
        let deviceName: String

        var id: String {
            card.deviceId
        }
    }

    static let showKey = "continue_on_show"
    static let dismissedKey = "continue_on_dismissed"
    static let pollInterval: Duration = .seconds(30)
    private static let logger = Logger(subsystem: "Tachiyomi", category: "continue-on")

    /// The cards to show, newest first, at most three.
    private(set) var items: [Item] = []
    /// Bumped whenever the rows change, so title pages look at their hint again.
    private(set) var revision = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var records: [String: NowPlayingRecord] = [:]
    @ObservationIgnored private var names: [String: String] = [:]
    @ObservationIgnored private var realtime: RealtimeClient?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var socketJoined = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var dismissed: Set<ContinueOnDismissal>

    /// "Show what my other devices are playing": on by default, per device. Off stops listening and fetching and
    /// hides the cards and hints; on subscribes and fetches at once.
    var showEnabled: Bool {
        didSet {
            defaults.set(showEnabled, forKey: Self.showKey)
            guard showEnabled != oldValue else { return }
            if showEnabled {
                if let app {
                    appBecameActive(app: app)
                }
            } else {
                reset()
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showEnabled = defaults.object(forKey: Self.showKey) as? Bool ?? true
        dismissed = defaults.data(forKey: Self.dismissedKey)
            .flatMap { try? JSONDecoder().decode(Set<ContinueOnDismissal>.self, from: $0) } ?? []
    }

    // MARK: Lifecycle

    /// The app is in the foreground and the account is signed in: read the rows, listen, and keep the cards fresh.
    func appBecameActive(app: AppModel) {
        self.app = app
        guard ContinueOn.receives(showSetting: showEnabled, signedIn: app.account.isSignedIn, held: app.account.isHeld),
              let api = app.account.api
        else {
            reset()
            return
        }
        if realtime == nil {
            let client = RealtimeClient(api: api)
            realtime = client
            listener = Task { [weak self] in
                await client.start()
                for await event in client.events {
                    guard !Task.isCancelled else { return }
                    await self?.handle(event)
                }
            }
        }
        if ticker == nil {
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.pollInterval)
                    guard !Task.isCancelled, let self else { return }
                    if socketJoined {
                        await recompute()
                    } else {
                        await refresh()
                    }
                }
            }
        }
        Task { await refresh() }
    }

    /// Nothing runs in the background: the socket closes and the timers stop.
    func appEnteredBackground() {
        stopListening()
    }

    /// Signed out, or the account is held back: nothing to show.
    func reset() {
        stopListening()
        records = [:]
        names = [:]
        items = []
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
        ticker?.cancel()
        ticker = nil
        socketJoined = false
        if let realtime {
            Task { await realtime.stop() }
        }
        realtime = nil
    }

    // MARK: Data

    /// Reads every row and the device names once.
    func refresh() async {
        guard showEnabled, let api = app?.account.api, app?.account.isSignedIn == true else { return }
        do {
            let rows = try await api.nowPlaying()
            var fresh: [String: NowPlayingRecord] = [:]
            for row in rows {
                guard let record = row.record(deviceName: "") else { continue }
                if let kept = fresh[record.deviceId], kept.at >= record.at {
                    continue
                }
                fresh[record.deviceId] = record
            }
            records = fresh
            if let devices = try? await api.devices() {
                names = Dictionary(devices.map { ($0.id, $0.name) }) { first, _ in first }
            }
        } catch {
            Self.logger.debug("Reading now playing failed: \(error.localizedDescription, privacy: .public)")
        }
        await recompute()
    }

    private func handle(_ event: RealtimeEvent) async {
        switch event {
        case let .joined(ok):
            socketJoined = ok
            if ok {
                // Anything written between the read and the join.
                await refresh()
            }
        case .disconnected, .channelClosed:
            socketJoined = false
        case let .nowPlayingSet(row):
            guard let record = row.record(deviceName: "") else { return }
            if let kept = records[record.deviceId], kept.at > record.at {
                return
            }
            records[record.deviceId] = record
            if names[record.deviceId] == nil, let devices = try? await app?.account.api?.devices() {
                names = Dictionary(devices.map { ($0.id, $0.name) }) { first, _ in first }
            }
            await recompute()
        case let .nowPlayingClear(deviceId):
            records[deviceId] = nil
            await recompute()
        case .other:
            break
        }
    }

    /// Picks the cards again from what is known, with this device's own progress and the dismissed ones.
    func recompute() async {
        guard showEnabled, let app, app.account.isSignedIn else {
            items = []
            return
        }
        generation += 1
        let mine = generation
        let offset = app.account.clockOffset
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000) + offset
        let thisDevice = app.account.deviceID(app)
        let named = records.values.map { record -> NowPlayingRecord in
            var record = record
            record.deviceName = names[record.deviceId] ?? "another device"
            return record
        }
        var progress: [ContinueOnLocalProgress] = []
        for key in Set(named.filter { $0.deviceId != thisDevice }.map(\.itemKey)) {
            let rows = await (try? app.database.localProgress(itemKey: key)) ?? []
            progress += rows.map {
                ContinueOnLocalProgress(
                    itemKey: key,
                    unitKey: $0.unitKey,
                    position: $0.finished ? .max : $0.position,
                    updatedAt: $0.updatedAt + offset
                )
            }
        }
        guard mine == generation else { return }
        revision += 1
        let cards = ContinueOn.pick(
            named,
            thisDeviceId: thisDevice,
            nowMs: nowMs,
            localProgress: progress,
            dismissed: dismissed
        )
        let next = cards.map { Item(card: $0, deviceName: $0.record.deviceName) }
        if next != items {
            items = next
        }
    }

    // MARK: Dismissing

    /// Hides the card until that device writes something newer.
    func dismiss(_ item: Item) {
        dismissed.insert(ContinueOnDismissal(deviceId: item.card.deviceId, at: item.card.record.at))
        // Keep the newest 50.
        if dismissed.count > 50 {
            dismissed = Set(dismissed.sorted { $0.at > $1.at }.prefix(50))
        }
        defaults.set(try? JSONEncoder().encode(dismissed), forKey: Self.dismissedKey)
        items.removeAll { $0.id == item.id }
    }

    /// The newest record another device wrote for a title (the title page's hint), unless this device has already
    /// continued past it (the same rule as for cards).
    func hintRecord(itemKey: String) async -> NowPlayingRecord? {
        guard showEnabled, let app else { return nil }
        let thisDevice = app.account.deviceID(app)
        guard var record = records.values
            .filter({ $0.itemKey == itemKey && $0.deviceId != thisDevice && $0.state != .finished })
            .max(by: { $0.at < $1.at })
        else { return nil }
        let offset = app.account.clockOffset
        let local = await (try? app.database.localProgress(itemKey: itemKey)) ?? []
        let continuedHere = local.contains {
            $0.unitKey == record.unitKey && $0.updatedAt + offset > record.at
                && ($0.finished || $0.position >= record.position)
        }
        guard !continuedHere else { return nil }
        record.deviceName = names[record.deviceId] ?? "another device"
        return record
    }

    /// "Watching now · Frieren S1 E4" for a device whose record is playing and recent, else nil (Settings › Devices).
    func playingNow(deviceID: String) -> String? {
        guard let record = records[deviceID], record.state == .playing, let app else { return nil }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000) + app.account.clockOffset
        guard nowMs - record.at <= ContinueOn.silentAfterMs else { return nil }
        let unit = record.unitLabel.flatMap { $0.isEmpty ? nil : " \($0)" } ?? ""
        let verb = record.kind == .media ? "Watching now" : "Reading now"
        return "\(verb) · \(record.title ?? "")\(unit)"
    }
}
