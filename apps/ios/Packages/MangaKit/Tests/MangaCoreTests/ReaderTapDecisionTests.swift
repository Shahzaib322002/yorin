import Testing
@testable import MangaCore

struct ReaderTapDecisionTests {
    @Test(arguments: [-1, 0, 1])
    func stoppingAScrollOnlyStops(step: Int) {
        #expect(ReaderTapDecision.decide(wasScrolling: true, step: step) == .ignore)
        #expect(ReaderTapDecision.decide(wasScrolling: true, step: step, quickSettingsVisible: true) == .ignore)
    }

    @Test
    func centreTogglesMenu() {
        #expect(ReaderTapDecision.decide(wasScrolling: false, step: 0) == .toggleMenu)
    }

    @Test
    func sidesNavigate() {
        #expect(ReaderTapDecision.decide(wasScrolling: false, step: 1) == .navigate(step: 1))
        #expect(ReaderTapDecision.decide(wasScrolling: false, step: -1) == .navigate(step: -1))
    }

    @Test
    func quickSettingsCloseFirst() {
        #expect(ReaderTapDecision.decide(wasScrolling: false, step: 0, quickSettingsVisible: true)
            == .hideQuickSettings)
    }

    @Test
    func menuChangesAreDebounced() {
        #expect(!ReaderTapDecision.allowsMenuChange(elapsed: 0.05))
        #expect(ReaderTapDecision.allowsMenuChange(elapsed: 0.5))
    }

    @Test
    func dragHidesOnlyAnOpenMenuPastTheThreshold() {
        #expect(!ReaderTapDecision.dragHidesMenu(distance: 4, menuVisible: true))
        #expect(ReaderTapDecision.dragHidesMenu(distance: 30, menuVisible: true))
        #expect(!ReaderTapDecision.dragHidesMenu(distance: 30, menuVisible: false))
    }
}
