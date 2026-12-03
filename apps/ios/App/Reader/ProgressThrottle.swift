import Foundation

/// How often the reader writes reading progress: at most once per `interval`, the last page
/// (finishing a chapter) at once. Each write changes the chapters table, which the library,
/// the series page under the reader and Spotlight follow and reload on the main thread; written
/// on every page, flicking through a long strip of short pages reloaded them several times a
/// second while scrolling. Pages read in between are written once the interval is up.
struct ProgressWriteThrottle {
    enum Decision: Equatable {
        case now
        /// Write the latest page after this many seconds.
        case later(TimeInterval)
    }

    var interval: TimeInterval = 3
    private(set) var lastWrite: Date?

    /// Whether a page shown at `now` is written now or later; `force` writes at once.
    mutating func decide(at now: Date, force: Bool) -> Decision {
        if force {
            lastWrite = now
            return .now
        }
        guard let lastWrite else {
            lastWrite = now
            return .now
        }
        let elapsed = now.timeIntervalSince(lastWrite)
        guard elapsed >= interval || elapsed < 0 else { return .later(interval - elapsed) }
        self.lastWrite = now
        return .now
    }

    /// A deferred write went out at `now`.
    mutating func wrote(at now: Date) {
        lastWrite = now
    }
}
