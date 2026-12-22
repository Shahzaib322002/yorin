import Foundation
import MediaCore
import Observation

/// One provider asked for streams in a `StreamLookup`: an add-on, a plugin, a server.
struct StreamProviderJob: Identifiable {
    /// Stable across lookups (the answer cache key): the add-on's manifest URL, the plugin's key.
    let id: String
    let name: String
    /// A plugin (Nuvio, SkyStream): its streams rank after the add-ons' for autoplay and Best match.
    var isPlugin = false
    /// How long this provider may take; nil = the lookup's own (`StreamLookup.providerTimeout`). A slow CloudStream
    /// extension served by the Yorin engine gets `StreamLookup.engineTimeout`.
    var timeout: Duration?
    let run: @MainActor () async throws -> StremioStreamResult

    init(
        id: String,
        name: String,
        isPlugin: Bool = false,
        timeout: Duration? = nil,
        run: @escaping @MainActor () async throws -> StremioStreamResult
    ) {
        self.id = id
        self.name = name
        self.isPlugin = isPlugin
        self.timeout = timeout
        self.run = run
    }
}

/// Thrown by a job that has nothing to ask with (no IMDb or TMDB id for the title): the lookup leaves its row out
/// instead of showing "Failed".
struct StreamProviderSkipped: Error {
    let reason: String
}

/// Where to watch without waiting for everyone: every provider is asked at once, each answer is shown the moment it
/// comes, a provider that takes longer than its timeout (10 s, 60 s for the Yorin engine's add-ons) is "Timed out"
/// (Retry asks it again), and each provider's answer
/// is remembered for a few minutes so the list opens at once the next time.
@MainActor
@Observable
final class StreamLookup {
    enum State: Equatable {
        case searching
        case answered(StremioStreamResult)
        case failed(String)
        case timedOut
    }

    struct Row: Identifiable {
        let id: String
        let name: String
        var state: State
    }

    /// How long one provider may take.
    static let providerTimeout: Duration = .seconds(10)
    /// How long a provider served by the Yorin engine may take: an all-in-one CloudStream extension checks dozens of
    /// sites and takes about a minute.
    static let engineTimeout: Duration = .seconds(60)
    /// How long an answer is remembered.
    static let answerTTL: TimeInterval = 5 * 60

    private(set) var rows: [Row]
    /// Every answer so far, merged in provider order.
    private(set) var result = StremioStreamResult()

    /// The provider (job id) the title was opened from: its row and its result section are always first in the list.
    /// Display only: `result` (and so Best match) keeps the provider order.
    var originID: String?

    /// The rows as the list shows them: the origin's first, every other row in its order.
    var orderedRows: [Row] {
        Self.pinned(rows, id: originID, key: \.id)
    }

    /// `items` with the one whose `key` is `id` moved to the front; the rest keep their order.
    static func pinned<T>(_ items: [T], id: String?, key: (T) -> String) -> [T] {
        guard let id, let index = items.firstIndex(where: { key($0) == id }), index != 0 else { return items }
        var moved = items
        moved.insert(moved.remove(at: index), at: 0)
        return moved
    }

    /// The plugins' names (their streams' labels), for `PluginStreamOrder`.
    @ObservationIgnored let pluginNames: Set<String>
    @ObservationIgnored private let key: String
    @ObservationIgnored private let jobs: [String: StreamProviderJob]
    @ObservationIgnored private let timeout: Duration
    @ObservationIgnored private var tasks: [String: [Task<Void, Never>]] = [:]
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    /// `key` names what is looked up (the title and episode); answers are remembered under it per provider.
    init(key: String, jobs: [StreamProviderJob], timeout: Duration = StreamLookup.providerTimeout) {
        self.key = key
        self.timeout = timeout
        self.jobs = Dictionary(jobs.map { ($0.id, $0) }) { first, _ in first }
        pluginNames = Set(jobs.filter(\.isPlugin).map(\.name))
        var seen = Set<String>()
        rows = jobs.filter { seen.insert($0.id).inserted }.map { Row(id: $0.id, name: $0.name, state: .searching) }
    }

    deinit {
        for task in tasks.values.joined() {
            task.cancel()
        }
    }

    /// Asks every provider that hasn't answered (remembered answers are used at once). Calling it again does nothing
    /// for providers already asked.
    func start() {
        for row in rows where row.state == .searching && tasks[row.id] == nil {
            if let hit = Self.cached(key, row.id) {
                set(row.id, .answered(hit))
            } else {
                ask(row.id)
            }
        }
        settle()
    }

    /// Asks a provider that failed or timed out again.
    func retry(_ id: String) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].state != .searching else { return }
        rows[index].state = .searching
        ask(id)
    }

    /// Stops what is still running (they show as timed out).
    func cancel() {
        for (id, running) in tasks {
            running.forEach { $0.cancel() }
            set(id, .timedOut)
        }
        tasks = [:]
        settle()
    }

    var isFinished: Bool {
        !rows.contains { $0.state == .searching }
    }

    /// Names of the providers still searching, in order.
    var pending: [String] {
        rows.filter { $0.state == .searching }.map(\.name)
    }

    /// "Still searching: A, B and 3 more"; nil when everyone answered.
    var pendingLine: String? {
        let names = pending
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? "Still searching: \(shown) and \(names.count - 3) more" : "Still searching: \(shown)"
    }

    /// Whether a provider answered with a partial list (the engine was still working).
    var hasPartialAnswer: Bool {
        rows.contains {
            if case let .answered(answer) = $0.state {
                answer.isPartial
            } else {
                false
            }
        }
    }

    /// Providers that failed or timed out.
    var failures: [Row] {
        rows.filter {
            switch $0.state {
            case .failed, .timedOut: true
            default: false
            }
        }
    }

    /// Waits until a web/debrid stream is there (plus `grace`, so a slightly slower provider still competes) or
    /// every provider is done: what Play starts with instead of waiting for the slowest provider. A plugin's stream
    /// alone doesn't count while an add-on is still searching (`PluginStreamOrder`).
    func firstPlayable(grace: Duration = .milliseconds(1500)) async {
        start()
        while !isFinished, PluginStreamOrder.waitsForOthers(
            playable: result.streams,
            plugins: pluginNames,
            othersSearching: rows.contains { $0.state == .searching && !pluginNames.contains($0.name) }
        ) {
            await nextChange()
        }
        let deadline = ContinuousClock.now + grace
        while !isFinished, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Waits until every provider is done.
    func finished() async {
        start()
        while !isFinished {
            await nextChange()
        }
    }

    // MARK: Running

    /// The provider's run and its deadline; an answer from an older run (before a Retry) is ignored.
    private func ask(_ id: String) {
        guard let job = jobs[id] else { return }
        let generation = (generations[id] ?? 0) + 1
        generations[id] = generation
        let work = Task { @MainActor [weak self] in
            let state: State
            do {
                state = try await .answered(job.run())
            } catch is CancellationError {
                return
            } catch let skipped as StreamProviderSkipped {
                self?.skip(id, generation, skipped.reason)
                return
            } catch {
                state = .failed(StremioError.text(error))
            }
            self?.finish(id, generation, state)
        }
        let timeout = job.timeout ?? timeout
        let deadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            work.cancel()
            self?.finish(id, generation, .timedOut)
        }
        tasks[id] = [work, deadline]
    }

    private func finish(_ id: String, _ generation: Int, _ state: State) {
        guard generations[id] == generation, rows.first(where: { $0.id == id })?.state == .searching else { return }
        if case let .failed(why) = state {
            NSLog("STREAMLOOKUP %@: %@", rows.first { $0.id == id }?.name ?? id, why)
        }
        // A partial answer (the engine is still working) is never remembered, so the next lookup asks again.
        if case let .answered(answer) = state, !answer.isPartial {
            Self.remember(key, id, answer)
        }
        tasks[id]?.forEach { $0.cancel() }
        tasks[id] = nil
        set(id, state)
        settle()
    }

    /// A provider with nothing to ask with: its row goes away (logged, never "Failed").
    private func skip(_ id: String, _ generation: Int, _ reason: String) {
        guard generations[id] == generation, let index = rows.firstIndex(where: { $0.id == id }),
              rows[index].state == .searching else { return }
        NSLog("STREAMLOOKUP %@ skipped: %@", rows[index].name, reason)
        tasks[id]?.forEach { $0.cancel() }
        tasks[id] = nil
        rows.remove(at: index)
        mergeResult()
        settle()
    }

    private func set(_ id: String, _ state: State) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].state = state
        mergeResult()
    }

    private func mergeResult() {
        result = StremioStreams.merge(rows.compactMap {
            if case let .answered(answer) = $0.state {
                answer
            } else {
                nil
            }
        })
    }

    private func nextChange() async {
        await withCheckedContinuation { waiters.append($0) }
    }

    private func wakeAll() {
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume() }
    }

    private func settle() {
        wakeAll()
    }

    // MARK: Shared lookups

    private static var live: [String: (Date, StreamLookup)] = [:]

    /// The lookup for `key` started in the last few minutes (Play and the player's late streams share one), else a
    /// new one. One that finished with failures is made again (its remembered answers make that instant).
    static func shared(key: String, jobs: () async -> [StreamProviderJob]) async -> StreamLookup {
        let now = Date()
        live = live.filter { now.timeIntervalSince($0.value.0) < answerTTL }
        if let (_, lookup) = live[key], !(lookup.isFinished && (!lookup.failures.isEmpty || lookup.hasPartialAnswer)) {
            return lookup
        }
        let lookup = await StreamLookup(key: key, jobs: jobs())
        live[key] = (now, lookup)
        return lookup
    }

    // MARK: Remembered answers

    private static var answers: [String: (Date, StremioStreamResult)] = [:]

    private static func cached(_ key: String, _ id: String) -> StremioStreamResult? {
        guard let (saved, answer) = answers["\(key)|\(id)"], Date().timeIntervalSince(saved) < answerTTL else {
            return nil
        }
        return answer
    }

    private static func remember(_ key: String, _ id: String, _ answer: StremioStreamResult) {
        let now = Date()
        answers = answers.filter { now.timeIntervalSince($0.value.0) < answerTTL }
        answers["\(key)|\(id)"] = (now, answer)
    }

    /// Forgets every remembered answer (tests).
    static func forgetAnswers() {
        answers = [:]
        live = [:]
    }
}
