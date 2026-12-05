import Foundation

/// Adding a Stremio title to the library (`docs/stremio-anime-detect.md`): the detection runs first, for at most a
/// few seconds, so an anime goes straight into the Anime library instead of being offered "Move to Anime" later.
public enum AnimeOnAdd {
    /// How long adding waits for the detection.
    public static let wait: Duration = .seconds(3)

    public enum Plan: Equatable, Sendable {
        /// Detected: saved as anime with its ids.
        case saveAsAnime(AnimeDetect.IDs)
        /// Not anime, or the lookup failed (the page checks again when it opens): saved as it is.
        case saveAsIs
        /// The detection took too long: saved as it is now, moved to Anime if the detection still finds it.
        case saveAndRecheck
    }

    /// `detection` is nil when the wait ran out.
    public static func plan(_ detection: AnimeDetect.Detection?) -> Plan {
        switch detection {
        case let .anime(ids): .saveAsAnime(ids)
        case .notAnime, .unknown: .saveAsIs
        case nil: .saveAndRecheck
        }
    }

    /// `work`'s result, or nil when it takes longer than `timeout` (it keeps running; its result is dropped here).
    public static func awaitAtMost<T: Sendable>(
        _ timeout: Duration,
        _ work: @escaping @Sendable () async -> T
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            Task { await once.resume(work()) }
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(nil)
            }
        }
    }
}

/// Resumes a continuation with whichever answer comes first.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
