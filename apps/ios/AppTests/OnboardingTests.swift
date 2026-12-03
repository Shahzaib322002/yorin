import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

@MainActor
struct OnboardingTests {
    private let normalLaunch = Onboarding.Launch(arguments: ["Tachiyomi"], environment: [:])

    @Test func firstLaunchWaitsForTheLibraryBeforeDeciding() {
        #expect(Onboarding.initialPhase(completed: false, launch: normalLaunch) == .undecided)
    }

    @Test func completedOnboardingStaysHidden() {
        #expect(Onboarding.initialPhase(completed: true, launch: normalLaunch) == .hidden)
    }

    @Test func sNeverSeeOnboarding() {
        let uiTest = Onboarding.Launch(arguments: ["Tachiyomi", "-uitest-reset"], environment: [:])
        #expect(uiTest.isTesting)
        #expect(Onboarding.initialPhase(completed: false, launch: uiTest) == .hidden)
        let unitTest = Onboarding.Launch(arguments: [], environment: ["XCTestConfigurationFilePath": "/tmp/x"])
        #expect(Onboarding.initialPhase(completed: false, launch: unitTest) == .hidden)
    }

    @Test func launchArgumentForcesOnboarding() {
        let forced = Onboarding.Launch(arguments: ["-uitest-reset", "-show-onboarding"], environment: [:])
        #expect(Onboarding.initialPhase(completed: true, launch: forced) == .showing)
    }

    @Test func existingUsersSkipOnboarding() {
        #expect(Onboarding.shouldShow(libraryCount: 0, installedSourceCount: 0))
        #expect(!Onboarding.shouldShow(libraryCount: 3, installedSourceCount: 0))
        #expect(!Onboarding.shouldShow(libraryCount: 0, installedSourceCount: 1))
        #expect(!Onboarding.shouldShow(libraryCount: 12, installedSourceCount: 4))
    }

    @Test func emptyAppShowsOnboardingAndFinishingPersists() async throws {
        let suite = "tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let onboarding = Onboarding(defaults: defaults, launch: normalLaunch)
        #expect(onboarding.phase == .undecided)
        await onboarding.evaluate(app: AppModel.preview())
        #expect(onboarding.phase == .showing)
        #expect(!onboarding.isCompleted)
        onboarding.finish()
        #expect(onboarding.phase == .hidden)
        #expect(Onboarding(defaults: defaults, launch: normalLaunch).phase == .hidden)
        // Settings → About can open it again.
        onboarding.present()
        #expect(onboarding.phase == .showing)
    }

    @Test func upgradingUserIsMarkedCompleted() async throws {
        let suite = "tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppModel.preview()
        let manga = try await app.database.networkToLocalManga(SManga(url: "/m/1", title: "Existing"), source: 1)
        try await app.database.setFavorite(mangaID: #require(manga.id), true)
        let onboarding = Onboarding(defaults: defaults, launch: normalLaunch)
        await onboarding.evaluate(app: app)
        #expect(onboarding.phase == .hidden)
        #expect(onboarding.isCompleted)
    }
}
