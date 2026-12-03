import Observation
import SwiftUI
import UIKit

/// The app's haptic moments, kept to a small vocabulary so the same kind of action always
/// feels the same.
enum HapticEvent: Equatable, CaseIterable {
    /// A value stepped: slider ticks, picking a page, collapsing a category.
    case selection
    /// A small state change on one item: read, unread, bookmark.
    case toggle
    /// A gesture took hold: pull to refresh starting, a long press.
    case press
    /// Something finished well: added to the library, a chapter finished, a download done.
    case success
    /// Something worth a second look, but not a failure.
    case warning
    /// Something failed: a tracker could not be updated.
    case failure

    /// The SwiftUI equivalent, for `.sensoryFeedback`.
    var feedback: SensoryFeedback {
        switch self {
        case .selection: .selection
        case .toggle: .impact(weight: .light)
        case .press: .impact(weight: .medium)
        case .success: .success
        case .warning: .warning
        case .failure: .error
        }
    }
}

/// The Haptics setting (Settings → General), in its own small store as `AppPreferences` is full.
@MainActor
@Observable
final class HapticsSettings {
    static let shared = HapticsSettings()

    static let key = "haptics_enabled"

    @ObservationIgnored private let defaults: UserDefaults

    /// Whether the app plays haptics at all. On by default; system-wide settings still apply.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.key) as? Bool ?? true
    }
}

/// Something that turns a `HapticEvent` into a vibration; replaced in tests.
@MainActor
protocol HapticPlaying {
    func play(_ event: HapticEvent)
}

/// UIKit's feedback generators.
@MainActor
struct SystemHapticPlayer: HapticPlaying {
    func play(_ event: HapticEvent) {
        switch event {
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .toggle: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .press: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .failure: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

/// Plays haptics when the setting allows. Use `Haptics.play(_:)` from actions, and the
/// `.haptic(_:trigger:)` modifier for feedback tied to a changing value.
@MainActor
struct Haptics {
    static var shared = Haptics()

    var settings: HapticsSettings = .shared
    var player: any HapticPlaying = SystemHapticPlayer()

    /// Whether `event` would be played now.
    var isEnabled: Bool {
        settings.isEnabled
    }

    func play(_ event: HapticEvent) {
        guard isEnabled else { return }
        player.play(event)
    }

    static func play(_ event: HapticEvent) {
        shared.play(event)
    }

    /// The feedback for a tracker sync: success, or failure if any tracker could not be updated.
    static func event(forSyncFailures failures: Int) -> HapticEvent {
        failures > 0 ? .failure : .success
    }
}

extension View {
    /// Plays `event` when `trigger` changes, if haptics are on and `condition` allows it.
    func haptic(
        _ event: HapticEvent,
        trigger: some Equatable,
        condition: @escaping @MainActor () -> Bool = { true }
    ) -> some View {
        sensoryFeedback(event.feedback, trigger: trigger) { _, _ in
            MainActor.assumeIsolated { Haptics.shared.isEnabled && condition() }
        }
    }
}
