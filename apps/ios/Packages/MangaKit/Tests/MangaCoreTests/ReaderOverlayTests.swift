import Testing
@testable import MangaCore

struct ReaderOverlayTests {
    @Test func defaultShortcuts() {
        let map = ReaderShortcutMap.defaults
        #expect(map[.longPress] == .stylisedScreenshot)
        #expect(map[.doubleTap] == .bookmarkPage)
        #expect(map[.swipeRight] == .nextChapter)
        #expect(map[.swipeLeft] == .autoScroll)
        #expect(map.gesture(for: .autoScroll) == .swipeLeft)
        #expect(map.gesture(for: .sharePage) == nil)
    }

    @Test func storedShortcutsRoundTripAndIgnoreUnknowns() {
        var map = ReaderShortcutMap.defaults
        map[.doubleTap] = .sharePage
        #expect(ReaderShortcutMap(rawValues: map.rawValues) == map)
        let loaded = ReaderShortcutMap(rawValues: ["longPress": "bogus", "nope": "chapters", "swipeLeft": "none"])
        #expect(loaded[.longPress] == .stylisedScreenshot)
        #expect(loaded[.swipeLeft] == ReaderShortcutAction.none)
    }

    @Test func swipeNeedsHorizontalDistance() {
        #expect(ReaderShortcutGesture.swipe(translationX: 40, translationY: 5) == .swipeRight)
        #expect(ReaderShortcutGesture.swipe(translationX: -40, translationY: 5) == .swipeLeft)
        #expect(ReaderShortcutGesture.swipe(translationX: 10, translationY: 0) == nil)
        #expect(ReaderShortcutGesture.swipe(translationX: 30, translationY: 50) == nil)
    }

    @Test func visibilityFollowsToggleAndStyle() {
        var visibility = ReaderOverlayVisibility()
        #expect(visibility.shows(.pageSlider, in: .minimal, pageCount: 12))
        #expect(!visibility.shows(.pageSlider, in: .minimal, pageCount: 1))
        // Regular has no rotation lock or crop button.
        #expect(!visibility.shows(.rotationLock, in: .regular))
        #expect(visibility.shows(.rotationLock, in: .minimal))
        visibility.cropBorders = true
        #expect(!visibility.shows(.cropBorders, in: .regular))
        #expect(visibility.shows(.cropBorders, in: .minimal))
        visibility.chapterButtons = false
        #expect(!visibility.shows(.chapterButtons, in: .regular))
        #expect(!visibility.shows(.pageNumber, in: .regular))
    }

    @Test func actionsApplyOnlyWhereTheyCan() {
        #expect(!ReaderShortcutAction.longScreenshot.isAvailable(longStrip: false, hasPage: true))
        #expect(ReaderShortcutAction.longScreenshot.isAvailable(longStrip: true, hasPage: false))
        #expect(!ReaderShortcutAction.sharePage.isAvailable(longStrip: true, hasPage: false))
        #expect(ReaderShortcutAction.sleepTimer.isAvailable(longStrip: false, hasPage: false))
        #expect(ReaderShortcutAction.menuActions.count == 10)
    }

    @Test func dragHideSetting() {
        #expect(ReaderTapDecision.dragHidesMenu(distance: 30, menuVisible: true, hideWhenScrolling: true))
        #expect(!ReaderTapDecision.dragHidesMenu(distance: 30, menuVisible: true, hideWhenScrolling: false))
        #expect(!ReaderTapDecision.dragHidesMenu(distance: 3, menuVisible: true, hideWhenScrolling: true))
    }
}

struct ReaderMinimalTests {
    @Test func buttonListIsCappedAtThree() {
        let list = ReaderMinimalButton.list(rawValues: ["rotationLock", "cropBorders", "bookmarkChapter", "sharePage"])
        #expect(list == [.rotationLock, .cropBorders, .bookmarkChapter])
    }

    @Test func unknownAndRepeatedIdsAreDropped() {
        let list = ReaderMinimalButton.list(rawValues: ["nope", "sharePage", "sharePage", "none", "savePage"])
        #expect(list == [.sharePage, .savePage])
        #expect(ReaderMinimalButton.list(rawValues: []).isEmpty)
    }

    @Test func migrationFollowsTheVisibilityToggles() {
        func migrated(_ lock: Bool, _ crop: Bool, _ supported: Bool = true) -> [ReaderMinimalButton] {
            ReaderMinimalButton.migrated(
                showRotationLock: lock,
                showCropBorders: crop,
                rotationLockSupported: supported
            )
        }
        #expect(migrated(true, false) == [.rotationLock])
        #expect(migrated(true, true) == [.rotationLock, .cropBorders])
        #expect(migrated(false, true) == [.cropBorders])
        #expect(migrated(false, false).isEmpty)
        #expect(migrated(true, true, false) == [.cropBorders])
    }

    @Test func buttonAvailabilityFollowsTheShortcutAction() {
        #expect(!ReaderMinimalButton.longScreenshot.isAvailable(longStrip: false, hasPage: true))
        #expect(ReaderMinimalButton.longScreenshot.isAvailable(longStrip: true, hasPage: true))
        #expect(!ReaderMinimalButton.sharePage.isAvailable(longStrip: false, hasPage: false))
        #expect(ReaderMinimalButton.bookmarkChapter.isAvailable(longStrip: false, hasPage: false))
        #expect(ReaderMinimalButton.rotationLock.isAvailable(longStrip: false, hasPage: false))
    }

    @Test func buttonIdsMatchShortcutRawValues() {
        for button in ReaderMinimalButton.allCases {
            if let action = button.shortcutAction {
                #expect(action.rawValue == button.rawValue)
            }
        }
    }

    @Test func settingsFallBackToTodaysLayout() {
        #expect(ReaderMinimalSliderSide(stored: nil) == .left)
        #expect(ReaderMinimalSliderSide(stored: "bottom") == .bottom)
        #expect(ReaderMinimalSliderSide(stored: "x") == .left)
        #expect(ReaderMinimalSliderPlacement(stored: "high") == .high)
        #expect(ReaderMinimalSliderPlacement(stored: nil) == .low)
    }

    @Test func buttonsSideFollowsTheSliderUntilChosen() {
        #expect(ReaderMinimalButtonsSide.standard(sliderSide: .left) == .right)
        #expect(ReaderMinimalButtonsSide.standard(sliderSide: .bottom) == .right)
        #expect(ReaderMinimalButtonsSide.standard(sliderSide: .right) == .left)
        #expect(ReaderMinimalButtonsSide.resolved(stored: nil, sliderSide: .right) == .left)
        #expect(ReaderMinimalButtonsSide.resolved(stored: "junk", sliderSide: .left) == .right)
        #expect(ReaderMinimalButtonsSide.resolved(stored: "left", sliderSide: .left) == .left)
        #expect(ReaderMinimalButtonsSide.resolved(stored: "right", sliderSide: .right) == .right)
        #expect(ReaderMinimalButtonsSide.left.sharesEdge(with: .left))
        #expect(ReaderMinimalButtonsSide.left.sharesEdge(with: .bottom))
        #expect(!ReaderMinimalButtonsSide.right.sharesEdge(with: .bottom))
        #expect(!ReaderMinimalButtonsSide.right.sharesEdge(with: .left))
    }

    @Test func placementFractionsIncludeLowerMiddle() {
        #expect(ReaderMinimalSliderPlacement.allCases == [.low, .lowerMiddle, .middle, .high])
        #expect(ReaderMinimalSliderPlacement.lowerMiddle.rawValue == "lowerMiddle")
        #expect(ReaderMinimalSliderPlacement(stored: "lowerMiddle") == .lowerMiddle)
        let fractions = ReaderMinimalSliderPlacement.allCases.map(\.fraction)
        #expect(fractions == [0, 0.25, 0.5, 1])
        #expect(fractions[1] == (fractions[0] + fractions[2]) / 2)
        #expect(ReaderMinimalLayout.topOffset(free: 400, length: 200, fraction: 0.25) == 150)
        #expect(ReaderMinimalLayout.topOffset(free: 100, length: 200, fraction: 0.5) == 0)
    }

    @Test func stackedSliderShrinksBelowTheButtons() {
        #expect(ReaderMinimalLayout.buttonsHeight(buttonCount: 3) == 200)
        let alone = ReaderMinimalLayout.sliderHeight(
            container: 500, showsChapters: true, bottomSlider: false, stackedButtonsHeight: 0
        )
        let stacked = ReaderMinimalLayout.sliderHeight(
            container: 500, showsChapters: true, bottomSlider: false,
            stackedButtonsHeight: ReaderMinimalLayout.buttonsHeight(buttonCount: 3)
        )
        #expect(alone == 110)
        #expect(stacked < alone)
        #expect(ReaderMinimalLayout.sliderHeight(
            container: 300, showsChapters: true, bottomSlider: false, stackedButtonsHeight: 200
        ) == 60)
    }

    @Test func bottomSliderRunsRightToLeftInRTL() {
        #expect(ReaderMinimalSlider.page(at: 0, width: 222, count: 11, rightToLeft: false) == 0)
        #expect(ReaderMinimalSlider.page(at: 222, width: 222, count: 11, rightToLeft: false) == 10)
        #expect(ReaderMinimalSlider.page(at: 0, width: 222, count: 11, rightToLeft: true) == 10)
        #expect(ReaderMinimalSlider.page(at: 222, width: 222, count: 11, rightToLeft: true) == 0)
        #expect(ReaderMinimalSlider.page(at: 111, width: 222, count: 11, rightToLeft: true) == 5)
        #expect(ReaderMinimalSlider.page(at: 50, width: 222, count: 1, rightToLeft: true) == 0)
        #expect(ReaderMinimalSlider.fraction(of: 5, count: 11) == 0.5)
    }
}
