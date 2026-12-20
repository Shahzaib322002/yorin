import MangaCore
import MangaData
import SwiftUI

/// J2K's reader: the viewer for the manga's reading mode, tap zones, the menu (title bar,
/// chapter buttons, page slider, quick settings) and the page number.
struct ReaderView: View {
    let mangaID: Int64
    let chapterID: Int64

    @Environment(AppModel.self) var app
    @Environment(AppPreferences.self) var preferences
    @Environment(\.dismiss) var dismiss
    @Environment(\.navigate) var navigate
    @Environment(\.palette) var palette
    @Environment(\.displayScale) var displayScale
    @State var model: ReaderModel
    @State var position: String?
    @State var menuVisible = false
    @State var showingSettings = false
    @State var showingQuickSettings = false
    @State var showingChapters = false
    @State var showingShortcuts = false
    @State var shortcutsPage = ShortcutsPage.main
    @State var settingsTab = ReaderSettingsTab.reading
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @State var sliderValue = 0.0
    /// While the page slider is held, pages follow it without animating.
    @State var sliderEditing = false
    @State var scroller = StripScroller()
    /// What the pages were doing when a touch began, and drags on them.
    @State var touch = ReaderTouchState()
    /// When the menu last changed, so one tap never shows it and hides it again.
    @State var menuChange = MenuChangeClock()
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var autoScroll = ReaderAutoScroll()
    @State private var tapZonesVisible = false
    /// Bumped every time the tap zones are shown, so only the latest showing hides them.
    @State private var tapZonesShowing = 0
    /// Set once the chapter has opened, so settling the manga's reading mode is not a "change".
    @State private var started = false
    @State var capture = ReaderCapture()
    /// The reader's size, for J2K's automatic page layout (two pages on wide windows).
    @State var viewSize: CGSize = .zero
    @State var sleepTimer = ReaderSleepTimer()
    /// The whole reader's width, pages and side panel, for the panel's limits.
    @State var totalWidth: CGFloat = 0
    @State var panelWidth = CGFloat(ReaderSettings.shared.sidePanelWidth)

    init(mangaID: Int64, chapterID: Int64) {
        self.mangaID = mangaID
        self.chapterID = chapterID
        _model = State(initialValue: ReaderModel(mangaID: mangaID))
    }

    var body: some View {
        HStack(spacing: 0) {
            pages
            if showsPanel {
                ReaderPanelDivider(width: panelWidth, total: totalWidth) { panelWidth = $0 } commit: {
                    ReaderSettings.shared.sidePanelWidth = Double(panelWidth)
                }
                sidePanel.frame(width: ReaderPanelLayout.clampedWidth(panelWidth, total: totalWidth))
                    .transition(.move(edge: .trailing))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { totalWidth = $0 }
        .animation(.easeInOut(duration: 0.25), value: showsPanel)
        .modifier(ReaderSleepGuard(
            timer: sleepTimer,
            autoScroll: autoScroll,
            webtoon: model.readingMode.isWebtoon,
            keepScreenOn: preferences.keepScreenOn,
            chapterEnds: model.chapterEndsReached
        ))
        .modifier(PageBookmarkLayer(model: model))
        .modifier(ReaderCaptureLayer(capture: capture, model: model, context: captureContext))
        .readerKeyCommands(
            rightToLeft: model.readingMode == .rightToLeft,
            step: keyStep,
            chapter: openAdjacentChapter
        ) { dismiss() }
        .readerChrome()
        .background(ReaderTouchProbe(state: touch))
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .statusBarHidden(!menuVisible)
        .persistentSystemOverlays(menuVisible ? .automatic : .hidden)
        .sheet(isPresented: $showingSettings) {
            ReaderSettingsSheet(model: model, tab: $settingsTab).presentationDetents([.medium, .large])
                .formSheetSizing()
        }
        .sheet(isPresented: $showingChapters) {
            ReaderChapterList(model: model) { chapter in
                showingChapters = false
                Task { await model.open(chapter, app: app) }
            }
            .presentationDetents([.medium, .large]).formSheetSizing()
        }
        .modifier(ReaderPositionTracking(
            model: model,
            app: app,
            position: $position,
            sliderValue: $sliderValue,
            sliderEditing: sliderEditing
        ))
        // J2K shows the tap zones again whenever their layout changes.
        .onChange(of: navigation) {
            if started {
                showTapZones()
            }
        }
        .onChange(of: preferences.invertTapping) {
            if started {
                showTapZones()
            }
        }
        .readerHandoff(manga: model.manga, chapter: model.currentChapter, page: model.currentPageIndex)
        .overlay(alignment: .bottom) { PlanNudgeCard(model: model) }
        // The reading lock asks for the PIN when a chapter opens after the goal is met, never mid-chapter.
        .readingLock(chapter: model.currentChapter?.id ?? chapterID)
        .task(id: model.toast) {
            guard let toast = model.toast else { return }
            AccessibilityNotification.Announcement(toast).post()
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 5 : 2.5))
            model.toast = nil
        }
        .task {
            if model.items.isEmpty {
                await model.start(chapterID: chapterID, app: app, preferences: preferences)
                if position == nil {
                    position = model.items.first?.id
                }
                started = true
                showTapZonesOnOpen()
                #if DEBUG
                    // The Reading plan's nudge, from today's real reading (see HabitsDebugSeed).
                    if ProcessInfo.processInfo.arguments.contains(HabitsDebugSeed.nudgeArgument) {
                        await HabitPlan.shared.refresh(app: app)
                        model.nudge = HabitPlan.shared.nudge(for: model.manga)
                    }
                    // For screenshots: -uitest-reader-menu / -shortcuts / -interface.
                    let arguments = ProcessInfo.processInfo.arguments
                    if arguments.contains("-uitest-reader-menu") || arguments.contains("-uitest-reader-shortcuts") {
                        menuVisible = true
                        showingShortcuts = arguments.contains("-uitest-reader-shortcuts")
                    }
                    if arguments.contains("-uitest-reader-interface") {
                        settingsTab = .interface
                        showingSettings = true
                    }
                #endif
            }
        }
        .onChange(of: preferences.defaultReadingMode) { model.defaultReadingModeChanged(preferences) }
        // Pages are decoded at the size they are shown; rotation, padding and mode change it.
        .onChange(of: pageDecodeTarget, initial: true) { _, target in model.setDecodeTarget(target) }
        // Auto-scroll stops whenever something covers the pages.
        .onChange(of: menuVisible) { _, visible in
            if !visible {
                showingShortcuts = false
            }
        }
        .onChange(of: menuVisible || showingQuickSettings || showingSettings || showingChapters) { _, covered in
            if covered {
                autoScroll.pause()
            }
        }
        .modifier(ReaderSession(model: model, app: app, autoScroll: autoScroll))
        .onAppear {
            wireTouch()
            UIApplication.shared.isIdleTimerDisabled = preferences.keepScreenOn
            autoScroll.strip = scroller
            #if DEBUG
                StripFrameMonitor.startIfRequested(scroller: scroller)
            #endif
            autoScroll.turnPage = autoTurn
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains(ReaderDebugSeed.sleepArgument) {
                    sleepTimer.startForUITest()
                }
            #endif
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.pauseReadingClock()
            model.closePresence(app: app)
            Task { await finishAndUpload() }
        }
    }

    /// The pages with everything over them: tap zones, the menu, quick settings, toasts.
    private var pages: some View {
        ZStack {
            background.ignoresSafeArea()
            GeometryReader { geometry in
                viewer
                    // Simultaneous, so swipes, scrolling and pinch zoom still reach the viewer.
                    .simultaneousGesture(tapGesture(in: geometry.size))
                    .onChange(of: geometry.size, initial: true) { _, size in viewSize = size }
                    // The tap zones as VoiceOver actions: the menu and turning pages.
                    .accessibilityAction(named: menuVisible ? "Hide menu" : "Show menu") {
                        setMenu(!menuVisible)
                    }
                    .accessibilityAction(named: "Next page") { keyStep(1) }
                    .accessibilityAction(named: "Previous page") { keyStep(-1) }
                    .accessibilityAction(named: "Page actions") { model.pressedPage = visiblePage }
            }
            .ignoresSafeArea()
            ReaderDimOverlay(mangaID: mangaID)
            if tapZonesVisible {
                TapZonesOverlay(
                    navigation: navigation,
                    inversion: preferences.invertTapping.inversion,
                    mode: model.readingMode
                )
                .transition(.opacity)
            }
            if let error = model.error, model.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(error).multilineTextAlignment(.center)
                    Button("Close") { dismiss() }.buttonStyle(.bordered)
                }
                .foregroundStyle(.white)
                .padding()
            } else if model.items.isEmpty {
                ProgressView().tint(.white)
            }
            if preferences.showPageNumber, !menuVisible, model.currentPageCount > 0 {
                pageNumber
            }
            if menuVisible {
                if ReaderSettings.shared.overlayStyle == .minimal {
                    minimalMenu
                } else {
                    menu
                }
            }
            if showingQuickSettings {
                VStack {
                    Spacer()
                    ReaderQuickSettings(model: model, autoScroll: autoScroll, sleepTimer: sleepTimer) {
                        showingQuickSettings = false
                        showingSettings = true
                    } close: {
                        withAnimation(.easeInOut(duration: 0.25)) { showingQuickSettings = false }
                    }
                }
                .toastTransition()
            }
            if let toast = model.toast {
                VStack {
                    Spacer()
                    ReaderToast(message: toast)
                        .padding(.bottom, menuVisible && ReaderSettings.shared.overlayStyle == .regular ? 150 : 44)
                }
                .padding(.horizontal, 24)
                .allowsHitTesting(false)
                .toastTransition()
                .id(toast)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.toast)
        .animation(.easeInOut(duration: 0.25), value: showingQuickSettings)
    }

    // MARK: Viewer

    @ViewBuilder
    private var viewer: some View {
        switch model.readingMode {
        case .webtoon, .continuousVertical:
            WebtoonViewer(
                model: model,
                gap: stripGap,
                sidePadding: stripSidePadding,
                scroller: scroller,
                position: $position
            )
        default:
            PagedViewer(
                model: model,
                mode: model.readingMode,
                spreads: spreads,
                invertSpreads: ReaderSettings.shared.invertDoublePages,
                animated: !sliderEditing,
                touch: touch,
                position: $position
            )
        }
    }

    private var background: Color {
        switch preferences.readerBackground {
        case .white: .white
        case .gray: Color(white: 0.2)
        // Smart backgrounds need page colour detection; until then they use black.
        case .black, .smartPage, .smartTheme: .black
        }
    }

    /// The tap zones for the reading mode.
    private var navigation: TapNavigation {
        let mode = model.readingMode
        return TapNavigation.resolved(
            mode.isWebtoon ? preferences.webtoonNavigation : preferences.pagerNavigation,
            mode: mode
        )
    }

    /// Taps, and double taps that zoom (J2K's double tap) when on. A single tap then waits to
    /// see whether a second follows, as J2K's `onSingleTapConfirmed`.
    private func tapGesture(in size: CGSize) -> AnyGesture<Void> {
        let single = SpatialTapGesture().onEnded { tap in
            guard !model.items.isEmpty else { return }
            handleTap(at: tap.location, in: size)
        }
        guard ReaderSettings.shared.doubleTapZoom else { return AnyGesture(single.map { _ in }) }
        let double = SpatialTapGesture(count: 2, coordinateSpace: .global).onEnded { tap in
            guard model.pressedPage == nil else { return }
            ReaderZoom.view(at: tap.location)?.toggleZoom(atWindowPoint: tap.location)
        }
        return AnyGesture(double.exclusively(before: single).map { _ in })
    }

    /// Taps go to J2K's navigation regions: next, previous, or the menu.
    private func handleTap(at location: CGPoint, in size: CGSize) {
        // Lifting the finger after a long tap is not a tap.
        guard model.pressedPage == nil else { return }
        // As J2K's overlay, any tap dismisses the tap zones.
        if tapZonesVisible {
            hideTapZones()
        }
        let mode = model.readingMode
        let point = CGPoint(x: location.x / max(size.width, 1), y: location.y / max(size.height, 1))
        let region = navigation.region(at: point, inversion: preferences.invertTapping.inversion)
        let step = TapNavigation.step(for: region, mode: mode)
        switch ReaderTapDecision.decide(
            wasScrolling: touch.wasScrolling,
            step: step,
            quickSettingsVisible: showingQuickSettings
        ) {
        case .ignore:
            return
        case .hideQuickSettings:
            withAnimation(.easeInOut(duration: 0.25)) { showingQuickSettings = false }
        case .toggleMenu:
            setMenu(!menuVisible)
        case let .navigate(step):
            // The long strip scrolls three quarters of a screen, as J2K, rather than jumping a page.
            if mode.isWebtoon, scroller.scroll(forward: step > 0) {
                return
            }
            move(by: step)
        }
    }

    // MARK: Tap zones overlay

    /// On opening: when the setting is on, or once for a new user per viewer kind, as J2K.
    private func showTapZonesOnOpen() {
        guard !model.items.isEmpty else { return }
        var show = preferences.readerShowTapZonesOnOpen
        if model.readingMode.isWebtoon {
            if preferences.showNavigationOverlayNewUserWebtoon {
                preferences.showNavigationOverlayNewUserWebtoon = false
                show = true
            }
        } else if preferences.showNavigationOverlayNewUser {
            preferences.showNavigationOverlayNewUser = false
            show = true
        }
        if show {
            showTapZones()
        }
    }

    /// Shows the tap zones, then fades them out after a moment.
    private func showTapZones() {
        guard navigation != .disabled else { return }
        tapZonesShowing += 1
        let showing = tapZonesShowing
        withAnimation(.easeIn(duration: 0.2)) { tapZonesVisible = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if showing == tapZonesShowing {
                hideTapZones()
            }
        }
    }

    private func hideTapZones() {
        withAnimation(.easeOut(duration: 1)) { tapZonesVisible = false }
    }

    // MARK: Overlays

    private var pageNumber: some View {
        VStack {
            Spacer()
            Text("\(model.currentPageIndex + 1) / \(model.currentPageCount)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.black.opacity(0.55), in: Capsule())
                .accessibilityLabel("Page \(model.currentPageIndex + 1) of \(model.currentPageCount)")
                .accessibilityValue(model.currentChapter?.name ?? "")
                .accessibilityIdentifier("reader-page-number")
                .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }
}

/// When the reader's menu last changed.
final class MenuChangeClock {
    var last: ContinuousClock.Instant?
}

extension Duration {
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

extension ReaderView {
    /// Saves the history of the chapter being left, then sends it to the Friends League.
    private func finishAndUpload() async {
        await model.finishReading(app: app)
        model.shareNowPlaying(app: app, immediately: true)
        await Social.features?.appBecameActive(app: app)
    }
}
