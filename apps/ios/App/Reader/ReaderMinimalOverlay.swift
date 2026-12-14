import MangaCore
import MangaData
import SwiftUI

/// The Minimal overlay: small glass controls at the edges and none across the page.
extension ReaderView {
    var minimalMenu: some View {
        let settings = ReaderSettings.shared
        let visibility = settings.visibility(pageNumber: preferences.showPageNumber)
        let side = settings.minimalSliderSide
        // The shortcuts column (with the slider) is on the left, or the right for that side.
        let columnsFlipped = side == .right
        let buttonsLeft = settings.minimalButtonsSide == .left
        let stacked = settings.minimalButtonsSide.sharesEdge(with: side)
        let buttonCount = settings.minimalButtons.count
        let stackedHeight = stacked ? ReaderMinimalLayout.buttonsHeight(buttonCount: buttonCount) : 0
        return GeometryReader { geometry in
            let minimalSliderColumn = MinimalFractionalColumn(
                fraction: (side == .bottom ? .low : settings.minimalSliderPlacement).fraction,
                trailing: columnsFlipped
            ) {
                minimalLeftColumn(visibility, side: side, height: geometry.size.height, stackedHeight: stackedHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ZStack {
                if showingShortcuts {
                    // Anywhere else closes the shortcuts menu.
                    Color.clear.contentShape(Rectangle()).onTapGesture { showingShortcuts = false }
                        .accessibilityHidden(true)
                }
                VStack(spacing: 8) {
                    minimalTopRow
                    if stacked {
                        VStack(spacing: 8) {
                            minimalButtonsColumn(visibility)
                                .frame(maxWidth: .infinity, alignment: columnsFlipped ? .trailing : .leading)
                            minimalSliderColumn
                        }
                    } else {
                        ZStack {
                            minimalButtonsColumn(visibility)
                                .frame(
                                    maxWidth: .infinity,
                                    maxHeight: .infinity,
                                    alignment: buttonsLeft ? .topLeading : .topTrailing
                                )
                            minimalSliderColumn
                        }
                    }
                    if side == .bottom, visibility.shows(.pageSlider, in: .minimal, pageCount: model.currentPageCount) {
                        minimalBottomSlider
                    }
                }
                if showingShortcuts {
                    shortcutsMenu
                        .padding(columnsFlipped ? .trailing : .leading, 68)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: columnsFlipped ? .trailing : .leading
                        )
                        .transition(.opacity.combined(
                            with: .scale(scale: 0.96, anchor: columnsFlipped ? .trailing : .leading)
                        ))
                }
            }
            .padding(.horizontal, 16)
            // Right under the status bar; the bottom keeps to the home indicator.
            .padding(.top, 4)
            .padding(.bottom, 4)
        }
        .foregroundStyle(.white)
        .tint(palette.primary)
        .environment(\.colorScheme, .dark)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
    }

    // MARK: Top

    private var minimalTopRow: some View {
        HStack(spacing: 8) {
            MinimalButton(systemImage: "xmark", label: "Close reader") { dismiss() }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.manga?.displayTitle ?? "")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    if let subtitle = chapterSubtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button {
                    navigate(.manga(id: mangaID))
                } label: {
                    Image(systemName: "info.circle").font(.system(size: 20, weight: .regular))
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Chapter info")
                .accessibilityHint("Opens the series' details")
            }
            .padding(.leading, 16).padding(.trailing, 2)
            .frame(minHeight: 44)
            .background {
                ReaderGlass(shape: Capsule(), tint: 0.3).shadow(color: .black.opacity(0.25), radius: 7, y: 3)
            }
        }
    }

    /// "Ch. 3 · Chapter name" (just the name without a chapter number).
    private var chapterSubtitle: String? {
        guard let chapter = model.currentChapter else { return nil }
        guard chapter.chapterNumber >= 0 else { return chapter.name }
        let number = chapter.chapterNumber.formatted(.number.precision(.fractionLength(0 ... 2)))
        return "Ch. \(number) · \(chapter.name)"
    }

    // MARK: Right

    /// The settings gear and the chosen buttons under it.
    private func minimalButtonsColumn(_ visibility: ReaderOverlayVisibility) -> some View {
        VStack(spacing: 8) {
            MinimalButton(systemImage: "gearshape", label: "Reader settings") {
                settingsTab = .reading
                showingSettings = true
            }
            ForEach(ReaderSettings.shared.minimalButtons, id: \.self) { button in
                if let look = minimalButtonLook(button) {
                    MinimalButton(systemImage: look.image, label: look.label, highlighted: look.highlighted) {
                        runMinimalButton(button)
                    }
                }
            }
        }
    }

    // MARK: Left

    private func minimalLeftColumn(
        _ visibility: ReaderOverlayVisibility,
        side: ReaderMinimalSliderSide,
        height: CGFloat,
        stackedHeight: Double
    ) -> some View {
        let showsSlider = side != .bottom
            && visibility.shows(.pageSlider, in: .minimal, pageCount: model.currentPageCount)
        let showsChapters = visibility.shows(.chapterButtons, in: .minimal)
        // The slider takes about a fifth of the height, within what fits under the top bar and
        // above the other buttons (and the bottom slider), and below the gear column when stacked.
        let sliderHeight = CGFloat(ReaderMinimalLayout.sliderHeight(
            container: Double(height),
            showsChapters: showsChapters,
            bottomSlider: side == .bottom,
            stackedButtonsHeight: stackedHeight
        ))
        return VStack(spacing: 8) {
            ShortcutsButton(
                shortcuts: ReaderSettings.shared.shortcuts,
                open: {
                    shortcutsPage = .main
                    withAnimation(menuAnimation) { showingShortcuts.toggle() }
                },
                run: runShortcut
            )
            if showsSlider {
                MinimalPageSlider(
                    value: $sliderValue,
                    count: model.currentPageCount
                ) { editing in
                    sliderEditing = editing
                    if !editing {
                        model.jump(toPage: Int(sliderValue))
                    }
                }
                .frame(width: 44, height: sliderHeight)
                .haptic(.selection, trigger: Int(sliderValue)) { sliderEditing }
            }
            if showsChapters {
                minimalChapterButtons
            }
        }
    }

    /// The slider along the bottom, in the reading direction.
    private var minimalBottomSlider: some View {
        MinimalHorizontalSlider(
            value: $sliderValue,
            count: model.currentPageCount,
            rightToLeft: model.readingMode == .rightToLeft
        ) { editing in
            sliderEditing = editing
            if !editing {
                model.jump(toPage: Int(sliderValue))
            }
        }
        .frame(height: 44)
        .haptic(.selection, trigger: Int(sliderValue)) { sliderEditing }
    }

    private var minimalChapterButtons: some View {
        VStack(spacing: 0) {
            minimalChapterButton(previous: true)
            minimalChapterButton(previous: false)
        }
        .background {
            ReaderGlass(shape: Capsule(), tint: 0.3).shadow(color: .black.opacity(0.25), radius: 7, y: 3)
        }
    }

    private func minimalChapterButton(previous: Bool) -> some View {
        let target = model.navigationChapter.flatMap { previous ? model.previous(before: $0) : model.next(after: $0) }
        return Button {
            guard let target else { return }
            Haptics.play(.toggle)
            Task { await model.open(target, app: app) }
        } label: {
            Image(systemName: previous ? "chevron.up" : "chevron.down")
                .font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .opacity(target == nil ? 0.35 : 1)
        .accessibilityLabel(previous ? "Previous chapter" : "Next chapter")
    }

    // MARK: Shortcuts menu

    @ViewBuilder
    private var shortcutsMenu: some View {
        let map = ReaderSettings.shared.shortcuts
        VStack(spacing: 0) {
            switch shortcutsPage {
            case .main:
                shortcutsHeader("Shortcuts", back: false)
                ForEach(ReaderShortcutAction.menuActions.filter(shortcutAvailable), id: \.self) { action in
                    shortcutRow(
                        action == .autoScroll && autoScroll.isRunning ? "Pause auto-scroll" : action.title,
                        systemImage: action == .autoScroll && autoScroll.isRunning ? "pause.fill" : action.systemImage,
                        hint: map.gesture(for: action)?.hint
                    ) { runShortcut(action) }
                }
                shortcutRow("Edit shortcuts…", systemImage: "slider.horizontal.3", hint: nil) {
                    showingShortcuts = false
                    settingsTab = .interface
                    showingSettings = true
                }
            case .readingMode:
                shortcutsHeader("Reading mode", back: true)
                ForEach(ReadingMode.allCases.filter { $0 != .default }) { mode in
                    shortcutRow(
                        mode.title,
                        systemImage: mode == model.readingMode ? "checkmark" : mode.systemImage,
                        hint: nil
                    ) {
                        showingShortcuts = false
                        Task {
                            await model.setReadingMode(mode, app: app, preferences: preferences)
                            position = model.items.first { $0.id == position }?.id ?? position
                        }
                    }
                }
            case .sleepTimer:
                shortcutsHeader("Sleep timer", back: true)
                ForEach(SleepTimerState.choices + [SleepTimerState.chapterEnd], id: \.self) { minutes in
                    shortcutRow(
                        SleepTimerState.title(minutes: minutes),
                        systemImage: minutes == sleepTimer.state.minutes ? "checkmark" : "moon.zzz",
                        hint: nil
                    ) {
                        sleepTimer.set(minutes: minutes)
                        showingShortcuts = false
                    }
                }
            }
        }
        .frame(width: 268)
        .background {
            ReaderGlass(shape: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: 0.5)
                .shadow(color: .black.opacity(0.4), radius: 15, y: 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shortcuts")
    }

    private func shortcutsHeader(_ title: String, back: Bool) -> some View {
        HStack(spacing: 6) {
            if back {
                Image(systemName: "chevron.left").font(.caption.weight(.semibold))
            }
            Text(title).font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white.opacity(0.6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if back {
                shortcutsPage = .main
            }
        }
        .accessibilityAddTraits(back ? .isButton : .isHeader)
    }

    private func shortcutRow(
        _ title: String,
        systemImage: String,
        hint: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage).frame(width: 22)
                Text(title).font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let hint {
                    Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).fixedSize()
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(hint ?? "")
    }
}

extension ReaderShortcutAction {
    var title: String {
        switch self {
        case .none: "None"
        case .stylisedScreenshot: "Stylised screenshot"
        case .longScreenshot: "Long screenshot"
        case .bookmarkPage: "Bookmark page"
        case .autoScroll: "Auto-scroll on/off"
        case .selectText: "Select text"
        case .savePage: "Save page to Photos"
        case .sharePage: "Share page"
        case .chapters: "Chapters"
        case .readingMode: "Reading mode"
        case .sleepTimer: "Sleep timer"
        case .nextChapter: "Next chapter"
        case .previousChapter: "Previous chapter"
        case .cropBorders: "Crop borders"
        }
    }

    var systemImage: String {
        switch self {
        case .none: "circle.slash"
        case .stylisedScreenshot: "sparkles.rectangle.stack"
        case .longScreenshot: "rectangle.portrait.arrowtriangle.2.outward"
        case .bookmarkPage: "bookmark.square"
        case .autoScroll: "play.fill"
        case .selectText: "text.viewfinder"
        case .savePage: "arrow.down.to.line"
        case .sharePage: "square.and.arrow.up"
        case .chapters: "list.bullet"
        case .readingMode: "book.pages"
        case .sleepTimer: "moon.zzz"
        case .nextChapter: "forward.end"
        case .previousChapter: "backward.end"
        case .cropBorders: "crop"
        }
    }
}

// MARK: Pieces

/// A 44 point glass circle.
struct MinimalButton: View {
    let systemImage: String
    let label: String
    var highlighted = false
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(highlighted ? palette.primary : .white)
                .frame(width: 44, height: 44)
                .background {
                    ReaderGlass(shape: Circle(), tint: 0.3).shadow(color: .black.opacity(0.25), radius: 7, y: 3)
                }
                .contentShape(.hoverEffect, Circle())
                .hoverEffect(.highlight)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
    }
}

/// The dashed-square button: a tap opens the shortcuts menu; a long press, double tap and swipes
/// run the actions set for them.
struct ShortcutsButton: View {
    let shortcuts: ReaderShortcutMap
    let open: () -> Void
    let run: (ReaderShortcutAction) -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .stroke(style: StrokeStyle(lineWidth: 2, dash: [3.2, 2.6]))
            .frame(width: 16, height: 16)
            .frame(width: 44, height: 44)
            .background {
                ReaderGlass(shape: Circle(), tint: 0.3).shadow(color: .black.opacity(0.25), radius: 7, y: 3)
            }
            .contentShape(Circle())
            .onTapGesture(count: 2) { run(shortcuts[.doubleTap]) }
            .onTapGesture { open() }
            .onLongPressGesture(minimumDuration: 0.5) {
                Haptics.play(.toggle)
                run(shortcuts[.longPress])
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 20).onEnded { drag in
                    if let gesture = ReaderShortcutGesture.swipe(
                        translationX: drag.translation.width,
                        translationY: drag.translation.height
                    ) {
                        run(shortcuts[gesture])
                    }
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shortcuts")
            .accessibilityHint("Opens the shortcuts menu")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
            .accessibilityActions {
                ForEach(ReaderShortcutGesture.allCases, id: \.self) { gesture in
                    let action = shortcuts[gesture]
                    if action != .none {
                        Button(action.title) { run(action) }
                    }
                }
            }
            .accessibilityShowsLargeContentViewer { Label("Shortcuts", systemImage: "square.dashed") }
    }
}

/// The vertical page slider in a capsule: the filled part is the progress, the page number sits
/// under its edge and the page count at the bottom. Dragging scrubs; pages are picked as the
/// vertical page slider does (`VerticalPageSlider.page(at:height:count:)`).
struct MinimalPageSlider: View {
    @Binding var value: Double
    let count: Int
    let onEditingChanged: (Bool) -> Void

    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let index = min(max(Int(value), 0), max(count - 1, 0))
            let fraction = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0
            // Never so little that the page number has no room, nor all of it.
            let fill = max(height * 0.1, min(height * fraction, height))
            let late = fill > height * 0.62
            ZStack(alignment: .top) {
                ReaderGlass(shape: Capsule(), tint: 0.3)
                Rectangle().fill(.white.opacity(0.92)).frame(height: fill).frame(maxHeight: .infinity, alignment: .top)
                Rectangle().fill(.white).frame(height: 1).offset(y: fill - 1)
                Text("\(index + 1)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(late ? Color.black.opacity(0.8) : .white)
                    .offset(y: late ? fill - 20 : fill + 4)
                Text("\(count)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(fill > height - 24 ? Color.black.opacity(0.55) : .white.opacity(0.6))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 8)
            }
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.25), radius: 7, y: 3)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        let page = Double(VerticalPageSlider.page(at: drag.location.y, height: height, count: count))
                        if page != value {
                            value = page
                        }
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: index)
        }
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue("\(Int(value) + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1.0 : -1.0
            value = min(max(value + step, 0), Double(max(count - 1, 0)))
            onEditingChanged(true)
            onEditingChanged(false)
        }
    }
}

/// The page slider along the bottom, in a capsule: the filled part is the progress from the edge
/// the first page is at (the right in right-to-left reading), the page number sits at its edge
/// and the page count at the far end.
struct MinimalHorizontalSlider: View {
    @Binding var value: Double
    let count: Int
    let rightToLeft: Bool
    let onEditingChanged: (Bool) -> Void

    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let index = min(max(Int(value), 0), max(count - 1, 0))
            let fraction = CGFloat(ReaderMinimalSlider.fraction(of: index, count: count))
            let fill = max(width * 0.1, min(width * fraction, width))
            let late = fill > width - 70
            let start: Alignment = rightToLeft ? .trailing : .leading
            let startEdge: Edge.Set = rightToLeft ? .trailing : .leading
            ZStack(alignment: start) {
                ReaderGlass(shape: Capsule(), tint: 0.3)
                Rectangle().fill(.white.opacity(0.92)).frame(width: fill)
                Text("\(index + 1)")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(late ? Color.black.opacity(0.8) : .white)
                    .padding(startEdge, late ? max(fill - 30, 6) : fill + 8)
                Text("\(count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: rightToLeft ? .leading : .trailing)
                    .padding(.horizontal, 14)
                    .opacity(late ? 0 : 1)
            }
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.25), radius: 7, y: 3)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        let page = Double(ReaderMinimalSlider.page(
                            at: drag.location.x, width: width, count: count, rightToLeft: rightToLeft
                        ))
                        if page != value {
                            value = page
                        }
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: index)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue("\(Int(value) + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1.0 : -1.0
            value = min(max(value + step, 0), Double(max(count - 1, 0)))
            onEditingChanged(true)
            onEditingChanged(false)
        }
    }
}
