import AixRuntime
import ExtensionRuntime
import Foundation
import MangaCore
import SourceRuntime

/// What a source request was for, so the health screen can say where it went wrong.
enum SourceOperation: String, Codable, Sendable, CaseIterable {
    case libraryUpdate, browse, details, pages, healthCheck
    /// A media source's stream lookup (`getVideoSources`).
    case streams

    var title: String {
        switch self {
        case .libraryUpdate: "Library update"
        case .browse: "Browsing"
        case .details: "Details"
        case .pages: "Pages"
        case .healthCheck: "Health check"
        case .streams: "Streams"
        }
    }
}

/// Why a source request failed, coarse enough to suggest what to do about it.
enum SourceErrorKind: Codable, Sendable, Hashable {
    case network
    case http(Int)
    case cloudflare
    /// The site's markup changed or the extension's script threw.
    case parse
    case timeout
    case other

    var title: String {
        switch self {
        case .network: "Network error"
        case let .http(code): "HTTP \(code)"
        case .cloudflare: "Cloudflare check"
        case .parse: "Parse or script error"
        case .timeout: "Timed out"
        case .other: "Error"
        }
    }

    /// Sorts an error into a kind. Cancellations are not failures of the source and give nil.
    static func classify(_ error: Error) -> SourceErrorKind? {
        if error is CancellationError {
            return nil
        }
        if let kind = classify(typed: error) {
            return kind
        }
        if let error = error as? URLError {
            if error.code == .cancelled {
                return nil
            }
            return error.code == .timedOut ? .timeout : .network
        }
        // Script errors carry the host's message as text; a rethrown Cloudflare check reads so.
        let text = error.localizedDescription.lowercased()
        if text.contains("cloudflare") {
            return .cloudflare
        }
        if text.contains("timed out") {
            return .timeout
        }
        return error is ExtensionError ? .parse : .other
    }

    private static func classify(typed error: Error) -> SourceErrorKind? {
        switch error {
        case let error as HTTPError: classify(http: error)
        case let error as BrowserTransportError:
            switch error {
            case .challenge: .cloudflare
            case .timedOut: .timeout
            case .failed: .network
            }
        case is SourceHealthTimeout: .timeout
        case is SourceError, is JavaScriptError, is AixError, is DecodingError: .parse
        default: nil
        }
    }

    private static func classify(http error: HTTPError) -> SourceErrorKind {
        switch error {
        case .challenge: .cloudflare
        case let .status(code, _): .http(code)
        case .invalidURL, .notHTTP: .other
        }
    }
}

/// Raised when a health check takes too long.
struct SourceHealthTimeout: Error, LocalizedError {
    var errorDescription: String? {
        "The source took too long to answer."
    }
}

/// One request's outcome.
struct SourceOutcome: Codable, Sendable, Hashable {
    var date: Date
    var operation: SourceOperation
    /// Nil for a success.
    var error: SourceErrorKind?
    var message: String?

    var succeeded: Bool {
        error == nil
    }
}

/// A source's recent outcomes, newest last.
struct SourceHealthRecord: Codable, Sendable, Hashable {
    static let keptOutcomes = 20

    var outcomes: [SourceOutcome] = []
    var lastSuccess: Date?
    /// The first failure since the last success; kept apart because old outcomes are dropped.
    var failingSince: Date?

    mutating func append(_ outcome: SourceOutcome) {
        outcomes.append(outcome)
        if outcomes.count > Self.keptOutcomes {
            outcomes.removeFirst(outcomes.count - Self.keptOutcomes)
        }
        if outcome.succeeded {
            lastSuccess = max(lastSuccess ?? outcome.date, outcome.date)
            failingSince = nil
        } else if failingSince == nil {
            failingSince = outcome.date
        }
    }

    var lastFailure: SourceOutcome? {
        outcomes.last { !$0.succeeded }
    }

    /// Failures in a row at the end of the record.
    var failureStreak: Int {
        outcomes.reversed().prefix { !$0.succeeded }.count
    }
}

enum SourceHealthStatus: String, Sendable, Comparable, CaseIterable {
    case unknown, healthy, degraded, failing, needsCloudflare, dead

    var title: String {
        switch self {
        case .unknown: "Not checked yet"
        case .healthy: "Healthy"
        case .degraded: "Degraded"
        case .failing: "Failing"
        case .needsCloudflare: "Needs Cloudflare check"
        case .dead: "Dead"
        }
    }

    var systemImage: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .healthy: "checkmark.circle.fill"
        case .degraded: "exclamationmark.circle.fill"
        case .failing: "xmark.octagon.fill"
        case .needsCloudflare: "shield.lefthalf.filled"
        case .dead: "heart.slash.fill"
        }
    }

    /// Something the user should look at: badges and alerts count these.
    var isProblem: Bool {
        self == .failing || self == .needsCloudflare || self == .dead
    }

    /// The dot Browse shows beside a source; nil until it has been used.
    var dot: SourceHealthDot? {
        switch self {
        case .unknown: nil
        case .healthy: .green
        case .degraded, .needsCloudflare: .amber
        case .failing, .dead: .red
        }
    }

    /// Worst first, for sorting.
    private var severity: Int {
        switch self {
        case .unknown: 1
        case .healthy: 0
        case .degraded: 2
        case .failing: 3
        case .needsCloudflare: 4
        case .dead: 5
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.severity < rhs.severity
    }
}

/// Browse's traffic light for a source.
enum SourceHealthDot: String, Sendable {
    case green, amber, red

    var accessibilityLabel: String {
        switch self {
        case .green: "Source healthy"
        case .amber: "Source having problems"
        case .red: "Source failing"
        }
    }
}

enum SourceHealthLogic {
    /// Failing for longer than this is Dead.
    static let deadAfter: TimeInterval = 7 * 24 * 3600
    /// Failures in a row that make a source Failing rather than Degraded.
    static let failingStreak = 2

    /// The status of a record:
    /// - the last request hit a Cloudflare check → Needs Cloudflare check (the user can fix it);
    /// - failures in a row since more than a week ago → Dead;
    /// - two or more failures in a row → Failing;
    /// - the last request failed, or a third of the recent ones did → Degraded;
    /// - otherwise Healthy (Not checked yet without outcomes).
    static func status(of record: SourceHealthRecord?, now: Date = Date()) -> SourceHealthStatus {
        guard let record, let last = record.outcomes.last else { return .unknown }
        if last.error == .cloudflare {
            return .needsCloudflare
        }
        let streak = record.failureStreak
        if streak >= failingStreak {
            if let since = record.failingSince, now.timeIntervalSince(since) > deadAfter {
                return .dead
            }
            return .failing
        }
        if streak == 1 {
            return .degraded
        }
        let recent = record.outcomes.suffix(10)
        let failures = recent.count { !$0.succeeded }
        return failures * 3 >= recent.count && failures > 0 ? .degraded : .healthy
    }

    /// Whether a change of status is worth a notification: a source newly needing attention, or
    /// one getting worse in a way that asks for something different (a Cloudflare check, or
    /// giving up on it).
    static func shouldAlert(from old: SourceHealthStatus, to new: SourceHealthStatus) -> Bool {
        guard new.isProblem, new != old else { return false }
        return !old.isProblem || new == .dead || new == .needsCloudflare
    }

    /// A short line about what went wrong last: "HTTP 503 · Library update".
    static func errorSummary(_ record: SourceHealthRecord?) -> String? {
        guard let failure = record?.lastFailure, let kind = failure.error else { return nil }
        return "\(kind.title) · \(failure.operation.title)"
    }

    /// The notification for a source that needs attention.
    static func alertText(
        sourceName: String,
        status: SourceHealthStatus,
        series: Int
    ) -> (title: String, body: String) {
        let affected = series == 1 ? "1 series affected" : "\(series) series affected"
        let title = switch status {
        case .needsCloudflare: "\(sourceName) needs a Cloudflare check"
        case .dead: "\(sourceName) has been failing for a week"
        default: "\(sourceName) is failing"
        }
        return (title, "\(affected). Tap to check.")
    }
}

/// When the daily health check runs: at most once a day, when it is on and the network allows.
enum SourceHealthSchedule {
    static let interval: TimeInterval = 24 * 3600
    /// Background tasks run a little early or late.
    static let tolerance: TimeInterval = 15 * 60

    static func isDue(enabled: Bool, lastRun: Date?, now: Date = Date()) -> Bool {
        guard enabled else { return false }
        guard let lastRun else { return true }
        return now.timeIntervalSince(lastRun) >= interval - tolerance
    }

    /// Which library series a source's check fetches: they take turns, by `turn`.
    static func series<T>(_ candidates: [T], turn: Int, id: (T) -> Int64) -> T? {
        guard !candidates.isEmpty else { return nil }
        let ordered = candidates.sorted { id($0) < id($1) }
        let index = ((turn % ordered.count) + ordered.count) % ordered.count
        return ordered[index]
    }
}
