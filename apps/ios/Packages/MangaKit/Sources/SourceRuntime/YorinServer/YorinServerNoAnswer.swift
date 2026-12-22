import Foundation

/// What to tell the user when a Yorin server gave no HTTP answer (`YorinServerError.failed(nil)`): the state of
/// this iPhone's engine says why and what to do; a remote server is named. Pure, so the hub, the repository page
/// and the add sheet agree.
public enum YorinServerNoAnswer {
    /// Where the engine on this iPhone stands.
    public enum Engine: Equatable, Sendable {
        /// Run extensions on this iPhone is off.
        case off
        /// The runtime is downloading or updating.
        case updating
        /// The runtime is starting or not yet started.
        case starting
        /// The runtime couldn't start (with its reason).
        case runtimeFailed(String)
        /// The CloudStream engine couldn't start (with its reason).
        case engineFailed(String)
        /// The runtime runs, so the engine stopped (for example while the app was in the background).
        case running
    }

    public struct Message: Equatable, Sendable {
        public let text: String
        /// Whether a Restart button can help.
        public let canRestart: Bool

        public init(text: String, canRestart: Bool) {
            self.text = text
            self.canRestart = canRestart
        }
    }

    /// The message for a server that didn't answer. `engine` is read only for the server on this iPhone.
    public static func message(isOnThisIPhone: Bool, serverName: String, engine: Engine) -> Message {
        guard isOnThisIPhone else {
            return Message(
                text: "\(serverName) didn't answer. Is it running and on the same network?", canRestart: false
            )
        }
        switch engine {
        case .off:
            return Message(
                text: "Run extensions on this iPhone is off (Settings \u{203A} Sources \u{203A} Manga).",
                canRestart: false
            )
        case .updating:
            return Message(
                text: "Updating extensions on this iPhone… try again in a moment.", canRestart: false
            )
        case .starting:
            return Message(
                text: "Extensions on this iPhone are starting… try again in a moment.", canRestart: false
            )
        case let .runtimeFailed(error):
            return Message(text: "The extension runtime on this iPhone couldn't start (\(error)).", canRestart: true)
        case let .engineFailed(error):
            return Message(
                text: "The CloudStream engine on this iPhone couldn't start (\(error)).", canRestart: true
            )
        case .running:
            return Message(text: "The CloudStream engine on this iPhone stopped.", canRestart: true)
        }
    }

    /// Whether an error is "no HTTP answer at all" (the engine is down or unreachable), as opposed to a refusal.
    public static func isNoAnswer(_ error: Error) -> Bool {
        (error as? YorinServerError) == .failed(nil)
    }

    /// Whether an action the engine may have finished anyway (its answer timed out or was lost) did happen: the
    /// extension reads as installed after an install or update, and as not installed after a remove.
    public static func didFinish(
        _ action: CloudStreamRepoLogic.Action, internalName: String, in repos: [YorinServerRepo]
    ) -> Bool {
        let ext = repos.lazy.flatMap(\.extensions).first { $0.internalName == internalName }
        switch action {
        case .install: return ext?.isInstalled == true
        case .update: return ext.map { $0.isInstalled && !CloudStreamRepoLogic.hasUpdate($0) } ?? false
        case .remove: return ext?.isInstalled != true
        }
    }
}
