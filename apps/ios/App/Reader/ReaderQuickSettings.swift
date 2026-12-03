import SwiftUI
import UIKit

/// J2K's reader quick settings (the tabbed sheet that slides up over the reader), as a compact
/// panel on the reader's dark glass so the page stays visible: brightness and filters, the
/// reading mode, and the paged or long strip display settings, for this series or by default.
struct ReaderQuickSettings: View {
    let model: ReaderModel
    let autoScroll: ReaderAutoScroll
    let sleepTimer: ReaderSleepTimer
    /// In the iPad side panel: no grab handle or close button, and no glass of its own.
    var embedded = false
    let showAll: () -> Void
    let close: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @State private var tab = Tab.reading
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    enum Tab: String, CaseIterable, Identifiable {
        case reading = "Reading"
        case filter = "Filter"

        var id: String {
            rawValue
        }
    }

    private var settings: ReaderSettings {
        .shared
    }

    var body: some View {
        if embedded {
            ScrollView { content.padding(16) }
                .scrollIndicators(.hidden)
                .foregroundStyle(.white)
                .tint(palette.primary)
                .environment(\.colorScheme, .dark)
        } else {
            overlay
        }
    }

    private var overlay: some View {
        // Scrolls when it is taller than the screen (large text sizes, landscape phones).
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.hidden)
        }
        .padding(16)
        .readerBar()
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .offset(y: max(drag, 0))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { drag = $0.translation.height }
                .onEnded { value in
                    if value.translation.height > 80 || value.predictedEndTranslation.height > 200 {
                        close()
                    }
                    withAnimation(.spring(duration: 0.25)) { drag = 0 }
                }
        )
        .foregroundStyle(.white)
        .tint(palette.primary)
        .environment(\.colorScheme, .dark)
        // A panel over the page: it grows with the text size up to a point, then scrolls.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var content: some View {
        VStack(spacing: 14) {
            header
            QuickBrightnessRow(mangaID: model.mangaID)
            Picker("Tab", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch tab {
            case .reading: reading
            case .filter: QuickFiltersTab(mangaID: model.mangaID)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            // The grab handle: drag the panel down to close it.
            if !embedded {
                Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 5)
            }
            HStack(spacing: 8) {
                Text("Quick settings").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button("All settings", action: showAll)
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.14), in: Capsule())
                if !embedded {
                    ReaderControl(systemImage: "xmark", label: "Close", action: close)
                        .scaleEffect(0.8)
                        .frame(width: 34, height: 34)
                }
            }
        }
        .padding(.top, embedded ? 0 : -6)
    }

    // MARK: Reading

    private var series: SeriesReaderFlags {
        model.seriesFlags
    }

    private var reading: some View {
        let mode = model.readingMode
        let display = settings.display(for: series, mode: mode)
        return VStack(alignment: .leading, spacing: 12) {
            QuickSeriesToggle(
                isOn: series.isCustomized,
                ownNote: "Mode, scale and crop are saved for this series",
                set: rememberForSeries
            )
            .accessibilityIdentifier("quick-series")
            modeRow(mode)
            HStack(spacing: 8) {
                if !mode.isWebtoon {
                    menuChip(
                        "Scale",
                        value: display.scaleType.title,
                        systemImage: "arrow.up.left.and.arrow.down.right"
                    ) {
                        ForEach(PageScaleType.allCases) { type in
                            Button(type.title) { setScale(type) }
                        }
                    }
                    menuChip(
                        "Zoom start",
                        value: (series.zoomStart ?? settings.zoomStart).title,
                        systemImage: "viewfinder"
                    ) {
                        ForEach(ZoomStart.allCases) { start in
                            Button(start.title) { setZoomStart(start) }
                        }
                    }
                }
                toggleChip("Crop borders", systemImage: "crop", isOn: display.cropBorders) {
                    setCrop(!display.cropBorders)
                }
                if mode.isWebtoon {
                    @Bindable var settings = settings
                    toggleChip("Enhance", systemImage: "wand.and.stars", isOn: settings.enhancePages) {
                        settings.enhancePages.toggle()
                    }
                    .accessibilityIdentifier("quick-enhance")
                }
            }
            HStack(spacing: 8) {
                @Bindable var settings = settings
                toggleChip("Double tap zoom", systemImage: "plus.magnifyingglass", isOn: settings.doubleTapZoom) {
                    settings.doubleTapZoom.toggle()
                }
                if !mode.isWebtoon {
                    toggleChip("Tap to pan", systemImage: "hand.draw", isOn: settings.navigateToPan) {
                        settings.navigateToPan.toggle()
                    }
                }
            }
            if !mode.isWebtoon {
                HStack(spacing: 8) {
                    toggleChip("Panel by panel", systemImage: "rectangle.split.2x2", isOn: series.panelByPanel) {
                        setPanelByPanel(!series.panelByPanel)
                    }
                    .accessibilityIdentifier("quick-panel-by-panel")
                    Spacer(minLength: 0)
                }
            }
            if !mode.isWebtoon {
                pageLayoutRow
            }
            HStack(spacing: 8) {
                if OrientationLock.isSupported {
                    QuickRotationChip(model: model)
                }
                QuickSleepTimerChip(timer: sleepTimer)
                Spacer(minLength: 0)
            }
            QuickAutoScrollRow(model: model, autoScroll: autoScroll, close: close)
        }
    }

    /// J2K's double page settings, for the paged viewers.
    private var pageLayoutRow: some View {
        @Bindable var settings = settings
        return HStack(spacing: 8) {
            menuChip("Page layout", value: settings.pageLayout.title, systemImage: settings.pageLayout.systemImage) {
                ForEach(PageLayout.allCases) { layout in
                    Button(layout.title) { settings.pageLayout = layout }
                }
            }
            if settings.pageLayout != .single {
                toggleChip("Invert", systemImage: "arrow.left.arrow.right", isOn: settings.invertDoublePages) {
                    settings.invertDoublePages.toggle()
                }
                toggleChip("Shift", systemImage: "arrow.right.to.line", isOn: settings.shiftDoublePages) {
                    settings.shiftDoublePages.toggle()
                }
            }
        }
    }

    private func modeRow(_ current: ReadingMode) -> some View {
        let own = series.readingMode
        return VStack(alignment: .leading, spacing: 6) {
            Text(own == .default ? "Reading mode · Default" : "Reading mode · This series")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.65))
            HStack(spacing: 6) {
                ForEach(ReadingMode.allCases.filter { $0 != .default }) { mode in
                    Button {
                        setMode(mode)
                    } label: {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 17, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(
                                mode == current ? palette.primary.opacity(0.35) : .white.opacity(0.1),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay {
                                if mode == current, differentiateWithoutColor {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(.white, lineWidth: 2)
                                }
                            }
                            .foregroundStyle(mode == current ? .white : .white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.title)
                    .accessibilityAddTraits(mode == current ? .isSelected : [])
                }
            }
        }
    }

    private func menuChip(
        _ title: String,
        value: String,
        systemImage: String,
        @ViewBuilder items: () -> some View
    ) -> some View {
        Menu {
            Section(title) { items() }
        } label: {
            QuickChipLabel(systemImage: systemImage, title: value)
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func toggleChip(
        _ title: String,
        systemImage: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        QuickToggleChip(title: title, systemImage: systemImage, isOn: isOn, action: action)
    }

    // MARK: Changes

    /// On: the series keeps what it shows now. Off: it goes back to the defaults.
    private func rememberForSeries(_ on: Bool) {
        // The series' rotation and panel by panel reading are their own matter, kept either way.
        var flags = on
            ? SeriesReaderFlags(
                readingMode: model.readingMode,
                scaleType: series.scaleType ?? settings.scaleType,
                zoomStart: series.zoomStart ?? settings.zoomStart,
                cropBorders: settings.display(for: series, mode: model.readingMode).cropBorders,
                orientation: series.orientation
            )
            : SeriesReaderFlags(orientation: series.orientation)
        flags.panelByPanel = series.panelByPanel
        save(flags)
    }

    /// Always for this series, as the reading mode.
    private func setPanelByPanel(_ on: Bool) {
        var flags = series
        flags.panelByPanel = on
        save(flags)
    }

    /// J2K's reading mode picker in the reader always sets the series' own mode.
    private func setMode(_ mode: ReadingMode) {
        var flags = series
        flags.readingMode = mode
        save(flags)
    }

    private func setScale(_ type: PageScaleType) {
        if series.isCustomized {
            var flags = series
            flags.scaleType = type
            save(flags)
        } else {
            settings.scaleType = type
        }
    }

    private func setZoomStart(_ start: ZoomStart) {
        if series.isCustomized {
            var flags = series
            flags.zoomStart = start
            save(flags)
        } else {
            settings.zoomStart = start
        }
    }

    private func setCrop(_ on: Bool) {
        if series.isCustomized {
            var flags = series
            flags.cropBorders = on
            save(flags)
        } else if model.readingMode.isWebtoon {
            settings.cropBordersWebtoon = on
        } else {
            settings.cropBorders = on
        }
    }

    private func save(_ flags: SeriesReaderFlags) {
        Task { await model.setSeriesFlags(flags, app: app, preferences: preferences) }
    }
}
