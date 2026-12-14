import Foundation

/// Fills the Sources page's "From your account" row (`SourcesAccountSetup`) from setup sync. Kept in its own file:
/// it is the only place that knows the Sources page's slot.
@MainActor
enum SetupSyncSourcesSlot {
    static func make(_ app: AppModel) -> SourcesAccountSetup {
        SourcesAccountSetup(
            summary: {
                let status = app.setup.status
                guard app.account.isSignedIn, app.setup.enabled, status.hasAny else { return nil }
                return .init(subtitle: status.subtitle, count: status.total, needsYou: status.needsYou > 0)
            },
            open: { app.setup.status.openSheet() }
        )
    }
}
