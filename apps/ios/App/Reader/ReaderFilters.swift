import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// J2K's reader filters (custom brightness, colour filter, grayscale, inverted colours) as one
/// value, so a series can keep its own set apart from the defaults.
struct ReaderFilterConfig: Codable, Equatable, Sendable {
    var customBrightness = false
    /// J2K's range: -75…-1 dims the pages with a black layer, 1…100 sets the screen's brightness.
    var brightness = 0
    var colorFilter = false
    /// ARGB, as J2K stores it.
    var colorFilterValue = 0
    var colorFilterMode = ColorFilterMode.default
    var grayscale = false
    var invertedColors = false

    init(
        customBrightness: Bool = false,
        brightness: Int = 0,
        colorFilter: Bool = false,
        colorFilterValue: Int = 0,
        colorFilterMode: ColorFilterMode = .default,
        grayscale: Bool = false,
        invertedColors: Bool = false
    ) {
        self.customBrightness = customBrightness
        self.brightness = brightness
        self.colorFilter = colorFilter
        self.colorFilterValue = colorFilterValue
        self.colorFilterMode = colorFilterMode
        self.grayscale = grayscale
        self.invertedColors = invertedColors
    }

    /// Missing fields (an older save) read as their defaults.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        customBrightness = try container.decodeIfPresent(Bool.self, forKey: .customBrightness) ?? false
        brightness = try container.decodeIfPresent(Int.self, forKey: .brightness) ?? 0
        colorFilter = try container.decodeIfPresent(Bool.self, forKey: .colorFilter) ?? false
        colorFilterValue = try container.decodeIfPresent(Int.self, forKey: .colorFilterValue) ?? 0
        colorFilterMode = try container.decodeIfPresent(Int.self, forKey: .colorFilterMode)
            .flatMap(ColorFilterMode.init(rawValue:)) ?? .default
        grayscale = try container.decodeIfPresent(Bool.self, forKey: .grayscale) ?? false
        invertedColors = try container.decodeIfPresent(Bool.self, forKey: .invertedColors) ?? false
    }

    /// How dark the black layer over the pages is.
    var dimming: Double {
        customBrightness ? ReaderSettings.dimming(brightness: brightness) : 0
    }

    /// The screen brightness to read at, nil to keep the user's own. J2K: positive values are the
    /// brightness, negative ones dim from the lowest.
    var screenBrightness: CGFloat? {
        guard customBrightness, brightness != 0 else { return nil }
        return brightness > 0 ? CGFloat(brightness) / 100 : 0.01
    }

    /// The colour filter as a SwiftUI colour.
    var color: Color {
        get { ReaderSettings.color(argb: colorFilterValue) }
        set { colorFilterValue = ReaderSettings.argb(newValue) }
    }

    /// Whether anything is drawn over the page images (dimming aside, which covers the screen).
    var changesPages: Bool {
        grayscale || invertedColors || colorFilter
    }
}

extension ReaderSettings {
    /// The default filters, kept in J2K's keys.
    var globalFilters: ReaderFilterConfig {
        get {
            ReaderFilterConfig(
                customBrightness: customBrightness,
                brightness: brightness,
                colorFilter: colorFilter,
                colorFilterValue: colorFilterValue,
                colorFilterMode: colorFilterMode,
                grayscale: grayscale,
                invertedColors: invertedColors
            )
        }
        set {
            if customBrightness != newValue.customBrightness {
                customBrightness = newValue.customBrightness
            }
            if brightness != newValue.brightness {
                brightness = newValue.brightness
            }
            if colorFilter != newValue.colorFilter {
                colorFilter = newValue.colorFilter
            }
            if colorFilterValue != newValue.colorFilterValue {
                colorFilterValue = newValue.colorFilterValue
            }
            if colorFilterMode != newValue.colorFilterMode {
                colorFilterMode = newValue.colorFilterMode
            }
            if grayscale != newValue.grayscale {
                grayscale = newValue.grayscale
            }
            if invertedColors != newValue.invertedColors {
                invertedColors = newValue.invertedColors
            }
        }
    }

    /// The filters a series is read with: its own, or the defaults.
    func filters(for mangaID: Int64?) -> ReaderFilterConfig {
        mangaID.flatMap { seriesFilters[$0] } ?? globalFilters
    }

    func hasOwnFilters(_ mangaID: Int64?) -> Bool {
        mangaID.map { seriesFilters[$0] != nil } ?? false
    }

    /// Changes the filters the series is read with: its own when it has them, else the defaults.
    func setFilters(_ filters: ReaderFilterConfig, for mangaID: Int64?) {
        if let mangaID, seriesFilters[mangaID] != nil {
            seriesFilters[mangaID] = filters
        } else {
            globalFilters = filters
        }
    }

    /// On: the series keeps the filters it shows now. Off: it goes back to the defaults.
    func setOwnFilters(_ on: Bool, for mangaID: Int64) {
        guard on != hasOwnFilters(mangaID) else { return }
        seriesFilters[mangaID] = on ? globalFilters : nil
    }

    nonisolated static func loadSeriesFilters(from defaults: UserDefaults) -> [Int64: ReaderFilterConfig] {
        guard let data = defaults.data(forKey: Keys.seriesFilters),
              let stored = try? JSONDecoder().decode([String: ReaderFilterConfig].self, from: data)
        else { return [:] }
        return Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in Int64(key).map { ($0, value) } })
    }

    nonisolated static func saveSeriesFilters(_ filters: [Int64: ReaderFilterConfig], to defaults: UserDefaults) {
        guard !filters.isEmpty else {
            defaults.removeObject(forKey: Keys.seriesFilters)
            return
        }
        let stored = Dictionary(uniqueKeysWithValues: filters.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Keys.seriesFilters)
        }
    }
}

/// J2K's dimming below the lowest screen brightness: a black layer over the reading area, under
/// the menu. The other filters are drawn on the page images themselves.
struct ReaderDimOverlay: View {
    let mangaID: Int64

    var body: some View {
        let dimming = ReaderSettings.shared.filters(for: mangaID).dimming
        Color.black.opacity(dimming)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// J2K's grayscale, inverted colours and colour filter on a page image (the long strip's).
    func pageFilters(_ filters: ReaderFilterConfig) -> some View {
        modifier(PageFilterModifier(filters: filters))
    }
}

private struct PageFilterModifier: ViewModifier {
    let filters: ReaderFilterConfig

    func body(content: Content) -> some View {
        Group {
            if filters.invertedColors {
                content.grayscale(filters.grayscale ? 1 : 0).colorInvert()
            } else {
                content.grayscale(filters.grayscale ? 1 : 0)
            }
        }
        .overlay {
            if filters.colorFilter {
                filters.color.blendMode(filters.colorFilterMode.blendMode).allowsHitTesting(false)
            }
        }
    }
}

/// The same filters for the paged viewer's UIKit pages, drawn into the page image with Core Image
/// (layer blend modes are not available to UIKit views), so they zoom with the page and leave the
/// background around it alone.
enum PageFilterRenderer {
    /// Works in sRGB rather than linear light, so inverting and blending match J2K's colour matrix
    /// and the long strip's SwiftUI filters.
    private nonisolated(unsafe) static let context = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
    ])

    /// The image with grayscale, inverted colours and the colour filter applied, in J2K's order;
    /// the image itself when nothing changes it.
    nonisolated static func render(_ image: UIImage, filters: ReaderFilterConfig) -> UIImage {
        guard filters.changesPages, let cgImage = image.cgImage else { return image }
        var output = CIImage(cgImage: cgImage)
        let extent = output.extent
        if filters.grayscale {
            let mono = CIFilter.colorControls()
            mono.inputImage = output
            mono.saturation = 0
            output = mono.outputImage ?? output
        }
        if filters.invertedColors {
            let invert = CIFilter.colorInvert()
            invert.inputImage = output
            output = invert.outputImage ?? output
        }
        if filters.colorFilter {
            let value = UInt32(truncatingIfNeeded: filters.colorFilterValue)
            func channel(_ shift: UInt32) -> CGFloat {
                CGFloat((value >> shift) & 0xFF) / 255
            }
            let alpha = channel(24)
            // Premultiplied, as Core Image works.
            let tint = CIImage(color: CIColor(
                red: channel(16) * alpha,
                green: channel(8) * alpha,
                blue: channel(0) * alpha,
                alpha: alpha
            )).cropped(to: extent)
            let blend = filters.colorFilterMode.blendFilter
            blend.setValue(tint, forKey: kCIInputImageKey)
            blend.setValue(output, forKey: kCIInputBackgroundImageKey)
            output = blend.outputImage ?? output
        }
        guard let rendered = context.createCGImage(output.cropped(to: extent), from: extent) else { return image }
        return UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
    }
}

extension ColorFilterMode {
    /// The Core Image filter laying the colour over the page.
    nonisolated var blendFilter: CIFilter {
        switch self {
        case .default: CIFilter.sourceOverCompositing()
        case .multiply: CIFilter.multiplyBlendMode()
        case .screen: CIFilter.screenBlendMode()
        case .overlay: CIFilter.overlayBlendMode()
        case .lighten: CIFilter.lightenBlendMode()
        case .darken: CIFilter.darkenBlendMode()
        }
    }
}

/// J2K's custom brightness above zero: sets the screen's brightness while reading, and puts the
/// user's own back when the reader closes or the app leaves the foreground.
@MainActor
enum ScreenBrightness {
    private static var saved: CGFloat?

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    static func apply(_ filters: ReaderFilterConfig) {
        guard let screen else { return }
        guard let brightness = filters.screenBrightness else {
            restore()
            return
        }
        if saved == nil {
            saved = screen.brightness
        }
        screen.brightness = brightness
    }

    static func restore() {
        guard let saved, let screen else { return }
        screen.brightness = saved
        self.saved = nil
    }
}
