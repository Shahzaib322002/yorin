import Foundation
import MangaData
import Testing
import YorinAccount
@testable import Tachiyomi

@MainActor
struct SetupSyncAppTests {
    private func defaults() -> UserDefaults {
        let name = "setup-sync-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func sourceSettingsAreReadPerSourceWithoutSecrets() {
        let defaults = defaults()
        defaults.set(true, forKey: "source_123_show_nsfw")
        defaults.set("en", forKey: "source_123_lang")
        defaults.set(["b", "a"], forKey: "source_123_genres")
        defaults.set("hunter2", forKey: "source_123_account_password")
        defaults.set("x", forKey: "source_123_apiKey")
        defaults.set("en", forKey: "source_languages")
        defaults.set("1", forKey: "source_health_records")
        let settings = AppSetupDevice.sourceSettings(defaults: defaults)
        #expect(settings.keys.sorted() == ["123"])
        #expect(settings["123"]?["show_nsfw"] == .bool(true))
        #expect(settings["123"]?["genres"] == .array([.string("a"), .string("b")]))
        #expect(settings["123"]?["account_password"] == nil)
        #expect(settings["123"]?["apiKey"] == nil)
    }

    @Test func mediaSettingsDropAnythingSecret() {
        let defaults = defaults()
        defaults.set(#"{"quality":"1080p","api_token":"abc"}"#, forKey: "media.settings.42")
        let settings = AppSetupDevice.mediaSettings(sourceID: 42, defaults: defaults)
        #expect(settings == ["quality": .string("1080p")])
    }

    @Test func theSettingIsOnByDefaultAndRemembered() {
        let defaults = defaults()
        let first = SetupSyncController(defaults: defaults, mirrorURL: nil)
        #expect(first.enabled)
        first.enabled = false
        #expect(!SetupSyncController(defaults: defaults, mirrorURL: nil).enabled)
    }

    @Test func statusReadsTheOverview() async {
        let controller = SetupSyncController(defaults: defaults(), mirrorURL: nil)
        await controller.mirror.debugFill(SetupDebugSeed.sample())
        await controller.refresh()
        let status = controller.status
        #expect(status.ready == 14)
        #expect(status.total == 17)
        #expect(status.needsYou == 2)
        #expect(status.failed == 1)
        #expect(status.notOnThisDevice == 7)
        #expect(status.subtitle == "14 of 17 set up · 2 need you · 1 failed")
    }

    @Test func theSheetOpensFromTheStatus() {
        let controller = SetupSyncController(defaults: defaults(), mirrorURL: nil)
        #expect(!controller.isSheetOpen)
        controller.status.openSheet()
        #expect(controller.isSheetOpen)
    }
}
