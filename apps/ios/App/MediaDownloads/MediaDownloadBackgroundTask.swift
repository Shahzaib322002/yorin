import BackgroundTasks
import Foundation

/// Wakes the app to start media downloads (episodes, movies) that have nothing running yet.
///
/// The background URLSession tasks already keep an in-flight download going while the app is suspended or
/// terminated, and relaunch it for their events. What they cannot do is *start* anything: a download that is
/// still `.queued` or stuck in `.preparing` has no session task, so nothing ever wakes the app for it. This
/// processing task is that wake-up. iOS decides when it runs — on charge, on Wi-Fi, when the device is idle —
/// so this is a request, not a schedule, and it must never be promised as "downloads overnight at 2am".
@MainActor
enum MediaDownloadBackgroundTask {
    static let taskID = "app.yorin.ios.mediaDownloads"

    /// Registers the processing task; must be called before the app finishes launching.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            Task { @MainActor in
                schedule()
                let center = MediaDownloadCenter.shared
                task.expirationHandler = { Task { @MainActor in center.cancelBackgroundRun() } }
                await center.runBackgroundDownloads()
                task.setTaskCompleted(success: true)
            }
        }
    }

    /// Asks iOS for a run while unfinished media downloads exist; cancels the request when there is nothing
    /// left to do. Called when a download is queued and whenever the app backgrounds.
    static func schedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
        guard MediaDownloadCenter.shared.hasUnfinishedDownloads else { return }
        let request = BGProcessingTaskRequest(identifier: taskID)
        request.requiresNetworkConnectivity = true
        try? BGTaskScheduler.shared.submit(request)
    }
}
