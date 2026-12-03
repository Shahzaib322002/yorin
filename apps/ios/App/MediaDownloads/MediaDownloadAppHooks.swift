import UIKit

extension AppDelegate {
    /// The media download sessions finished their work while the app was suspended or not running: the center's
    /// engine (recreated at launch with the same identifiers) receives the events, then this handler is called.
    func application(
        _: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard MediaDownloadEngine.ownsSession(identifier) else {
            completionHandler()
            return
        }
        MainActor.assumeIsolated {
            MediaDownloadCenter.shared.engine.handleBackgroundEvents(
                identifier: identifier,
                completion: completionHandler
            )
        }
    }
}
