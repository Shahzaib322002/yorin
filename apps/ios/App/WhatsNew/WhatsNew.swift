import Foundation
import Observation

/// Whether the "What's new" sheet shows: once per release notes ID, after onboarding has
/// settled, never on a fresh install (its welcome screens already introduce the app) and never
/// under UI or unit tests.
@MainActor
@Observable
final class WhatsNew {
    static let shared = WhatsNew()
    static let lastSeenKey = "whats_new_last_seen"

    /// The notes on show, or nil.
    var presented: ReleaseNotes?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let launch: Onboarding.Launch
    @ObservationIgnored private let latest: ReleaseNotes
    /// Set when the welcome screens show this launch: a new user, who doesn't need the notes.
    @ObservationIgnored private var onboardingShown = false
    @ObservationIgnored private var decided = false

    init(defaults: UserDefaults = .standard, launch: Onboarding.Launch = .current, latest: ReleaseNotes = .latest) {
        self.defaults = defaults
        self.launch = launch
        self.latest = latest
    }

    var lastSeenID: String? {
        defaults.string(forKey: Self.lastSeenKey)
    }

    enum Decision: Equatable {
        /// Show the notes (and mark them seen).
        case show
        /// Don't show, but mark the notes seen so they never show later.
        case markSeen
        /// Don't show and leave the stored ID alone.
        case nothing
    }

    /// The show-once rule; pure, for tests.
    nonisolated static func decide(
        latestID: String,
        lastSeenID: String?,
        onboardingShown: Bool,
        isTesting: Bool
    ) -> Decision {
        if isTesting {
            return .nothing
        }
        if lastSeenID == latestID {
            return .nothing
        }
        // A fresh install sees the welcome screens instead; someone upgrading (no ID stored
        // yet, or an older one) gets the notes.
        return onboardingShown ? .markSeen : .show
    }

    /// Follows onboarding: called as its phase changes. Decides once, when it's hidden.
    func onboardingChanged(to phase: Onboarding.Phase) {
        switch phase {
        case .showing:
            onboardingShown = true
        case .undecided:
            break
        case .hidden:
            guard !decided else { return }
            decided = true
            switch Self.decide(
                latestID: latest.id,
                lastSeenID: lastSeenID,
                onboardingShown: onboardingShown,
                isTesting: launch.isTesting
            ) {
            case .show:
                markSeen()
                presented = latest
            case .markSeen:
                markSeen()
            case .nothing:
                break
            }
        }
    }

    /// Opens the latest notes again (Settings → About).
    func present() {
        presented = latest
    }

    private func markSeen() {
        defaults.set(latest.id, forKey: Self.lastSeenKey)
    }
}
