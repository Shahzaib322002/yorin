import Foundation
import MediaCore
import Network
import os

/// The sleep timer: after some minutes, at the end of this episode, or at the end of the next N episodes.
struct SleepTimer: Equatable {
    enum Mode: Equatable {
        case minutes(Int)
        case endOfEpisode
        /// This episode and the next `count - 1`.
        case episodes(Int)
    }

    static let minuteChoices = [5, 10, 15, 30, 45, 60, 90]
    static let episodeChoices = [2, 3, 4]

    let mode: Mode
    /// For `minutes`.
    private(set) var deadline: Date?
    /// For the episode modes: episode ends still to play through.
    private(set) var episodesLeft: Int

    init(mode: Mode, now: Date = Date()) {
        self.mode = mode
        switch mode {
        case let .minutes(minutes):
            deadline = now.addingTimeInterval(Double(minutes) * 60)
            episodesLeft = 0
        case .endOfEpisode:
            episodesLeft = 1
        case let .episodes(count):
            episodesLeft = max(1, count)
        }
    }

    /// Whether the minutes have run out.
    func isDue(at now: Date) -> Bool {
        guard let deadline else { return false }
        return now >= deadline
    }

    /// An episode played to its end: true when playback should stop now instead of going on to the next.
    mutating func episodeEnded() -> Bool {
        guard deadline == nil else { return false }
        episodesLeft -= 1
        return episodesLeft <= 0
    }

    /// "12:04", "End of episode", "2 episodes".
    func label(at now: Date) -> String {
        if let deadline {
            let seconds = max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
            return String(format: "%d:%02d", seconds / 60, seconds % 60)
        }
        return episodesLeft <= 1 ? "End of episode" : "\(episodesLeft) episodes"
    }
}

/// An automatic skip that can be taken back for a few seconds.
struct SkipUndo: Equatable {
    var type: SkipType
    /// Where playback was when the skip jumped.
    var fromMs: Int64
    var segmentStartMs: Int64

    /// "Skipped intro".
    var message: String {
        switch type {
        case .op, .mixedOp: "Skipped intro"
        case .ed, .mixedEd: "Skipped outro"
        case .recap: "Skipped recap"
        }
    }
}

/// Where the OpenSubtitles list stands for the current episode.
enum OnlineSubtitlesState: Equatable {
    case idle
    case loading
    case loaded
    /// No IMDb id is known for the title.
    case unavailable
}

/// When to fetch the next episode's streams ahead of time.
enum PrefetchRule {
    static let fraction = 0.85

    static func shouldPrefetch(positionMs: Int64, durationMs: Int64, fired: Bool, hasNext: Bool) -> Bool {
        guard !fired, hasNext, durationMs > 0 else { return false }
        return Double(positionMs) >= Double(durationMs) * fraction
    }
}

/// The current network path, for the cellular rules and the per-network default quality.
@MainActor
final class NetworkPath {
    static let shared = NetworkPath()

    private let monitor = NWPathMonitor()
    private let state = OSAllocatedUnfairLock(initialState: false)

    var isExpensive: Bool {
        state.withLock { $0 }
    }

    private init() {
        let state = state
        monitor.pathUpdateHandler = { path in
            let expensive = path.isExpensive || path.usesInterfaceType(.cellular)
            state.withLock { $0 = expensive }
        }
        monitor.start(queue: DispatchQueue(label: "player-network-path"))
    }
}
