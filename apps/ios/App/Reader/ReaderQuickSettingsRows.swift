import SwiftUI

/// A quick settings chip: a symbol and a short title on a capsule, highlighted when on.
struct QuickChipLabel: View {
    let systemImage: String
    let title: String
    var highlighted = false

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        HStack(spacing: 6) {
            // A checkmark too, for when colour alone shouldn't carry the state.
            Image(systemName: highlighted && differentiateWithoutColor ? "checkmark" : systemImage)
                .font(.system(size: 13, weight: .semibold))
            Text(title).font(.caption.weight(.medium)).adaptiveLineLimit(1)
        }
        .foregroundStyle(highlighted ? .white : .white.opacity(0.85))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(highlighted ? palette.primary.opacity(0.4) : .white.opacity(0.12), in: Capsule())
    }
}

/// A chip that toggles a setting.
struct QuickToggleChip: View {
    let title: String
    let systemImage: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            QuickChipLabel(systemImage: systemImage, title: title, highlighted: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// The "For this series" switch over a group of settings.
struct QuickSeriesToggle: View {
    let isOn: Bool
    let ownNote: String
    let set: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("For this series").font(.subheadline.weight(.semibold))
                Text(isOn ? ownNote : "Using your default reader settings")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }
}

// MARK: Filters

/// The filters the reader shows a series with, its own or the defaults, as a binding.
@MainActor
private func filtersBinding(_ mangaID: Int64) -> Binding<ReaderFilterConfig> {
    let settings = ReaderSettings.shared
    return Binding(get: { settings.filters(for: mangaID) }, set: { settings.setFilters($0, for: mangaID) })
}

/// J2K's custom brightness: below zero dims the pages, above sets the screen's brightness.
struct QuickBrightnessRow: View {
    let mangaID: Int64

    @Environment(\.palette) private var palette

    var body: some View {
        let filters = filtersBinding(mangaID)
        let on = filters.wrappedValue.customBrightness
        HStack(spacing: 10) {
            Button {
                filters.wrappedValue.customBrightness.toggle()
            } label: {
                Image(systemName: on ? "sun.max.fill" : "sun.max")
                    .foregroundStyle(on ? palette.primary : .white)
                    .frame(width: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Custom brightness")
            .accessibilityValue(on ? "On" : "Off")
            Slider(
                value: Binding(get: { Double(filters.wrappedValue.brightness) }, set: {
                    filters.wrappedValue.brightness = Int($0.rounded())
                    filters.wrappedValue.customBrightness = true
                }),
                in: -75 ... 100,
                step: 1
            )
            .accessibilityLabel("Brightness")
            Text(on ? "\(filters.wrappedValue.brightness)" : "Auto")
                .font(.caption.monospacedDigit())
                .frame(minWidth: 34, alignment: .trailing)
                .fixedSize()
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}

/// J2K's filter tab: grayscale, inverted colours and the colour filter, for the series or default.
struct QuickFiltersTab: View {
    let mangaID: Int64

    var body: some View {
        let settings = ReaderSettings.shared
        let filters = filtersBinding(mangaID)
        VStack(alignment: .leading, spacing: 12) {
            QuickSeriesToggle(
                isOn: settings.hasOwnFilters(mangaID),
                ownNote: "Brightness and filters are saved for this series"
            ) { settings.setOwnFilters($0, for: mangaID) }
                .accessibilityIdentifier("quick-series-filters")
            HStack(spacing: 8) {
                QuickToggleChip(
                    title: "Grayscale",
                    systemImage: "circle.lefthalf.filled",
                    isOn: filters.wrappedValue.grayscale
                ) { filters.wrappedValue.grayscale.toggle() }
                QuickToggleChip(
                    title: "Invert",
                    systemImage: "circle.righthalf.filled.inverse",
                    isOn: filters.wrappedValue.invertedColors
                ) { filters.wrappedValue.invertedColors.toggle() }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                QuickToggleChip(
                    title: "Colour filter",
                    systemImage: "camera.filters",
                    isOn: filters.wrappedValue.colorFilter
                ) { filters.wrappedValue.colorFilter.toggle() }
                ColorPicker("Filter colour", selection: Binding(get: { filters.wrappedValue.color }, set: {
                    filters.wrappedValue.color = $0
                    filters.wrappedValue.colorFilter = true
                }))
                .labelsHidden()
                Spacer(minLength: 0)
                Picker("Blend", selection: filters.colorFilterMode) {
                    ForEach(ColorFilterMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
    }
}

// MARK: Rotation and auto-scroll

/// J2K's rotation picker in the reader, which sets the series' own rotation.
struct QuickRotationChip: View {
    let model: ReaderModel

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        let own = model.seriesFlags.orientation
        let shown = ReaderSettings.shared.orientation(for: model.seriesFlags)
        Menu {
            Section("Rotation") {
                Picker("Rotation", selection: Binding(get: { own }, set: set)) {
                    Text("Default (\(ReaderSettings.shared.orientation.title))").tag(ReaderOrientation.default)
                    ForEach(ReaderOrientation.choices) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                }
            }
        } label: {
            QuickChipLabel(systemImage: shown.systemImage, title: shown.title, highlighted: own != .default)
        }
        .accessibilityLabel("Rotation")
        .accessibilityValue(shown.title)
    }

    private func set(_ orientation: ReaderOrientation) {
        var flags = model.seriesFlags
        flags.orientation = orientation
        Task { await model.setSeriesFlags(flags, app: app, preferences: preferences) }
    }
}

/// Auto-scroll's control and speed: the long strip's scrolling speed, or the paged viewer's
/// seconds between pages. Starting it closes the panel, so the pages are in view.
struct QuickAutoScrollRow: View {
    let model: ReaderModel
    let autoScroll: ReaderAutoScroll
    let close: () -> Void

    var body: some View {
        @Bindable var settings = ReaderSettings.shared
        let webtoon = model.readingMode.isWebtoon
        HStack(spacing: 10) {
            QuickToggleChip(
                title: autoScroll.isRunning ? "Pause" : (webtoon ? "Auto-scroll" : "Auto turn"),
                systemImage: autoScroll.isRunning ? "pause.fill" : "play.fill",
                isOn: autoScroll.isRunning
            ) {
                autoScroll.toggle(webtoon: webtoon)
                if autoScroll.isRunning {
                    close()
                }
            }
            .accessibilityIdentifier("quick-auto-scroll")
            if webtoon {
                QuickSeriesSpeedSlider(mangaID: model.mangaID)
            } else {
                Slider(
                    value: Binding(get: { Double(settings.autoPageInterval) }, set: {
                        settings.autoPageInterval = AutoScrollSpeed.clampedInterval(Int($0.rounded()))
                    }),
                    in: Double(AutoScrollSpeed.intervals.lowerBound) ... Double(AutoScrollSpeed.intervals.upperBound),
                    step: 1
                )
                .accessibilityLabel("Seconds per page")
                .accessibilityValue("\(settings.autoPageInterval)")
                Text("\(settings.autoPageInterval)s")
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 30, alignment: .trailing)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

/// The long strip's auto-scroll speed in the reader: saved for the series being read, with a
/// reset back to the default speed once it has its own.
struct QuickSeriesSpeedSlider: View {
    let mangaID: Int64

    var body: some View {
        let settings = ReaderSettings.shared
        let level = settings.autoScrollSpeed(for: mangaID)
        let own = settings.hasOwnAutoScrollSpeed(mangaID)
        Slider(
            value: Binding(get: { Double(level) }, set: {
                settings.setAutoScrollSpeed(Int($0.rounded()), for: mangaID)
            }),
            in: Double(AutoScrollSpeed.levels.lowerBound) ... Double(AutoScrollSpeed.levels.upperBound),
            step: 1
        )
        .accessibilityLabel("Auto-scroll speed")
        .accessibilityValue(own ? "\(level), for this series" : "\(level)")
        .accessibilityIdentifier("quick-auto-scroll-speed")
        Text("\(level)")
            .font(.caption.monospacedDigit())
            .frame(minWidth: 24, alignment: .trailing)
            .foregroundStyle(.white.opacity(own ? 1 : 0.75))
        if own {
            Button {
                settings.resetAutoScrollSpeed(for: mangaID)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Use default auto-scroll speed")
            .accessibilityIdentifier("quick-auto-scroll-reset")
        }
    }
}
