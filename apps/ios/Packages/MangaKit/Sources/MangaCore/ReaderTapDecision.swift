import Foundation

/// What a tap on the manga reader's pages does. Pure, so the rules are tested apart from UIKit
/// and the other apps copy them.
public enum ReaderTapDecision {
    public enum Action: Equatable, Sendable {
        /// The tap only stopped a scroll or page turn that was moving, or came too soon after
        /// the menu changed.
        case ignore
        case toggleMenu
        case hideQuickSettings
        /// Go forward (+1) or back (-1) a page, or a part of the long strip.
        case navigate(step: Int)
    }

    /// A menu change within this many seconds of the last one is dropped (a tap never shows the
    /// menu and hides it again).
    public static let debounce: TimeInterval = 0.3
    /// How far a drag on the pages must go, in points, before it hides the menu.
    public static let dragHideThreshold: Double = 10

    /// `wasScrolling`: the scroll view was dragging or decelerating (or a page was turning)
    /// when the touch began, so this tap's job was to stop it. `step` is the tap zone's
    /// direction: 0 for the centre (menu) zone, otherwise +1 or -1.
    public static func decide(
        wasScrolling: Bool,
        step: Int,
        quickSettingsVisible: Bool = false
    ) -> Action {
        if wasScrolling {
            return .ignore
        }
        if quickSettingsVisible {
            return .hideQuickSettings
        }
        // Only the centre zone shows or hides the menu; the others turn pages even with it open.
        return step == 0 ? .toggleMenu : .navigate(step: step)
    }

    /// Whether a menu change `elapsed` seconds after the previous one goes through.
    public static func allowsMenuChange(elapsed: TimeInterval) -> Bool {
        elapsed >= debounce
    }

    /// Whether a drag of `distance` points on the pages hides the open menu.
    public static func dragHidesMenu(distance: Double, menuVisible: Bool) -> Bool {
        menuVisible && distance > dragHideThreshold
    }
}
