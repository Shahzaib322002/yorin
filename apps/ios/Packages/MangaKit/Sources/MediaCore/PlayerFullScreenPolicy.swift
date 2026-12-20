import Foundation

/// The player's full screen button: which way to turn the window and when the forced orientation lets go. It
/// rotates through the scene (`requestGeometryUpdate`), which iOS honours with the rotation lock on; an iPad window
/// that can't rotate (Split View, Stage Manager) fills itself with the video instead.
public enum PlayerFullScreenPolicy {
    public enum Orientation: Equatable, Sendable {
        case portrait
        case landscape
    }

    /// The physical way the device is held, as `UIDeviceOrientation` reports it.
    public enum Device: Equatable, Sendable {
        case portrait
        case portraitUpsideDown
        case landscape
        /// Face up or down, or unknown.
        case flat
    }

    /// What opening an episode does about full screen (Settings > Watching > Start in full screen).
    public enum Opening: Equatable, Sendable {
        /// The portrait watch page: the setting is off, or the window is already wide.
        case watchPage
        /// A phone turns sideways (the full screen button's rotation).
        case rotate
        /// An iPad fills the window it is in with the video, without turning.
        case fillWindow
    }

    /// How a player opens. With the setting off it always opens on the watch page; on, a phone turns to landscape and
    /// an
    /// iPad fills its window (a window already wider than tall is full screen as it is). The next episode by autoplay
    /// reuses the open player, so it keeps whatever state the viewer is in; leaving full screen shows the watch page.
    public static func opening(startInFullScreen: Bool, phone: Bool, windowIsLandscape: Bool) -> Opening {
        guard startInFullScreen else { return .watchPage }
        if phone {
            return windowIsLandscape ? .watchPage : .rotate
        }
        return windowIsLandscape ? .watchPage : .fillWindow
    }

    /// Full screen asks for landscape, leaving it for portrait.
    public static func target(enteringFullScreen: Bool) -> Orientation {
        enteringFullScreen ? .landscape : .portrait
    }

    /// The forced orientation lets go once the device is physically held that way, so turning it by hand works
    /// again afterwards. With the rotation lock on the device keeps reporting portrait: full screen stays.
    public static func releases(target: Orientation, device: Device) -> Bool {
        switch target {
        case .landscape: device == .landscape
        case .portrait: device == .portrait
        }
    }

    /// Whether the player lays out full screen: a landscape window, or full screen asked for in a window that
    /// couldn't turn (the video then fills the portrait window).
    public static func isFullScreen(width: Double, height: Double, forced: Bool) -> Bool {
        width > height || forced
    }

    /// What the back (chevron) button does: in full screen on a phone, or in a window filled by full screen, it
    /// leaves full screen for the portrait watch page; otherwise (portrait, an iPad held in landscape) it closes the
    /// player.
    public static func backExitsFullScreen(fullScreen: Bool, phone: Bool, fillsWindow: Bool) -> Bool {
        fillsWindow || (fullScreen && phone)
    }

    /// Whether full screen has to fill the window instead of rotating it: the rotation was refused while the window
    /// is still portrait-shaped.
    public static func fillsWindow(rotationRefused: Bool, windowIsLandscape: Bool) -> Bool {
        rotationRefused && !windowIsLandscape
    }
}
