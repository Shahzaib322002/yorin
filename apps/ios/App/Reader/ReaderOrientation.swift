import SwiftUI
import UIKit

/// J2K's reader rotation (`OrientationType`). Raw values are J2K's preference values, and a series'
/// own choice sits in bits 3–5 of its viewer flags as J2K's `flagValue` (the raw value shifted by
/// three). "Locked to current" is this app's own, at the next free value; J2K reads it as free.
enum ReaderOrientation: Int, CaseIterable, Identifiable, Sendable {
    /// For a series: follow the reader's default.
    case `default` = 0
    case free = 1
    case portrait = 2
    case landscape = 3
    case lockedPortrait = 4
    case lockedLandscape = 5
    case lockedCurrent = 6

    static let shift = 3
    static let mask = 7 << shift

    var id: Int {
        rawValue
    }

    /// The series' rotation from its viewer flags.
    init(flag viewerFlags: Int) {
        self = Self(rawValue: (viewerFlags & Self.mask) >> Self.shift) ?? .default
    }

    var flag: Int {
        rawValue << Self.shift
    }

    /// The choices for the reader's default (every one but `.default`).
    static var choices: [ReaderOrientation] {
        allCases.filter { $0 != .default }
    }

    var title: String {
        switch self {
        case .default: "Default"
        case .free: "Follow device"
        case .portrait: "Portrait"
        case .landscape: "Landscape"
        case .lockedPortrait: "Locked portrait"
        case .lockedLandscape: "Locked landscape"
        case .lockedCurrent: "Locked to current"
        }
    }

    var systemImage: String {
        switch self {
        case .default, .free: "rotate.right"
        case .portrait: "iphone"
        case .landscape: "iphone.landscape"
        case .lockedPortrait: "lock.rotation"
        case .lockedLandscape: "lock.rotation"
        case .lockedCurrent: "lock.rotation"
        }
    }

    /// The interface orientations the reader allows; nil leaves rotation free. Portrait and
    /// landscape follow the device between both sides (J2K's sensor portrait and landscape); the
    /// locked kinds keep one side, the one held now when it is of the right kind.
    func mask(current: UIInterfaceOrientation, isPad: Bool) -> UIInterfaceOrientationMask? {
        switch self {
        case .default, .free:
            nil
        case .portrait:
            isPad ? [.portrait, .portraitUpsideDown] : .portrait
        case .landscape:
            .landscape
        case .lockedPortrait:
            current == .portraitUpsideDown && isPad ? .portraitUpsideDown : .portrait
        case .lockedLandscape:
            current == .landscapeLeft ? .landscapeLeft : .landscapeRight
        case .lockedCurrent:
            switch current {
            case .landscapeLeft: .landscapeLeft
            case .landscapeRight: .landscapeRight
            case .portraitUpsideDown where isPad: .portraitUpsideDown
            default: .portrait
            }
        }
    }
}

/// Locks the reader's rotation through the app delegate's supported orientations, asking the
/// scene to rotate when the current one is no longer allowed. iPads with multitasking (every
/// window resizable) ignore both, so there it does nothing.
@MainActor
enum OrientationLock {
    /// What the app delegate reports; everything Info.plist allows while not locked.
    private(set) static var mask: UIInterfaceOrientationMask = .all

    /// Whether this device honours a lock: phones, and iPads only for full screen apps.
    static var isSupported: Bool {
        UIDevice.current.userInterfaceIdiom != .pad
            || Bundle.main.object(forInfoDictionaryKey: "UIRequiresFullScreen") as? Bool == true
    }

    static func apply(_ orientation: ReaderOrientation) {
        guard isSupported, let scene else { return }
        let current = scene.effectiveGeometry.interfaceOrientation
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        guard let locked = orientation.mask(current: current, isPad: isPad) else {
            restore()
            return
        }
        guard locked != mask else { return }
        mask = locked
        update(scene)
    }

    /// Back to rotating freely (leaving the reader).
    static func restore() {
        guard mask != .all else { return }
        mask = .all
        if let scene {
            update(scene)
        }
    }

    /// The player's full screen: asks for `locked` on every device (an iPad in a resizable window too, which may
    /// refuse) and reports whether the scene refused.
    static func force(_ locked: UIInterfaceOrientationMask, refused: @escaping @MainActor (Bool) -> Void) {
        guard let scene else {
            refused(true)
            return
        }
        mask = locked
        update(scene, done: refused)
    }

    /// The foreground window is wider than tall.
    static var windowIsLandscape: Bool {
        guard let bounds = scene?.coordinateSpace.bounds else { return false }
        return bounds.width > bounds.height
    }

    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static func update(_ scene: UIWindowScene, done: (@MainActor (Bool) -> Void)? = nil) {
        // The presented full screen cover (the player) decides as much as the root does.
        for window in scene.windows {
            var controller = window.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
        }
        // Refused (an iPad in a resizable window, an unsupported orientation): stay as is. The handler only runs on
        // a refusal, so success is reported after a moment without one. UIKit calls it off the main queue, so it is
        // `@Sendable` (not main actor isolated, which would trap).
        let refusal = RefusalFlag()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { @Sendable _ in
            Task { @MainActor in refusal.refused = true }
        }
        guard let done else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            done(refusal.refused)
        }
    }

    @MainActor
    private final class RefusalFlag {
        var refused = false
    }
}

/// Reports the reader's rotation lock to UIKit.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _: UIApplication,
        supportedInterfaceOrientationsFor _: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
