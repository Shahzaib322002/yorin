import Foundation
import MangaCore
import MangaData
import Observation
import os
import UserNotifications

/// Keeps each source's recent request outcomes (library updates, browsing, details, pages and
/// the daily health check), so the Source health screen can say which sources are struggling.
/// Saved in the user defaults; the local source is not tracked.
@MainActor
@Observable
final class SourceHealthMonitor {
    static let shared = SourceHealthMonitor(defaults: .standard)

    private enum Keys {
        static let records = "source_health_records"
        static let lastCheck = "source_health_last_check"
        static let turns = "source_health_turns"
        static let enabled = "source_health_checks"
    }

    /// How long one source's check may take.
    static let checkTimeout: TimeInterval = 15

    /// Nil keeps everything in memory (previews and tests).
    @ObservationIgnored private let defaults: UserDefaults?
    private(set) var records: [Int64: SourceHealthRecord]
    /// Sources with library series, as of the last look at the library.
    private(set) var librarySources: Set<Int64> = []
    /// Sources being checked right now.
    private(set) var checking: Set<Int64> = []
    private(set) var lastCheck: Date?
    @ObservationIgnored private var dailyRunning = false

    /// Settings → Library → "Daily source health check". On by default.
    var checksEnabled: Bool {
        didSet { defaults?.set(checksEnabled, forKey: Keys.enabled) }
    }

    private static let logger = Logger(subsystem: "Tachiyomi", category: "source-health")

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        checksEnabled = defaults?.object(forKey: Keys.enabled) as? Bool ?? true
        lastCheck = (defaults?.object(forKey: Keys.lastCheck) as? Double).map(Date.init(timeIntervalSince1970:))
        turns = defaults?.dictionary(forKey: Keys.turns) as? [String: Int] ?? [:]
        let stored = defaults?.data(forKey: Keys.records)
            .flatMap { try? JSONDecoder().decode([String: SourceHealthRecord].self, from: $0) } ?? [:]
        records = Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in Int64(key).map { ($0, value) } })
    }

    /// Whether checks are on, as stored, for scheduling without an instance.
    nonisolated static func storedEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.enabled) as? Bool ?? true
    }

    // MARK: Recording

    func record(_ sourceID: Int64, _ operation: SourceOperation, error: Error? = nil, at date: Date = Date()) {
        guard sourceID != LocalSource.sourceID else { return }
        let outcome: SourceOutcome
        if let error {
            // A cancelled request says nothing about the source.
            guard let kind = SourceErrorKind.classify(error) else { return }
            outcome = SourceOutcome(date: date, operation: operation, error: kind, message: error.localizedDescription)
        } else {
            outcome = SourceOutcome(date: date, operation: operation)
        }
        records[sourceID, default: SourceHealthRecord()].append(outcome)
        save()
    }

    /// Runs a source request and records how it went.
    func recording<T>(
        _ sourceID: Int64,
        _ operation: SourceOperation,
        _ request: () async throws -> T
    ) async throws -> T {
        do {
            let result = try await request()
            record(sourceID, operation)
            return result
        } catch {
            record(sourceID, operation, error: error)
            throw error
        }
    }

    func status(_ sourceID: Int64, now: Date = Date()) -> SourceHealthStatus {
        SourceHealthLogic.status(of: records[sourceID], now: now)
    }

    /// Library sources that need attention: the Browse badge.
    var problemCount: Int {
        librarySources.count { status($0).isProblem }
    }

    func snapshot() -> [Int64: SourceHealthStatus] {
        Dictionary(uniqueKeysWithValues: records.keys.map { ($0, status($0)) })
    }

    private func save() {
        let stored = Dictionary(uniqueKeysWithValues: records.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(stored) {
            defaults?.set(data, forKey: Keys.records)
        }
    }

    /// Re-reads which sources the library uses.
    func refreshLibrarySources(app: AppModel) async {
        let library = await (try? app.database.library()) ?? []
        librarySources = Set(library.map(\.manga.source)).subtracting([LocalSource.sourceID])
    }

    // MARK: Daily check

    /// The daily check, when it is on, a day has passed and the network allows updates
    /// (the library's Wi-Fi-only setting applies). Called from the background refresh task and
    /// when the app comes to the foreground.
    func runDailyCheckIfDue(app: AppModel, preferences: AppPreferences, now: Date = Date()) async {
        // The unit tests' host app must not reach real sites.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, !dailyRunning,
              SourceHealthSchedule.isDue(
                  enabled: checksEnabled,
                  lastRun: lastCheck,
                  now: now
              )
        else { return }
        dailyRunning = true
        defer { dailyRunning = false }
        guard await LibraryUpdater.networkAllowsAutomaticUpdate(onlyOnWiFi: preferences.libraryUpdateOnlyOnWiFi)
        else { return }
        lastCheck = now
        defaults?.set(now.timeIntervalSince1970, forKey: Keys.lastCheck)
        await check(app: app)
    }

    /// Checks every source with library series (or just `sourceID`): one series each, taking
    /// turns, its chapter list fetched with a timeout. Alerts about sources that got worse.
    func check(app: AppModel, sourceID: Int64? = nil) async {
        let library = await (try? app.database.library()) ?? []
        librarySources = Set(library.map(\.manga.source)).subtracting([LocalSource.sourceID])
        let bySource = Dictionary(grouping: library, by: \.manga.source)
            .filter { $0.key != LocalSource.sourceID && (sourceID == nil || $0.key == sourceID) }
        let before = snapshot()
        await withTaskGroup(of: Void.self) { group in
            for (id, items) in bySource {
                guard let source = app.catalog(id: id), !checking.contains(id) else { continue }
                group.addTask { await self.check(source, items: items, app: app) }
            }
        }
        await alertChanges(since: before, app: app, library: library)
    }

    private func check(_ source: any Source, items: [LibraryManga], app: AppModel) async {
        let turn = turns[String(source.id)] ?? 0
        turns[String(source.id)] = turn + 1
        guard let item = SourceHealthSchedule.series(items, turn: turn, id: \.id) else { return }
        checking.insert(source.id)
        defer { checking.remove(source.id) }
        do {
            let stored = try await app.database.chapters(mangaID: item.id)
            let manga = item.manga.sManga
            let chapters = stored.map(\.sChapter)
            _ = try await Self.withTimeout(Self.checkTimeout) {
                try await source.mangaUpdate(manga, chapters: chapters, fetchDetails: false, fetchChapters: true)
            }
            record(source.id, .healthCheck)
        } catch {
            Self.logger.info("Health check of \(source.name, privacy: .public) failed: \(error, privacy: .public)")
            record(source.id, .healthCheck, error: error)
        }
    }

    /// How many checks each source has had, so its series take turns.
    @ObservationIgnored private var turns: [String: Int] {
        didSet { defaults?.set(turns, forKey: Keys.turns) }
    }

    /// Runs `operation`, giving up after `seconds` even if it ignores cancellation (a source's
    /// script may).
    nonisolated static func withTimeout<T: Sendable>(
        _ seconds: TimeInterval,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let finished = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Result<T, Error>) -> Void = { result in
                guard finished.withLock({ done in
                    defer { done = true }
                    return !done
                }) else { return }
                continuation.resume(with: result)
            }
            let work = Task {
                do {
                    try await finish(.success(operation()))
                } catch {
                    finish(.failure(error))
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                work.cancel()
                finish(.failure(SourceHealthTimeout()))
            }
        }
    }

    // MARK: Alerts

    /// Posts a notification for each library source that newly needs attention since `before`.
    func alertChanges(since before: [Int64: SourceHealthStatus], app: AppModel, library: [LibraryManga]? = nil) async {
        var library = library ?? []
        if library.isEmpty {
            library = await (try? app.database.library()) ?? []
        }
        let counts = Dictionary(grouping: library, by: \.manga.source).mapValues(\.count)
        for (sourceID, series) in counts where sourceID != LocalSource.sourceID {
            let new = status(sourceID)
            guard SourceHealthLogic.shouldAlert(from: before[sourceID] ?? .unknown, to: new) else { continue }
            let text = await SourceHealthLogic.alertText(
                sourceName: app.sourceName(id: sourceID),
                status: new,
                series: series
            )
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.threadIdentifier = "source-health"
            content.userInfo = [AppLink.userInfoKey: AppLink.sourceHealth.rawValue]
            let request = UNNotificationRequest(identifier: "source-health-\(sourceID)", content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}
