import Foundation
import SourceRuntime

/// A request to an add-on the Yorin engine on this iPhone serves, right after launch: the engine takes about 20 s to
/// start, and until then the connection is refused. While the engine is starting (or updating) the request is tried
/// again every second instead of failing; a stopped, off or failed engine fails at once with the usual message.
enum EngineStartWait {
    /// How often the engine's state is looked at and the request tried again.
    static let pollInterval: Duration = .seconds(1)
    /// Tries more while the runtime says it runs but the listener doesn't answer yet (it may be rebinding).
    static let runningRetries = 5

    /// Whether `error` is "nothing is listening (yet)" rather than an answer.
    static func isNotUp(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .cannotConnectToHost, .networkConnectionLost, .timedOut: return true
        default: return false
        }
    }

    /// Runs `operation`; when it fails with `isNotUp` while `engine()` says the engine is on its way, waits `poll` and
    /// tries again, for as long as the caller lets it (the lane's own timeout cancels it).
    @MainActor
    static func run<T>(
        engine: @MainActor () -> YorinServerNoAnswer.Engine,
        poll: Duration = pollInterval,
        operation: () async throws -> T
    ) async throws -> T {
        var whileRunning = 0
        while true {
            do {
                return try await operation()
            } catch where isNotUp(error) {
                try Task.checkCancellation()
                switch engine() {
                case .starting, .updating:
                    break
                case .running:
                    whileRunning += 1
                    if whileRunning > runningRetries {
                        throw error
                    }
                case .off, .runtimeFailed, .engineFailed:
                    throw error
                }
                try await Task.sleep(for: poll)
            }
        }
    }
}
