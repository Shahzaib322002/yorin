import Foundation

/// One user attempt at "Download" for a book file, from the press to the finished book or a per-row failure.
/// Mirrors `apps/desktop/src/lib/novels/downloadFlow.ts`.
///
/// The downloader does the work (resolve the file, native download); this type only decides what happens when it
/// reports a browser check, so the row survives it:
///
///     run -> [challenge at URL] -> hidden check (once per attempt) -> visible check at URL (once per attempt)
///         -> the same download restarts -> ... -> done
///
/// At most one hidden and one visible confirmation per attempt, so at most two automatic restarts; a restart that is
/// challenged after both were used ends as a failure the row shows with Retry. A confirmation that fails or is closed
/// without a pass ends the attempt. `cancel()` ends it wherever it waits: no restart follows. There is never more than
/// one run at a time, and every attempt ends in `done`, `failed` or `cancelled`.
///
/// No UI and no I/O of its own: the model injects the effects.
public final class NovelDownloadFlow<Value: Sendable>: @unchecked Sendable {
    /// What the row shows while the attempt waits (the downloader's own progress shows through while a run goes).
    public enum Step: String, Sendable, Equatable {
        case running, checking, confirming, restarting

        /// The row's second line for a step that is not the downloader's own progress.
        public var text: String? {
            switch self {
            case .running: nil
            case .checking: "Checking the site…"
            case .confirming: "Confirm the check in the browser window"
            case .restarting: "Retrying the download…"
            }
        }
    }

    /// An error read for the flow: its text, the check it asks for, whether it is the user's cancel.
    public struct Reading: Sendable, Equatable {
        public var text: String
        public var challenge: URL?
        public var cancelled: Bool

        public init(text: String, challenge: URL? = nil, cancelled: Bool = false) {
            self.text = text
            self.challenge = challenge
            self.cancelled = cancelled
        }
    }

    public enum Outcome: Sendable {
        case done(Value)
        case failed(text: String, challenge: URL?)
        case cancelled
    }

    public struct Effects: Sendable {
        /// The download itself (resolve + native download); throws the downloader's error.
        public var run: @Sendable () async throws -> Value
        /// Hidden browser confirmation at the failed URL: true when it passed.
        public var hiddenCheck: @Sendable (URL) async -> Bool
        /// The visible confirmation window at the failed URL: true when the user confirmed and cookies came back.
        public var visibleCheck: @Sendable (URL) async -> Bool
        public var describe: @Sendable (Error) -> Reading
        public var onStep: @Sendable (Step) -> Void
        /// Diagnostics only; never carries addresses.
        public var trace: @Sendable (_ event: String, _ ok: Bool?) -> Void

        public init(
            run: @escaping @Sendable () async throws -> Value,
            hiddenCheck: @escaping @Sendable (URL) async -> Bool,
            visibleCheck: @escaping @Sendable (URL) async -> Bool,
            describe: @escaping @Sendable (Error) -> Reading,
            onStep: @escaping @Sendable (Step) -> Void = { _ in },
            trace: @escaping @Sendable (String, Bool?) -> Void = { _, _ in }
        ) {
            self.run = run
            self.hiddenCheck = hiddenCheck
            self.visibleCheck = visibleCheck
            self.describe = describe
            self.onStep = onStep
            self.trace = trace
        }
    }

    public struct AlreadyRunning: Error, Equatable {}

    /// Hidden confirmations and visible windows an attempt may use.
    public static var maxHidden: Int {
        1
    }

    public static var maxVisible: Int {
        1
    }

    private let effects: Effects
    private let lock = NSLock()
    private var cancelled = false
    private var started = 0
    private var running = false

    public init(_ effects: Effects) {
        self.effects = effects
    }

    /// Runs started so far (1 + automatic restarts).
    public var runs: Int {
        lock.withLock { started }
    }

    /// The user's Cancel: the attempt ends, nothing restarts. The caller also cancels the downloader's task.
    public func cancel() {
        lock.withLock { cancelled = true }
    }

    private var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    public func run() async throws -> Outcome {
        let free = lock.withLock { () -> Bool in
            if running {
                return false
            }
            running = true
            return true
        }
        guard free else { throw AlreadyRunning() }
        defer { lock.withLock { running = false } }
        return await attempt()
    }

    private func attempt() async -> Outcome {
        var hidden = 0
        var visible = 0
        while true {
            if isCancelled {
                return .cancelled
            }
            let first = lock.withLock { () -> Bool in
                started += 1
                return started == 1
            }
            effects.onStep(first ? .running : .restarting)
            let failure: Error
            do {
                let value = try await effects.run()
                return isCancelled ? .cancelled : .done(value)
            } catch {
                failure = error
            }
            let info = effects.describe(failure)
            if isCancelled || info.cancelled {
                return .cancelled
            }
            guard let target = info.challenge else { return .failed(text: info.text, challenge: nil) }

            // A browser check: keep the row, confirm at the address that showed it, then run the same download again.
            var confirmed = false
            if hidden < Self.maxHidden {
                hidden += 1
                effects.onStep(.checking)
                effects.trace("hidden-check-started", nil)
                confirmed = await effects.hiddenCheck(target)
                effects.trace(confirmed ? "hidden-check-passed" : "hidden-check-failed", nil)
                if isCancelled {
                    return .cancelled
                }
            }
            if !confirmed, visible < Self.maxVisible {
                visible += 1
                effects.onStep(.confirming)
                effects.trace("visible-check-opened", nil)
                confirmed = await effects.visibleCheck(target)
                effects.trace("visible-check-closed", confirmed)
                if isCancelled {
                    return .cancelled
                }
            }
            if !confirmed {
                effects.trace("restart-skipped", false)
                return .failed(text: info.text, challenge: target)
            }
            effects.trace("restart", nil)
        }
    }
}
