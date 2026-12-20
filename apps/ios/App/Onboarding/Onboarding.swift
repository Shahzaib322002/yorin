import Foundation
import Observation

/// First-launch onboarding: whether the welcome screens show, and the flag that keeps them from
/// showing twice. The flag lives in its own key rather than in `AppPreferences`.
@MainActor
@Observable
final class Onboarding {
    enum Phase: Equatable {
        /// Not known yet: the library and installed sources are still loading.
        case undecided
        case showing
        case hidden
    }

    /// How the app was launched, for the parts of the decision that don't depend on the library.
    struct Launch {
        var arguments: [String]
        var environment: [String: String]

        static var current: Launch {
            Launch(arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment)
        }

        /// UI tests (`-uitest-reset`), the player launcher (`-uitest-player`), Movies & TV screenshots (`-uitest-tv`),
        /// Novels screenshots (`-uitest-novels`)
        /// and unit tests (the app as a test host) never see onboarding or What's new, whose sheet would otherwise take
        /// the launcher's presentation.
        var isTesting: Bool {
            arguments.contains("-uitest-reset") || arguments.contains("-uitest-player")
                || arguments.contains("-uitest-tv") || arguments.contains("-uitest-browse")
                || arguments.contains("-uitest-search") || arguments.contains("-uitest-servers")
                || arguments.contains("-uitest-yorin-server")
                || environment["XCTestConfigurationFilePath"] != nil
                || arguments.contains("-uitest-reader-ui") || arguments.contains("-uitest-novels") || arguments
                .contains("-uitest-media-download") || arguments
                .contains("-uitest-video-downloads")
        }

        /// `-show-onboarding` shows it regardless, for screenshots and UI tests of the flow itself.
        var forcesOnboarding: Bool {
            arguments.contains("-show-onboarding")
        }
    }

    static let shared = Onboarding()
    static let completedKey = "onboarding_completed"

    private(set) var phase: Phase
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, launch: Launch = .current) {
        self.defaults = defaults
        phase = Self.initialPhase(completed: defaults.bool(forKey: Self.completedKey), launch: launch)
    }

    var isCompleted: Bool {
        defaults.bool(forKey: Self.completedKey)
    }

    // MARK: Decision

    /// What can be decided at launch, before the library has loaded.
    static func initialPhase(completed: Bool, launch: Launch) -> Phase {
        if launch.forcesOnboarding {
            return .showing
        }
        if completed || launch.isTesting {
            return .hidden
        }
        return .undecided
    }

    /// People upgrading from a version without onboarding already have manga or sources: they
    /// skip it (they can still open it from Settings → About).
    static func shouldShow(libraryCount: Int, installedSourceCount: Int) -> Bool {
        libraryCount == 0 && installedSourceCount == 0
    }

    /// Settles an undecided launch once the app has loaded its sources (`AppModel.start`).
    func evaluate(app: AppModel) async {
        guard phase == .undecided else { return }
        // A library that could not be opened looks empty; don't greet an existing user then.
        guard app.startupError == nil else {
            phase = .hidden
            return
        }
        let libraryCount = await (try? app.database.library().count) ?? 0
        if Self.shouldShow(libraryCount: libraryCount, installedSourceCount: app.sources.count) {
            phase = .showing
        } else {
            markCompleted()
            phase = .hidden
        }
    }

    // MARK: Actions

    /// Opens the welcome screens again (Settings → About).
    func present() {
        phase = .showing
    }

    func finish() {
        markCompleted()
        phase = .hidden
    }

    private func markCompleted() {
        defaults.set(true, forKey: Self.completedKey)
    }
}
