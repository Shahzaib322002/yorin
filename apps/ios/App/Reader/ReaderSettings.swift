import Foundation
import MangaCore
import Observation
import SwiftUI
import UIKit

/// J2K's page scale types (`pref_image_scale_type_key`); raw values are its preference values.
enum PageScaleType: Int, CaseIterable, Identifiable {
    case fitScreen = 1
    case stretch = 2
    case fitWidth = 3
    case fitHeight = 4
    case original = 5
    case smartFit = 6

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .fitScreen: "Fit screen"
        case .stretch: "Stretch"
        case .fitWidth: "Fit width"
        case .fitHeight: "Fit height"
        case .original: "Original size"
        case .smartFit: "Smart fit"
        }
    }
}

/// J2K's zoom start position (`pref_zoom_start_key`): where a page larger than the screen opens.
enum ZoomStart: Int, CaseIterable, Identifiable {
    case automatic = 1
    case left = 2
    case right = 3
    case center = 4

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .left: "Left"
        case .right: "Right"
        case .center: "Center"
        }
    }

    /// Automatic follows the reading direction, as J2K's `zoomTypeFromPreference`.
    func resolved(for mode: ReadingMode) -> ZoomStart {
        guard self == .automatic else { return self }
        switch mode {
        case .leftToRight: return .left
        case .rightToLeft: return .right
        default: return .center
        }
    }
}

/// J2K's colour filter blend modes (`color_filter_mode`).
enum ColorFilterMode: Int, CaseIterable, Identifiable, Codable, Sendable {
    case `default` = 0
    case multiply = 1
    case screen = 2
    case overlay = 3
    case lighten = 4
    case darken = 5

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .default: "Default"
        case .multiply: "Multiply"
        case .screen: "Screen"
        case .overlay: "Overlay"
        case .lighten: "Lighten"
        case .darken: "Darken"
        }
    }

    var blendMode: BlendMode {
        switch self {
        case .default: .normal
        case .multiply: .multiply
        case .screen: .screen
        case .overlay: .overlay
        case .lighten: .lighten
        case .darken: .darken
        }
    }
}

/// A manga's own reader settings, packed in its viewer flags (J2K's `viewer_flags`). The low bits
/// are J2K's: reading mode in bits 0–2 and orientation in bits 3–5, in J2K's encoding so backups
/// round-trip with J2K. This app also keeps the series' scale type, zoom start and crop borders in
/// bits 16–23 and panel by panel reading in bit 24, which J2K masks away and so ignores. Zero in
/// any field means "use the default".
struct SeriesReaderFlags: Equatable {
    static let scaleShift = 16
    static let zoomShift = 19
    static let cropShift = 22
    static let scaleMask = 7 << scaleShift
    static let zoomMask = 7 << zoomShift
    static let cropMask = 3 << cropShift
    static let panelMask = 1 << 24
    /// Every field this app sets per series.
    static let ownedMask = ReadingMode.mask | ReaderOrientation.mask | scaleMask | zoomMask | cropMask | panelMask

    var readingMode: ReadingMode = .default
    /// J2K's per-series rotation; `.default` follows the reader's default.
    var orientation: ReaderOrientation = .default
    var scaleType: PageScaleType?
    var zoomStart: ZoomStart?
    var cropBorders: Bool?
    /// Panel by panel reading in the paged modes.
    var panelByPanel = false

    init(
        readingMode: ReadingMode = .default,
        scaleType: PageScaleType? = nil,
        zoomStart: ZoomStart? = nil,
        cropBorders: Bool? = nil,
        orientation: ReaderOrientation = .default
    ) {
        self.readingMode = readingMode
        self.orientation = orientation
        self.scaleType = scaleType
        self.zoomStart = zoomStart
        self.cropBorders = cropBorders
    }

    /// Reads the flags; J2K's -1 ("never set") reads as all defaults.
    init(viewerFlags: Int) {
        let flags = viewerFlags == -1 ? 0 : viewerFlags
        readingMode = ReadingMode(rawValue: flags & ReadingMode.mask) ?? .default
        orientation = ReaderOrientation(flag: flags)
        scaleType = PageScaleType(rawValue: (flags & Self.scaleMask) >> Self.scaleShift)
        zoomStart = ZoomStart(rawValue: (flags & Self.zoomMask) >> Self.zoomShift)
        switch (flags & Self.cropMask) >> Self.cropShift {
        case 1: cropBorders = false
        case 2: cropBorders = true
        default: cropBorders = nil
        }
        panelByPanel = flags & Self.panelMask != 0
    }

    /// `viewerFlags` with these settings written in, every other bit kept.
    func applied(to viewerFlags: Int) -> Int {
        var flags = (viewerFlags == -1 ? 0 : viewerFlags) & ~Self.ownedMask
        flags |= readingMode.rawValue
        flags |= orientation.flag
        flags |= (scaleType?.rawValue ?? 0) << Self.scaleShift
        flags |= (zoomStart?.rawValue ?? 0) << Self.zoomShift
        flags |= (cropBorders.map { $0 ? 2 : 1 } ?? 0) << Self.cropShift
        flags |= panelByPanel ? Self.panelMask : 0
        return flags
    }

    /// Whether the series has a reading mode, scale, zoom start or crop of its own. Its rotation is
    /// set apart, as J2K's rotation picker, and so is panel by panel reading: neither counts.
    var isCustomized: Bool {
        var display = self
        display.orientation = .default
        display.panelByPanel = false
        return display != SeriesReaderFlags()
    }
}

/// What the viewer shows a page with: the defaults, overridden by the series' own settings.
struct ReaderDisplay: Equatable {
    var scaleType: PageScaleType = .fitScreen
    var zoomStart: ZoomStart = .automatic
    var cropBorders = false
}

/// J2K's double tap animation speed (`pref_double_tap_anim_speed`), in milliseconds.
enum DoubleTapSpeed: Int, CaseIterable, Identifiable {
    case none = 1
    case normal = 500
    case fast = 250

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .none: "No animation"
        case .normal: "Normal"
        case .fast: "Fast"
        }
    }

    var duration: TimeInterval {
        self == .none ? 0 : Double(rawValue) / 1000
    }
}

/// The reader's zoom, crop and filter settings (J2K's paged, long strip and filter settings), kept
/// apart from `AppPreferences`. Keys and encodings are J2K's.
@MainActor
@Observable
final class ReaderSettings {
    static let shared = ReaderSettings()

    @ObservationIgnored let defaults: UserDefaults

    var scaleType: PageScaleType {
        didSet { defaults.set(scaleType.rawValue, forKey: Keys.scaleType) }
    }

    var zoomStart: ZoomStart {
        didSet { defaults.set(zoomStart.rawValue, forKey: Keys.zoomStart) }
    }

    var cropBorders: Bool {
        didSet { defaults.set(cropBorders, forKey: Keys.cropBorders) }
    }

    var cropBordersWebtoon: Bool {
        didSet { defaults.set(cropBordersWebtoon, forKey: Keys.cropBordersWebtoon) }
    }

    /// Taps on the side zones pan a zoomed page before turning it, as J2K's "navigate to pan".
    var navigateToPan: Bool {
        didSet { defaults.set(navigateToPan, forKey: Keys.navigateToPan) }
    }

    /// Double tap zooms in and out. Off, single taps act at once instead of waiting for a second.
    var doubleTapZoom: Bool {
        didSet { defaults.set(doubleTapZoom, forKey: Keys.doubleTapZoom) }
    }

    var doubleTapSpeed: DoubleTapSpeed {
        didSet { defaults.set(doubleTapSpeed.rawValue, forKey: Keys.doubleTapSpeed) }
    }

    /// J2K's page layout for the paged viewers: single, double, or double on wide windows.
    var pageLayout: PageLayout {
        didSet { defaults.set(pageLayout.rawValue, forKey: Keys.pageLayout) }
    }

    /// J2K's "invert double pages": the two pages of a spread swap sides.
    var invertDoublePages: Bool {
        didSet { defaults.set(invertDoublePages, forKey: Keys.invertDoublePages) }
    }

    /// J2K's "shift double pages": each chapter's first page stands alone, so pairs move along by
    /// one (for books whose spreads start on an even page).
    var shiftDoublePages: Bool {
        didSet { defaults.set(shiftDoublePages, forKey: Keys.shiftDoublePages) }
    }

    var customBrightness: Bool {
        didSet { defaults.set(customBrightness, forKey: Keys.customBrightness) }
    }

    /// J2K's range: -75…-1 dims the pages with a black layer, 1…100 sets the screen's brightness.
    var brightness: Int {
        didSet { defaults.set(brightness, forKey: Keys.brightness) }
    }

    var colorFilter: Bool {
        didSet { defaults.set(colorFilter, forKey: Keys.colorFilter) }
    }

    /// ARGB, as J2K stores it.
    var colorFilterValue: Int {
        didSet { defaults.set(colorFilterValue, forKey: Keys.colorFilterValue) }
    }

    var colorFilterMode: ColorFilterMode {
        didSet { defaults.set(colorFilterMode.rawValue, forKey: Keys.colorFilterMode) }
    }

    var grayscale: Bool {
        didSet { defaults.set(grayscale, forKey: Keys.grayscale) }
    }

    var invertedColors: Bool {
        didSet { defaults.set(invertedColors, forKey: Keys.invertedColors) }
    }

    /// J2K's default rotation (`pref_rotation_type_key`), for series without their own.
    var orientation: ReaderOrientation {
        didSet { defaults.set(orientation.rawValue, forKey: Keys.orientation) }
    }

    /// The long strip's auto-scroll speed, a level in `AutoScrollSpeed.levels`.
    var autoScrollSpeed: Int {
        didSet { defaults.set(autoScrollSpeed, forKey: Keys.autoScrollSpeed) }
    }

    /// Series with an auto-scroll speed of their own (set while reading them), by manga ID; the
    /// rest use `autoScrollSpeed`. Kept on this device only.
    var seriesAutoScrollSpeeds: [Int64: Int] {
        didSet { Self.saveSeriesAutoScrollSpeeds(seriesAutoScrollSpeeds, to: defaults) }
    }

    /// "Enhance": the long strip upscales and lightly sharpens pages narrower than the screen.
    var enhancePages: Bool {
        didSet { defaults.set(enhancePages, forKey: Keys.enhancePages) }
    }

    /// Seconds between the paged viewer's timed page turns.
    var autoPageInterval: Int {
        didSet { defaults.set(autoPageInterval, forKey: Keys.autoPageInterval) }
    }

    /// The long strip's gap between pages, in points (`StripWidth.gaps`).
    var webtoonPageGap: Int {
        didSet { defaults.set(webtoonPageGap, forKey: Keys.webtoonPageGap) }
    }

    /// The long strip's side padding on an iPad or in landscape, in percent of the width; -1
    /// follows the side padding set for portrait phones.
    var webtoonWideSidePadding: Int {
        didSet { defaults.set(webtoonWideSidePadding, forKey: Keys.webtoonWideSidePadding) }
    }

    /// iPad: the reader can keep its controls and chapter list in a panel beside the pages.
    var sidePanel: Bool {
        didSet { defaults.set(sidePanel, forKey: Keys.sidePanel) }
    }

    /// Whether the side panel is open (this device only).
    var sidePanelOpen: Bool {
        didSet { defaults.set(sidePanelOpen, forKey: Keys.sidePanelOpen) }
    }

    /// The side panel's width in points, as last dragged (this device only).
    var sidePanelWidth: Double {
        didSet { defaults.set(sidePanelWidth, forKey: Keys.sidePanelWidth) }
    }

    /// The reader's overlay: Regular bars, or Minimal glass controls at the edges.
    var overlayStyle: ReaderOverlayStyle {
        didSet { defaults.set(overlayStyle.rawValue, forKey: Keys.overlayStyle) }
    }

    /// "Show on screen" for the page slider, chapter buttons, rotation lock and crop borders
    /// (the page number is `AppPreferences.showPageNumber`).
    var showPageSlider: Bool {
        didSet { defaults.set(showPageSlider, forKey: Keys.showPageSlider) }
    }

    var showChapterButtons: Bool {
        didSet { defaults.set(showChapterButtons, forKey: Keys.showChapterButtons) }
    }

    var showRotationLock: Bool {
        didSet { defaults.set(showRotationLock, forKey: Keys.showRotationLock) }
    }

    var showCropButton: Bool {
        didSet { defaults.set(showCropButton, forKey: Keys.showCropButton) }
    }

    /// Dragging the pages hides the controls.
    var hideControlsWhenScrolling: Bool {
        didSet { defaults.set(hideControlsWhenScrolling, forKey: Keys.hideControlsWhenScrolling) }
    }

    /// Where Minimal's page slider and shortcuts column sit: left, right or along the bottom.
    var minimalSliderSide: ReaderMinimalSliderSide {
        didSet { defaults.set(minimalSliderSide.rawValue, forKey: Keys.minimalSliderSide) }
    }

    /// How high Minimal's side column sits (low, lower middle, middle, high).
    var minimalSliderPlacement: ReaderMinimalSliderPlacement {
        didSet { defaults.set(minimalSliderPlacement.rawValue, forKey: Keys.minimalSliderPlacement) }
    }

    /// The side the reader picked for the gear and its buttons; nil (nothing stored) follows the slider.
    var minimalButtonsSideChoice: ReaderMinimalButtonsSide? {
        didSet {
            if let choice = minimalButtonsSideChoice {
                defaults.set(choice.rawValue, forKey: Keys.minimalButtonsSide)
            } else {
                defaults.removeObject(forKey: Keys.minimalButtonsSide)
            }
        }
    }

    /// The side of the gear and its buttons: the choice, else opposite the slider as before.
    var minimalButtonsSide: ReaderMinimalButtonsSide {
        get { minimalButtonsSideChoice ?? .standard(sliderSide: minimalSliderSide) }
        set { minimalButtonsSideChoice = newValue }
    }

    /// The buttons under Minimal's gear, in order (at most `ReaderMinimalButton.maxCount`).
    var minimalButtons: [ReaderMinimalButton] {
        didSet {
            // @Observable routes this assignment back through didSet: only assign when it changes the list.
            let clean = ReaderMinimalButton.list(rawValues: minimalButtons.map(\.rawValue))
            if clean != minimalButtons {
                minimalButtons = clean
                return
            }
            defaults.set(clean.map(\.rawValue), forKey: Keys.minimalButtons)
        }
    }

    /// What each gesture on Minimal's shortcuts button does.
    var shortcuts: ReaderShortcutMap {
        didSet { defaults.set(shortcuts.rawValues, forKey: Keys.shortcuts) }
    }

    /// Series with brightness and filters of their own, by manga ID.
    var seriesFilters: [Int64: ReaderFilterConfig] {
        didSet { Self.saveSeriesFilters(seriesFilters, to: defaults) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Read as numbers whatever their stored form (a launch argument is a string).
        func number(_ key: String, _ fallback: Int) -> Int {
            defaults.object(forKey: key) == nil ? fallback : defaults.integer(forKey: key)
        }
        orientation = ReaderOrientation(rawValue: number(Keys.orientation, 1)) ?? .free
        autoScrollSpeed = AutoScrollSpeed.clampedLevel(number(Keys.autoScrollSpeed, AutoScrollSpeed.defaultLevel))
        autoPageInterval = AutoScrollSpeed.clampedInterval(
            number(Keys.autoPageInterval, AutoScrollSpeed.defaultInterval)
        )
        seriesFilters = Self.loadSeriesFilters(from: defaults)
        seriesAutoScrollSpeeds = Self.loadSeriesAutoScrollSpeeds(from: defaults)
        enhancePages = defaults.bool(forKey: Keys.enhancePages)
        webtoonPageGap = StripWidth.clampedGap(number(Keys.webtoonPageGap, 0))
        webtoonWideSidePadding = StripWidth.clampedWidePadding(number(Keys.webtoonWideSidePadding, -1))
        sidePanel = defaults.bool(forKey: Keys.sidePanel)
        sidePanelOpen = defaults.object(forKey: Keys.sidePanelOpen) as? Bool ?? true
        sidePanelWidth = defaults.object(forKey: Keys.sidePanelWidth) == nil
            ? Double(ReaderPanelLayout.defaultWidth) : defaults.double(forKey: Keys.sidePanelWidth)
        scaleType = PageScaleType(rawValue: defaults.object(forKey: Keys.scaleType) as? Int ?? 1) ?? .fitScreen
        zoomStart = ZoomStart(rawValue: defaults.object(forKey: Keys.zoomStart) as? Int ?? 1) ?? .automatic
        cropBorders = defaults.bool(forKey: Keys.cropBorders)
        cropBordersWebtoon = defaults.bool(forKey: Keys.cropBordersWebtoon)
        navigateToPan = defaults.object(forKey: Keys.navigateToPan) as? Bool ?? true
        doubleTapZoom = defaults.object(forKey: Keys.doubleTapZoom) as? Bool ?? true
        doubleTapSpeed = DoubleTapSpeed(rawValue: defaults.object(forKey: Keys.doubleTapSpeed) as? Int ?? 500)
            ?? .normal
        // Automatic on iPad, where landscape has room for two pages; phones keep one page.
        pageLayout = PageLayout(rawValue: defaults.object(forKey: Keys.pageLayout) as? Int
            ?? (UIDevice.current.userInterfaceIdiom == .pad ? PageLayout.automatic : .single).rawValue) ?? .single
        invertDoublePages = defaults.bool(forKey: Keys.invertDoublePages)
        shiftDoublePages = defaults.bool(forKey: Keys.shiftDoublePages)
        customBrightness = defaults.bool(forKey: Keys.customBrightness)
        brightness = defaults.integer(forKey: Keys.brightness)
        colorFilter = defaults.bool(forKey: Keys.colorFilter)
        colorFilterValue = defaults.integer(forKey: Keys.colorFilterValue)
        colorFilterMode = ColorFilterMode(rawValue: defaults.integer(forKey: Keys.colorFilterMode)) ?? .default
        grayscale = defaults.bool(forKey: Keys.grayscale)
        invertedColors = defaults.bool(forKey: Keys.invertedColors)
        overlayStyle = ReaderOverlayStyle(rawValue: defaults.string(forKey: Keys.overlayStyle) ?? "") ?? .regular
        showPageSlider = defaults.object(forKey: Keys.showPageSlider) as? Bool ?? true
        showChapterButtons = defaults.object(forKey: Keys.showChapterButtons) as? Bool ?? true
        showRotationLock = defaults.object(forKey: Keys.showRotationLock) as? Bool ?? true
        showCropButton = defaults.object(forKey: Keys.showCropButton) as? Bool ?? false
        hideControlsWhenScrolling = defaults.object(forKey: Keys.hideControlsWhenScrolling) as? Bool ?? true
        shortcuts = ReaderShortcutMap(rawValues: defaults
            .dictionary(forKey: Keys.shortcuts) as? [String: String] ?? [:])
        minimalSliderSide = ReaderMinimalSliderSide(stored: defaults.string(forKey: Keys.minimalSliderSide))
        minimalSliderPlacement = .init(stored: defaults.string(forKey: Keys.minimalSliderPlacement))
        minimalButtonsSideChoice = ReaderMinimalButtonsSide(stored: defaults.string(forKey: Keys.minimalButtonsSide))
        minimalButtons = Self.minimalButtons(in: defaults)
    }

    /// The stored Minimal buttons; a reader that never chose any gets what the old "Show on screen"
    /// toggles showed, once.
    private static func minimalButtons(in defaults: UserDefaults) -> [ReaderMinimalButton] {
        if let stored = defaults.stringArray(forKey: Keys.minimalButtons) {
            return ReaderMinimalButton.list(rawValues: stored)
        }
        let migrated = ReaderMinimalButton.migrated(
            showRotationLock: defaults.object(forKey: Keys.showRotationLock) as? Bool ?? true,
            showCropBorders: defaults.object(forKey: Keys.showCropButton) as? Bool ?? false,
            rotationLockSupported: OrientationLock.isSupported
        )
        defaults.set(migrated.map(\.rawValue), forKey: Keys.minimalButtons)
        return migrated
    }

    /// The "Show on screen" toggles; the page number is passed in, as it lives in the preferences.
    func visibility(pageNumber: Bool) -> ReaderOverlayVisibility {
        ReaderOverlayVisibility(
            pageSlider: showPageSlider,
            chapterButtons: showChapterButtons,
            rotationLock: showRotationLock,
            cropBorders: showCropButton,
            pageNumber: pageNumber
        )
    }

    /// The settings a page is shown with in `mode`, the series' own winning over the defaults.
    func display(for series: SeriesReaderFlags, mode: ReadingMode) -> ReaderDisplay {
        ReaderDisplay(
            scaleType: series.scaleType ?? scaleType,
            zoomStart: (series.zoomStart ?? zoomStart).resolved(for: mode),
            cropBorders: series.cropBorders ?? (mode.isWebtoon ? cropBordersWebtoon : cropBorders)
        )
    }

    /// The rotation a series is read in: its own, or the default.
    func orientation(for series: SeriesReaderFlags) -> ReaderOrientation {
        series.orientation == .default ? orientation : series.orientation
    }

    nonisolated static func color(argb: Int) -> Color {
        let value = UInt32(truncatingIfNeeded: argb)
        return Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: Double(value >> 24) / 255
        )
    }

    nonisolated static func argb(_ color: Color) -> Int {
        let resolved = color.resolve(in: EnvironmentValues())
        func byte(_ value: Float) -> UInt32 {
            UInt32((min(max(value, 0), 1) * 255).rounded())
        }
        let value = byte(resolved.opacity) << 24 | byte(resolved.red) << 16 | byte(resolved.green) << 8
            | byte(resolved.blue)
        return Int(Int32(bitPattern: value))
    }

    /// J2K's dimming layer opacity for a brightness below zero.
    nonisolated static func dimming(brightness: Int) -> Double {
        brightness < 0 ? min(Double(-brightness) * 2.56, 255) / 255 : 0
    }

    enum Keys {
        static let scaleType = "pref_image_scale_type_key"
        static let zoomStart = "pref_zoom_start_key"
        static let cropBorders = "crop_borders"
        static let cropBordersWebtoon = "crop_borders_webtoon"
        static let navigateToPan = "navigate_pan"
        static let doubleTapZoom = "reader_double_tap_zoom"
        static let doubleTapSpeed = "pref_double_tap_anim_speed"
        static let pageLayout = "page_layout"
        static let invertDoublePages = "invert_double_pages"
        static let shiftDoublePages = "shift_double_pages"
        static let customBrightness = "pref_custom_brightness_key"
        static let brightness = "custom_brightness_value"
        static let colorFilter = "pref_color_filter_key"
        static let colorFilterValue = "color_filter_value"
        static let colorFilterMode = "color_filter_mode"
        static let grayscale = "pref_grayscale"
        static let invertedColors = "pref_inverted_colors"
        static let orientation = "pref_rotation_type_key"
        static let autoScrollSpeed = "reader_auto_scroll_speed"
        static let autoPageInterval = "reader_auto_page_interval"
        static let seriesFilters = "reader_series_filters"
        static let seriesAutoScrollSpeeds = "reader_series_auto_scroll_speeds"
        static let enhancePages = "reader_enhance_pages"
        static let webtoonPageGap = "reader_webtoon_page_gap"
        static let webtoonWideSidePadding = "reader_webtoon_wide_side_padding"
        static let sidePanel = "reader_side_panel"
        static let sidePanelOpen = "reader_side_panel_open"
        static let sidePanelWidth = "reader_side_panel_width"
        static let overlayStyle = "reader_overlay_style"
        static let showPageSlider = "reader_show_page_slider"
        static let showChapterButtons = "reader_show_chapter_buttons"
        static let showRotationLock = "reader_show_rotation_lock"
        static let showCropButton = "reader_show_crop_button"
        static let hideControlsWhenScrolling = "reader_hide_controls_when_scrolling"
        static let shortcuts = "reader_shortcuts"
        static let minimalSliderSide = "reader_minimal_slider_side"
        static let minimalSliderPlacement = "reader_minimal_slider_placement"
        static let minimalButtons = "reader_minimal_buttons"
        static let minimalButtonsSide = "reader_minimal_buttons_side"
    }
}
