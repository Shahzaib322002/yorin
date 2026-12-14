import CoreSpotlight
import SwiftUI

extension View {
    /// Sync, Spotlight and Handoff hooks for the app's window: automatic syncs on launch, on
    /// coming back and on leaving; keeping the Spotlight index; continuing Spotlight results
    /// and Handoff activities.
    func syncAndContinuity() -> some View {
        modifier(SyncAndContinuity())
    }
}

private struct SyncAndContinuity: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                app.sync.preferences = preferences
                switch phase {
                case .active:
                    // At launch the folder sync waits with the other chores.
                    app.sync.schedule(app: app, after: app.launchSettled ? .seconds(1) : AppModel.startupChoreDelay)
                case .background: app.sync.syncBeforeSuspending(app: app)
                default: break
                }
            }
            .task(id: app.sync.spotlightEnabled) {
                if !app.launchSettled {
                    // The library read for the index waits until the launch chores begin.
                    try? await Task.sleep(for: AppModel.startupChoreDelay)
                }
                guard !Task.isCancelled else { return }
                app.spotlight.update(enabled: app.sync.spotlightEnabled, app: app)
            }
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                app.continuity.continueSpotlight(activity)
            }
            .onContinueUserActivity(Handoff.mangaType) { activity in
                let target = Handoff.target(from: activity.userInfo)
                Task { await app.continuity.continueHandoff(target, app: app) }
            }
            .onContinueUserActivity(Handoff.chapterType) { activity in
                let target = Handoff.target(from: activity.userInfo)
                Task { await app.continuity.continueHandoff(target, app: app) }
            }
    }
}
