import ActivityKit
import Foundation
import MediaCore

/// A download's Live Activity, kept in step with the download center (`docs/WIDGETS.md`). One activity at a
/// time, for the first downloading item: iOS shows one download's progress on the lock screen and Dynamic
/// Island, and the widget shows the rest. Nothing starts without the widget extension (the plain Yorin build
/// only): an activity with nowhere to draw is never requested. Updates are throttled to one every 2 s —
/// ActivityKit drops updates that come faster anyway.
@MainActor
enum DownloadLiveActivity {
    /// At most one update this often; starting and ending are always immediate.
    static let updateThrottle: TimeInterval = 2

    /// The running activity. `nonisolated(unsafe)` because `Activity` is not Sendable and its `update`/`end`
    /// are `@concurrent`: a MainActor-held activity may not be sent to them, and Swift 6 refuses it. The
    /// storage alone does not fix that — a value read from it on the MainActor is still MainActor-isolated —
    /// so the calls themselves happen in the nonisolated helpers below, which read this storage from a
    /// nonisolated context. Sound here because every read and write still happens on the MainActor except
    /// those helpers, and ActivityKit's own update/end are safe to call from anywhere. Same storage pattern
    /// as the `nonisolated(unsafe)` statics elsewhere in this codebase (MPVEngine, PageEnhance).
    private nonisolated(unsafe) static var activity: Activity<DownloadActivityAttributes>?
    private static var lastUpdate = Date.distantPast

    /// Whether the widget extension is in this build (plain Yorin; not the Friends build).
    static var isAvailable: Bool {
        Bundle.main.url(forResource: "YorinWidgets", withExtension: "appex", subdirectory: "PlugIns") != nil
    }

    /// Starts the activity for the first downloading item, updates it, or ends it when nothing is downloading.
    /// Called from the download center whenever downloads change. A refused request (Live Activities off in
    /// Settings) is left alone: the widget still shows the download.
    ///
    /// Async (not a Task) on purpose: the activity is not Sendable, so it must never be sent into a task —
    /// Swift 6 refuses that as a data race. The caller wraps this in a Task carrying only Sendable values.
    static func sync(item: MediaDownloadItem?, rate: Double?, etaSeconds: TimeInterval?) async {
        guard isAvailable else { return }
        guard let item, item.phase == .downloading else {
            await end()
            return
        }
        let state = DownloadActivityAttributes.ContentState(
            progress: item.progress,
            speed: rate.map(DownloadETA.formatRate),
            timeLeft: etaSeconds.map(DownloadETA.formatDuration)
        )
        if let activity {
            guard activity.attributes.downloadID == item.id else {
                await Self.endCurrentActivity()
                start(item: item, state: state)
                return
            }
            guard Date().timeIntervalSince(lastUpdate) >= Self.updateThrottle else { return }
            lastUpdate = Date()
            await Self.updateCurrentActivity(with: state)
            return
        }
        start(item: item, state: state)
    }

    /// Ends the running activity from a nonisolated context, where the value is in no actor's region and the
    /// `@concurrent` call is allowed. Clears the storage before awaiting, so no MainActor task can pick up an
    /// activity that is already ending.
    nonisolated static func endCurrentActivity() async {
        guard let activity else { return }
        self.activity = nil
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    /// Updates the running activity from a nonisolated context, for the same reason. The state is Sendable,
    /// so passing it in from the MainActor is allowed.
    nonisolated static func updateCurrentActivity(with state: DownloadActivityAttributes.ContentState) async {
        guard let activity else { return }
        await activity.update(using: state)
    }

    private static func start(item: MediaDownloadItem, state: DownloadActivityAttributes.ContentState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = DownloadActivityAttributes(
            downloadID: item.id, title: WidgetDataPublisher.downloadTitle(for: item)
        )
        do {
            activity = try Activity.request(attributes: attributes, contentState: state)
            lastUpdate = Date()
        } catch {
            activity = nil
        }
    }

    /// Ends the activity, if one is running (completion, failure, pause, or nothing downloading).
    static func end() async {
        await Self.endCurrentActivity()
    }
}
