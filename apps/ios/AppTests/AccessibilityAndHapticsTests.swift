import Foundation
import SwiftUI
import Testing
@testable import Tachiyomi

@MainActor
private final class RecordingPlayer: HapticPlaying {
    var played: [HapticEvent] = []

    func play(_ event: HapticEvent) {
        played.append(event)
    }
}

@MainActor
struct HapticsTests {
    private func defaults() -> UserDefaults {
        let name = "haptics-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func hapticsAreOnByDefault() {
        #expect(HapticsSettings(defaults: defaults()).isEnabled)
    }

    @Test func theSettingIsStored() {
        let store = defaults()
        let settings = HapticsSettings(defaults: store)
        settings.isEnabled = false
        #expect(HapticsSettings(defaults: store).isEnabled == false)
        #expect(store.bool(forKey: HapticsSettings.key) == false)
    }

    @Test func eventsPlayWhileEnabled() {
        let player = RecordingPlayer()
        let haptics = Haptics(settings: HapticsSettings(defaults: defaults()), player: player)
        haptics.play(.success)
        haptics.play(.toggle)
        #expect(player.played == [.success, .toggle])
    }

    @Test func turningHapticsOffSilencesEverything() {
        let player = RecordingPlayer()
        let settings = HapticsSettings(defaults: defaults())
        let haptics = Haptics(settings: settings, player: player)
        settings.isEnabled = false
        for event in HapticEvent.allCases {
            haptics.play(event)
        }
        #expect(player.played.isEmpty)
        #expect(!haptics.isEnabled)
        settings.isEnabled = true
        haptics.play(.selection)
        #expect(player.played == [.selection])
    }

    @Test func trackerSyncFeedbackFollowsFailures() {
        #expect(Haptics.event(forSyncFailures: 0) == .success)
        #expect(Haptics.event(forSyncFailures: 2) == .failure)
    }

    @Test func eventsMapToSystemFeedback() {
        #expect(HapticEvent.success.feedback == .success)
        #expect(HapticEvent.failure.feedback == .error)
        #expect(HapticEvent.selection.feedback == .selection)
    }
}

@MainActor
struct AccessibilityTextTests {
    @Test func joinSkipsEmptyParts() {
        #expect(AccessibilityText.join(["Berserk", nil, "", "  ", "12 unread"]) == "Berserk, 12 unread")
        #expect(AccessibilityText.join([]).isEmpty)
    }

    @Test func countsUseTheRightNoun() {
        #expect(AccessibilityText.count(1, "chapter") == "1 chapter")
        #expect(AccessibilityText.count(3, "chapter") == "3 chapters")
        #expect(AccessibilityText.count(2, "series", "series") == "2 series")
    }

    @Test func coverSaysTitleAndBadges() {
        #expect(AccessibilityText.cover(title: "Berserk") == "Berserk")
        #expect(
            AccessibilityText.cover(title: "Berserk", unread: 12, downloadedMark: true)
                == "Berserk, 12 unread, downloaded"
        )
        #expect(
            AccessibilityText.cover(title: "Blame!", unread: 4, showUnread: false, downloaded: 3, local: true)
                == "Blame!, 3 downloaded, local"
        )
        #expect(AccessibilityText.cover(title: "Dorohedoro", inLibrary: true) == "Dorohedoro, in library")
    }

    @Test func coverBadgesFollowTheUnreadSetting() {
        let counted = CoverBadges(unread: 5, showUnread: .count, downloadedMark: true)
        #expect(counted.spokenLabel(title: "Vagabond") == "Vagabond, 5 unread, downloaded")
        let hidden = CoverBadges(unread: 5, showUnread: .hidden)
        #expect(hidden.spokenLabel(title: "Vagabond") == "Vagabond")
    }

    @Test func chapterSaysReadStateOutLoud() {
        #expect(AccessibilityText.chapter(title: "Chapter 1", read: true, bookmarked: false) == "Chapter 1, read")
        #expect(
            AccessibilityText.chapter(
                title: "Chapter 2",
                read: false,
                bookmarked: true,
                details: ["3 pages left"],
                download: .downloaded
            ) == "Chapter 2, unread, bookmarked, 3 pages left, downloaded"
        )
        #expect(
            AccessibilityText.chapter(title: "Ch. 3", read: false, bookmarked: false, download: .downloading(0.42))
                == "Ch. 3, unread, downloading, 42 percent"
        )
    }

    @Test func downloadActionsNameWhatTheyDo() {
        #expect(DownloadIndicator.none.actionTitle == "Download")
        #expect(DownloadIndicator.failed.actionTitle == "Download")
        #expect(DownloadIndicator.queued.actionTitle == "Cancel download")
        #expect(DownloadIndicator.downloading(0.5).actionTitle == "Cancel download")
        #expect(DownloadIndicator.downloaded.actionTitle == "Delete download")
        #expect(DownloadIndicator.none.spoken == nil)
    }

    @Test func chartSummaryReadsEverySlice() {
        let slices = [
            LibraryStatsSummary.Slice(name: "Ongoing", count: 12),
            LibraryStatsSummary.Slice(name: "Completed", count: 1),
        ]
        #expect(StatsView.spokenSummary(slices) == "Ongoing, 12 series; Completed, 1 series")
    }

    @Test func reduceMotionSwapsAnimationsForAFade() {
        #expect(Motion.gated(Motion.bouncy, reduceMotion: false) == Motion.bouncy)
        #expect(Motion.gated(Motion.bouncy, reduceMotion: true) != Motion.bouncy)
    }
}
