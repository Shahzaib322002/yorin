import Foundation

/// What the player's centre button shows. The spinner is for "you asked to play and it is coming": a paused player
/// (or one whose playback nobody asked for yet) always shows Play, whatever the engine is still loading.
public enum PlayButtonLogic {
    /// - Parameters:
    ///   - playRequested: the viewer (or autoplay) wants playback; false once they paused.
    ///   - opening: streams are being resolved or a stream is opening.
    ///   - buffering: the engine is waiting for data while asked to play.
    ///   - finished: the episode ended or nothing could play.
    public static func showsSpinner(playRequested: Bool, opening: Bool, buffering: Bool, finished: Bool) -> Bool {
        guard playRequested, !finished else { return false }
        return opening || buffering
    }

    /// mpv's buffering: waiting for the cache, or the first seek of a file, and only while not paused (a seek while
    /// paused, or a cache refill under a pause, isn't something to wait for).
    public static func mpvBuffering(
        loaded: Bool,
        paused: Bool,
        pausedForCache: Bool,
        seeking: Bool,
        restarted: Bool
    ) -> Bool {
        guard loaded, !paused else { return false }
        return pausedForCache || (seeking && !restarted)
    }
}
