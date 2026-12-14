import MangaCore
import SwiftUI

extension ReaderView {
    /// The menu: floating bars on dark frosted glass, so the controls read on white and black
    /// pages alike, with J2K's controls (chapter buttons, page slider, reading mode, settings).
    var menu: some View {
        let placement = preferences.readerSliderPlacement
        let visibility = ReaderSettings.shared.visibility(pageNumber: preferences.showPageNumber)
        let showsSlider = visibility.shows(.pageSlider, in: .regular, pageCount: model.currentPageCount)
        let showsChapters = visibility.shows(.chapterButtons, in: .regular)
        let hasSlider = showsSlider || showsChapters
        return VStack(spacing: 0) {
            topBar
            Spacer()
            if placement.isVertical, hasSlider {
                HStack {
                    if placement == .right {
                        Spacer()
                    }
                    sideSlider
                    if placement == .left {
                        Spacer()
                    }
                }
                .padding(.horizontal, 10)
                Spacer()
            }
            VStack(spacing: 14) {
                if !placement.isVertical, hasSlider {
                    bottomSlider
                }
                HStack {
                    Menu {
                        ForEach(ReadingMode.allCases.filter { $0 != .default }) { mode in
                            Button(mode.title, systemImage: mode.systemImage) {
                                Task {
                                    await model.setReadingMode(mode, app: app, preferences: preferences)
                                    position = model.items.first { $0.id == position }?.id ?? position
                                }
                            }
                        }
                    } label: {
                        ReaderControlLabel(systemImage: model.readingMode.systemImage, title: model.readingMode.title)
                    }
                    .accessibilityLabel("Reading mode")
                    .accessibilityValue(model.readingMode.title)
                    Spacer()
                    if preferences.readerShowWebButton, let chapter = model.currentChapter,
                       let url = model.webURL(for: chapter, app: app) {
                        ReaderControl(systemImage: "globe", label: "Open in WebView") { navigate(.webView(url)) }
                        Spacer()
                    }
                    ReaderControl(
                        systemImage: autoScroll.isRunning ? "pause.fill" : "play.fill",
                        label: autoScroll.isRunning ? "Pause auto-scroll" : "Auto-scroll"
                    ) { toggleAutoScroll() }
                    ReaderControl(systemImage: "slider.horizontal.3", label: "Quick settings") { openQuickSettings() }
                    Button { showingSettings = true } label: {
                        ReaderControlLabel(systemImage: "gearshape.fill", title: "Settings")
                    }
                }
            }
            .padding(14)
            .readerBar()
            // J2K's reader sheet: swiping the bottom bar up opens the quick settings.
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                if drag.translation.height < -40, abs(drag.translation.height) > abs(drag.translation.width) {
                    openQuickSettings()
                }
            })
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
        .foregroundStyle(.white)
        .tint(palette.primary)
        .environment(\.colorScheme, .dark)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
    }
}
