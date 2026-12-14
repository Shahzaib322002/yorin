import MangaData
import SwiftUI

/// The reader's chapter list (J2K's chapter sheet in the reader): each chapter with its upload
/// date and scanlator, and a bookmark toggle (button or swipe). Colours come from the theme's
/// surface and text colours rather than the tint, so it reads on every theme.
struct ReaderChapterList: View {
    let model: ReaderModel
    let open: (ChapterRecord) -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(model.chapters.reversed()) { chapter in
                    row(chapter)
                        .listRowBackground(
                            chapter.id == model.currentChapter?.id
                                ? palette.primary.opacity(0.14)
                                : palette.surface
                        )
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                Task { await model.toggleBookmark(chapter, app: app) }
                            } label: {
                                Label(
                                    chapter.bookmark ? "Remove bookmark" : "Bookmark",
                                    systemImage: chapter.bookmark ? "bookmark.slash" : "bookmark"
                                )
                            }
                            .tint(palette.primary)
                        }
                        .id(chapter.id)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(palette.surface.ignoresSafeArea())
                .onAppear { proxy.scrollTo(model.currentChapter?.id, anchor: .center) }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(palette.surface, for: .navigationBar)
        }
        .presentationBackground(palette.surface)
    }

    private func row(_ chapter: ChapterRecord) -> some View {
        let current = chapter.id == model.currentChapter?.id
        // J2K's chapter colour: full text colour, faded once read.
        let color = chapter.read && !current ? palette.onSurface.opacity(0.45) : palette.onSurface
        return HStack(spacing: 12) {
            Button { open(chapter) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if current {
                            Image(systemName: "book.fill").font(.caption).foregroundStyle(palette.primary)
                        }
                        Text(chapter.name)
                            .font(current ? .body.weight(.semibold).italic() : .body)
                            .foregroundStyle(color)
                            .lineLimit(2)
                    }
                    let subtitle = Self.subtitle(for: chapter, dateFormat: preferences.dateFormat)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(current ? .caption.italic() : .caption)
                            .foregroundStyle(color.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Task { await model.toggleBookmark(chapter, app: app) }
            } label: {
                Image(systemName: chapter.bookmark ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(chapter.bookmark ? palette.primary : palette.onSurface.opacity(0.45))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chapter.bookmark ? "Remove bookmark" : "Bookmark")
        }
    }

    /// J2K's reader chapter subtitle: upload date and scanlator, joined by bullets.
    static func subtitle(for chapter: ChapterRecord, dateFormat: String) -> String {
        var parts: [String] = []
        if chapter.dateUpload > 0 {
            parts.append(formattedDate(
                Date(timeIntervalSince1970: Double(chapter.dateUpload) / 1000),
                pattern: dateFormat
            ))
        }
        if let scanlator = chapter.scanlator, !scanlator.isEmpty {
            parts.append(scanlator)
        }
        return parts.joined(separator: " • ")
    }
}

/// J2K's reader settings sheet: this series' reading mode, and the general, paged and long
/// strip settings.
struct ReaderSettingsSheet: View {
    let model: ReaderModel
    @Binding var tab: ReaderSettingsTab

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @AppStorage(ReaderCapture.longTapKey) private var longTap = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Settings", selection: $tab) {
                    ForEach(ReaderSettingsTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.bottom, 8)
                Form {
                    if tab == .interface {
                        ReaderInterfaceSettingsSections()
                    } else {
                        readingSections
                    }
                }
            }
            .navigationTitle("Reader settings")
            .navigationBarTitleDisplayMode(.inline)
            .themedBackground()
        }
    }

    @ViewBuilder
    private var readingSections: some View {
        @Bindable var preferences = preferences
        Group {
            Section {
                Picker("Reading mode", selection: Binding(
                    get: { model.seriesFlags.readingMode },
                    set: { mode in Task { await model.setReadingMode(mode, app: app, preferences: preferences) } }
                )) {
                    ForEach(ReadingMode.allCases) { mode in
                        Text(mode == .default ? "Default (\(preferences.defaultReadingMode.title))" : mode.title)
                            .tag(mode)
                    }
                }
                Toggle("Panel by panel", isOn: Binding(
                    get: { model.seriesFlags.panelByPanel },
                    set: { on in Task { await model.setPanelByPanel(on, app: app, preferences: preferences) } }
                ))
                .disabled(model.readingMode.isWebtoon)
                if model.seriesFlags.isCustomized {
                    Button("Use default settings for this series") {
                        Task { await model.setSeriesFlags(SeriesReaderFlags(), app: app, preferences: preferences) }
                    }
                }
            } header: {
                Text("For this series")
            } footer: {
                Text(
                    "Scale, zoom start and crop can also be kept for this series from the quick settings. "
                        + "Panel by panel zooms from panel to panel in the paged modes."
                )
            }
            .themedRows()
            Section("General") {
                Picker("Default reading mode", selection: $preferences.defaultReadingMode) {
                    ForEach(ReadingMode.allCases.filter { $0 != .default }) { Text($0.title).tag($0) }
                }
                Picker("Background", selection: $preferences.readerBackground) {
                    ForEach(ReaderBackground.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show page number", isOn: $preferences.showPageNumber)
                Toggle("Keep screen on", isOn: $preferences.keepScreenOn)
                Toggle("Long tap for page actions", isOn: $longTap)
                Stepper(
                    "Preload \(preferences.readerPreloadSize) pages",
                    value: $preferences.readerPreloadSize,
                    in: 2 ... 20
                )
            }
            .themedRows()
            Section {
                Picker("Page slider", selection: $preferences.readerSliderPlacement) {
                    ForEach(ReaderSliderPlacement.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show web page button", isOn: $preferences.readerShowWebButton)
                Toggle("Show tap zones when opening", isOn: $preferences.readerShowTapZonesOnOpen)
            } header: {
                Text("Display")
            } footer: {
                Text("The side slider is J2K's vertical seekbar, with a tick per page.")
            }
            .themedRows()
            Section("Paged") {
                Picker("Tap zones", selection: $preferences.pagerNavigation) {
                    ForEach(TapNavigation.allCases) { Text($0.title).tag($0) }
                }
                Picker("Invert tapping", selection: $preferences.invertTapping) {
                    ForEach(TappingInvert.allCases) { Text($0.title).tag($0) }
                }
            }
            .themedRows()
            Section("Long strip") {
                Picker("Tap zones", selection: $preferences.webtoonNavigation) {
                    ForEach(TapNavigation.allCases) { Text($0.title).tag($0) }
                }
                Stepper(
                    "Side padding \(preferences.webtoonSidePadding)%",
                    value: $preferences.webtoonSidePadding,
                    in: 0 ... 25,
                    step: 5
                )
            }
            .themedRows()
            ReaderDisplaySettingsSections()
        }
    }
}

/// J2K's zoom, crop and filter settings (the defaults), shared by the reader's settings sheet and
/// Settings → Reader.
struct ReaderDisplaySettingsSections: View {
    var body: some View {
        @Bindable var settings = ReaderSettings.shared
        Section("Zoom") {
            Toggle("Double tap to zoom", isOn: $settings.doubleTapZoom)
            Picker("Double tap animation speed", selection: $settings.doubleTapSpeed) {
                ForEach(DoubleTapSpeed.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!settings.doubleTapZoom)
        }
        .themedRows()
        Section("Paged display") {
            Picker("Scale type", selection: $settings.scaleType) {
                ForEach(PageScaleType.allCases) { Text($0.title).tag($0) }
            }
            Picker("Zoom start position", selection: $settings.zoomStart) {
                ForEach(ZoomStart.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Crop borders", isOn: $settings.cropBorders)
            Toggle("Navigate to pan", isOn: $settings.navigateToPan)
            Picker("Page layout", selection: $settings.pageLayout) {
                ForEach(PageLayout.allCases) { Text($0.title).tag($0) }
            }
            if settings.pageLayout != .single {
                Toggle("Invert double pages", isOn: $settings.invertDoublePages)
                Toggle("Shift double pages", isOn: $settings.shiftDoublePages)
            }
        }
        .themedRows()
        Section {
            Toggle("Crop borders", isOn: $settings.cropBordersWebtoon)
            Toggle("Enhance low-resolution pages", isOn: $settings.enhancePages)
            Picker("Page gap", selection: $settings.webtoonPageGap) {
                ForEach(StripWidth.gaps, id: \.self) { Text(StripWidth.gapTitle($0)).tag($0) }
            }
            Picker("Side padding on iPad and landscape", selection: $settings.webtoonWideSidePadding) {
                ForEach(StripWidth.widePaddings, id: \.self) { Text(StripWidth.widePaddingTitle($0)).tag($0) }
            }
        } header: {
            Text("Long strip display")
        } footer: {
            Text(
                "Enhance upscales and lightly sharpens pages narrower than the screen. Very tall pages are "
                    + "shown in slices, so they open faster and use less memory."
            )
        }
        .themedRows()
        if ReaderPanelLayout.isPad {
            Section {
                Toggle("Side panel", isOn: $settings.sidePanel)
            } header: {
                Text("iPad")
            } footer: {
                Text("Reader controls and the chapter list beside the pages. Drag its edge to resize it.")
            }
            .themedRows()
        }
        Section {
            if OrientationLock.isSupported {
                Picker("Rotation", selection: $settings.orientation) {
                    ForEach(ReaderOrientation.choices) { Text($0.title).tag($0) }
                }
            }
            Stepper(
                "Auto-scroll speed \(AutoScrollSpeed.title(level: settings.autoScrollSpeed))",
                value: $settings.autoScrollSpeed,
                in: AutoScrollSpeed.levels
            )
            Stepper(
                "Auto turn every \(settings.autoPageInterval) seconds",
                value: $settings.autoPageInterval,
                in: AutoScrollSpeed.intervals
            )
        } header: {
            Text("General")
        } footer: {
            Text(
                "Each series can have its own rotation, filters and auto-scroll speed, set from the reader's "
                    + "quick settings."
            )
        }
        .themedRows()
        Section("Filter") {
            Toggle("Custom brightness", isOn: $settings.customBrightness)
            if settings.customBrightness {
                Slider(
                    value: Binding(get: { Double(settings.brightness) }, set: { settings.brightness = Int($0) }),
                    in: -75 ... 100,
                    step: 1
                ) {
                    Text("Brightness")
                } minimumValueLabel: {
                    Image(systemName: "sun.min")
                } maximumValueLabel: {
                    Image(systemName: "sun.max")
                }
            }
            Toggle("Colour filter", isOn: $settings.colorFilter)
            if settings.colorFilter {
                ColorPicker("Filter colour", selection: Binding(get: { settings.globalFilters.color }, set: {
                    settings.globalFilters.color = $0
                }))
                Picker("Blend mode", selection: $settings.colorFilterMode) {
                    ForEach(ColorFilterMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Toggle("Grayscale", isOn: $settings.grayscale)
            Toggle("Inverted colours", isOn: $settings.invertedColors)
        }
        .themedRows()
    }
}
