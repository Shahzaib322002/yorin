import MangaCore
import MangaData
import SwiftUI

/// The reader's page turning, sliders, chapter buttons, side panel and strip settings.
extension ReaderView {
    /// The items as the paged viewer groups them: pairs in J2K's double page layout.
    var spreads: [ReaderSpread] {
        let settings = ReaderSettings.shared
        let double = !model.readingMode.isWebtoon && settings.pageLayout.showsSpreads(in: viewSize)
        return model.spreads(double: double, shift: settings.shiftDoublePages)
    }

    func move(by step: Int) {
        // Panel by panel: the page shown zooms to its next panel until it has none left.
        if model.panelByPanel, let page = PageZoomView.current(), page.stepPanel(forward: step > 0) {
            return
        }
        // J2K's "navigate to pan": a page wider than the screen pans before the page turns.
        let mode = model.readingMode
        if ReaderSettings.shared.navigateToPan, mode == .leftToRight || mode == .rightToLeft,
           let page = PageZoomView.current() {
            let right = (step > 0) == (mode == .leftToRight)
            if page.canPan(right: right) {
                page.pan(right: right)
                return
            }
        }
        guard let current = position, let target = SpreadLayout.target(from: current, step: step, in: spreads)
        else { return }
        withAnimation(.easeInOut(duration: 0.2)) { position = target }
    }

    /// Shows or hides the menu: one short animation for every part of it, and a change right
    /// after another is dropped (`force` is for the user dragging the pages).
    func setMenu(_ visible: Bool, force: Bool = false) {
        guard visible != menuVisible else { return }
        let now = ContinuousClock.now
        if !force, let last = menuChange.last,
           !ReaderTapDecision.allowsMenuChange(elapsed: (now - last).inSeconds) {
            return
        }
        menuChange.last = now
        withAnimation(menuAnimation) { menuVisible = visible }
    }

    var menuAnimation: Animation {
        reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18)
    }

    /// Tells the touch state where the pages scroll, and hides the menu when they are dragged.
    func wireTouch() {
        touch.scrollView = { [scroller, weak touch] in
            model.readingMode.isWebtoon ? scroller.scrollView : touch?.pagedScrollView
        }
        // The touch state has already checked the drag's distance.
        touch.onDrag = { distance in
            if ReaderTapDecision.dragHidesMenu(
                distance: distance,
                menuVisible: menuVisible,
                hideWhenScrolling: ReaderSettings.shared.hideControlsWhenScrolling
            ) {
                setMenu(false, force: true)
            }
        }
    }

    /// Starts auto-scroll and gets the menu out of the way, or pauses it.
    func toggleAutoScroll() {
        autoScroll.toggle(webtoon: model.readingMode.isWebtoon)
        if autoScroll.isRunning {
            setMenu(false, force: true)
        }
    }

    func openQuickSettings() {
        withAnimation(menuAnimation) {
            menuVisible = false
            showingQuickSettings = true
        }
    }

    /// Auto-scroll's timed page turn: the next page, false at the end.
    func autoTurn() -> Bool {
        guard let current = position, SpreadLayout.target(from: current, step: 1, in: spreads) != nil else {
            return false
        }
        move(by: 1)
        return true
    }

    /// A hardware key turning the page (or scrolling the long strip) in reading order.
    func keyStep(_ step: Int) {
        guard !model.items.isEmpty, !showingQuickSettings else { return }
        if model.readingMode.isWebtoon, scroller.scroll(forward: step > 0) {
            return
        }
        move(by: step)
    }

    /// J2K's horizontal seekbar between the chapter buttons.
    var bottomSlider: some View {
        let visibility = ReaderSettings.shared.visibility(pageNumber: false)
        let showsChapters = visibility.shows(.chapterButtons, in: .regular)
        return HStack(spacing: 10) {
            if showsChapters {
                chapterButton(previous: true)
            }
            if visibility.shows(.pageSlider, in: .regular, pageCount: model.currentPageCount) {
                Text("\(Int(sliderValue) + 1)").font(.caption.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 24)
                Slider(
                    value: $sliderValue,
                    in: 0 ... Double(max(model.currentPageCount - 1, 1)),
                    step: 1
                ) { editing in
                    sliderEditing = editing
                    if !editing {
                        model.jump(toPage: Int(sliderValue))
                    }
                }
                .environment(\.layoutDirection, model.readingMode == .rightToLeft ? .rightToLeft : .leftToRight)
                .haptic(.selection, trigger: Int(sliderValue)) { sliderEditing }
                Text("\(model.currentPageCount)").font(.caption.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 24)
            } else {
                Spacer()
            }
            if showsChapters {
                chapterButton(previous: false)
            }
        }
    }

    /// J2K's vertical seekbar: chapter buttons at the ends, a tick per page, docked on a side.
    var sideSlider: some View {
        let visibility = ReaderSettings.shared.visibility(pageNumber: false)
        let showsChapters = visibility.shows(.chapterButtons, in: .regular)
        return VStack(spacing: 10) {
            if showsChapters {
                chapterButton(previous: true)
            }
            if visibility.shows(.pageSlider, in: .regular, pageCount: model.currentPageCount) {
                Text("\(Int(sliderValue) + 1)").font(.caption.weight(.semibold).monospacedDigit())
                VerticalPageSlider(value: $sliderValue, count: model.currentPageCount) { editing in
                    sliderEditing = editing
                    if !editing {
                        model.jump(toPage: Int(sliderValue))
                    }
                }
                .haptic(.selection, trigger: Int(sliderValue)) { sliderEditing }
                Text("\(model.currentPageCount)").font(.caption.weight(.semibold).monospacedDigit())
            } else {
                Spacer()
            }
            if showsChapters {
                chapterButton(previous: false)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .containerRelativeFrame(.vertical) { height, _ in height * 0.55 }
        .readerBar()
    }

    func chapterButton(previous: Bool) -> some View {
        let target = model.navigationChapter.flatMap { previous ? model.previous(before: $0) : model.next(after: $0) }
        let vertical = preferences.readerSliderPlacement.isVertical
        return ReaderControl(
            systemImage: vertical
                ? (previous ? "arrow.up.to.line" : "arrow.down.to.line")
                : (previous ? "backward.end.fill" : "forward.end.fill"),
            label: previous ? "Previous chapter" : "Next chapter"
        ) {
            if let target {
                Task { await model.open(target, app: app) }
            }
        }
        .disabled(target == nil)
        .opacity(target == nil ? 0.35 : 1)
    }
}

extension ReaderView {
    // MARK: Long strip

    /// Points between the long strip's pages: the setting, or continuous vertical's fixed gap.
    var stripGap: CGFloat {
        model.readingMode == .continuousVertical ? 12 : CGFloat(ReaderSettings.shared.webtoonPageGap)
    }

    /// What pages are decoded for (`PageDownsample`): the long strip's width less its side
    /// padding, or the paged viewer's screen; whole pages when shown at their original size.
    var pageDecodeTarget: PageDecodeTarget? {
        if model.readingMode.isWebtoon {
            return PageDownsample.stripTarget(
                viewWidth: viewSize.width,
                sidePadding: CGFloat(stripSidePadding) / 100,
                displayScale: displayScale
            )
        }
        let display = ReaderSettings.shared.display(for: model.seriesFlags, mode: model.readingMode)
        guard display.scaleType != .original else { return nil }
        return PageDownsample.pagedTarget(viewSize: viewSize, displayScale: displayScale)
    }

    /// The long strip's side padding in percent: the wide one on an iPad or in landscape.
    var stripSidePadding: Int {
        StripWidth.sidePadding(
            phone: preferences.webtoonSidePadding,
            wide: ReaderSettings.shared.webtoonWideSidePadding,
            size: viewSize,
            pad: ReaderPanelLayout.isPad
        )
    }

    // MARK: Side panel

    var panelAvailable: Bool {
        ReaderPanelLayout.available(
            enabled: ReaderSettings.shared.sidePanel,
            pad: ReaderPanelLayout.isPad,
            total: totalWidth
        )
    }

    var showsPanel: Bool {
        ReaderPanelLayout.shows(
            enabled: ReaderSettings.shared.sidePanel,
            pad: ReaderPanelLayout.isPad,
            open: ReaderSettings.shared.sidePanelOpen,
            total: totalWidth
        )
    }

    func togglePanel() {
        ReaderSettings.shared.sidePanelOpen.toggle()
        if showsPanel {
            withAnimation(.easeInOut(duration: 0.2)) {
                menuVisible = false
                showingQuickSettings = false
            }
        }
    }

    var sidePanel: some View {
        ReaderSidePanel(
            model: model,
            autoScroll: autoScroll,
            sleepTimer: sleepTimer
        ) {
            showingSettings = true
        } open: { chapter in
            Task { await model.open(chapter, app: app) }
        } close: {
            togglePanel()
        }
    }

    // MARK: Chapters

    /// The keyboard's [ and ]: the previous or next chapter, from its start.
    func openAdjacentChapter(_ step: Int) {
        guard let current = model.navigationChapter,
              let target = step > 0 ? model.next(after: current) : model.previous(before: current)
        else { return }
        Task { await model.open(target, app: app) }
    }
}

/// Keeps the reader's position, the model's page and the page slider in step.
struct ReaderPositionTracking: ViewModifier {
    let model: ReaderModel
    let app: AppModel
    @Binding var position: String?
    @Binding var sliderValue: Double
    let sliderEditing: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: position) { _, id in
                guard let id, let item = model.items.first(where: { $0.id == id }) else { return }
                Task { await model.didShow(item, app: app) }
            }
            .onChange(of: model.scrollTarget) { _, target in
                guard let target else { return }
                position = target
                model.scrollTarget = nil
            }
            .onChange(of: model.currentPageIndex) { _, index in
                // While dragging, the slider leads; the page catching up must not pull it back.
                if !sliderEditing {
                    sliderValue = Double(index)
                }
            }
            .onChange(of: sliderValue) { _, value in
                // J2K moves the pages as the slider is dragged, not only on release.
                if sliderEditing, Int(value) != model.currentPageIndex {
                    model.jump(toPage: Int(value))
                }
            }
    }
}

extension ReaderView {
    var topBar: some View {
        HStack(spacing: 10) {
            ReaderControl(systemImage: "chevron.backward", label: "Close") { dismiss() }
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: model.manga?.displayTitle ?? "", font: .headline)
                MarqueeText(text: model.currentChapter?.name ?? "", font: .caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 4)
            if let chapter = model.currentChapter {
                ReaderControl(
                    systemImage: chapter.bookmark ? "bookmark.fill" : "bookmark",
                    label: chapter.bookmark ? "Remove bookmark" : "Bookmark",
                    highlighted: chapter.bookmark
                ) {
                    Haptics.play(.toggle)
                    Task { await model.toggleBookmark(chapter, app: app) }
                }
            }
            PageBookmarkControl(model: model, page: visiblePage)
            ReaderCaptureMenu(capture: capture, context: captureContext) {
                setMenu(false, force: true)
            }
            ReaderControl(systemImage: "list.bullet", label: "Chapters") { showingChapters = true }
            if panelAvailable {
                ReaderControl(
                    systemImage: "sidebar.trailing",
                    label: showsPanel ? "Hide panel" : "Show panel",
                    highlighted: showsPanel
                ) { togglePanel() }
            }
        }
        .padding(10)
        .readerBar()
        .padding(.horizontal, 10)
    }

    /// The page being read: the one shown, or the one at the top of the long strip.
    var visiblePage: ReaderPage? {
        ReaderCapture.page(id: model.readingMode.isWebtoon ? scroller.current?.id ?? position : position, in: model)
    }

    var captureContext: ReaderCaptureContext {
        ReaderCaptureContext(
            model: model,
            app: app,
            scroller: scroller,
            currentPage: visiblePage,
            sidePadding: stripSidePadding,
            gap: stripGap
        )
    }
}
