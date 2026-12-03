import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// `ShioriCards/manifest.json` (tools/cards/CODEX_ASSET_PROMPT.md). The apps read every path, blend
/// mode, opacity, colour and font from it, so a new pack needs no code change.
struct CardManifest: Decodable, Equatable, Sendable {
    struct Canvas: Decodable, Equatable, Sendable {
        var width: Double
        var height: Double
        var cornerRadius: Double

        var size: CGSize {
            CGSize(width: width, height: height)
        }
    }

    typealias Rect = CardManifestRect

    struct Circle: Decodable, Equatable, Sendable {
        var cx: Double
        var cy: Double
        var size: Double

        var cgRect: CGRect {
            CGRect(x: cx - size / 2, y: cy - size / 2, width: size, height: size)
        }
    }

    /// Full-art layout: the art fills the card inside a thin frame; the gem and the seal sit
    /// over its top corners and the name banner over its bottom.
    struct Regions: Decodable, Equatable, Sendable {
        var art: Rect
        var badge: Circle
        var emblem: Circle
        var banner: Rect
    }

    struct Fonts: Decodable, Equatable, Sendable {
        /// The display face for card names; nil → the system font.
        var name: String?
    }

    struct TextColors: Decodable, Equatable, Sendable {
        var name: String
        var body: String
        var muted: String
    }

    /// The name banner's gradient: clear at its top, `color` at `opacity` at its bottom.
    struct Scrim: Decodable, Equatable, Sendable {
        var color: String
        var opacity: Double

        static let standard = Scrim(color: "#0F0E17", opacity: 0.78)
    }

    struct Grade: Decodable, Equatable, Sendable {
        var base: String
        var frame: String
        var badge: String
        var glow: String
        var text: TextColors
        var bannerScrim: Scrim?
        var wordmark: String
        var wordmarkTint: String?
        var accent: String
    }

    struct Theme: Decodable, Equatable, Sendable {
        /// The theme's frame ornament; packs without ornaments leave it out (the layer is skipped).
        var ornament: String?
        var emblem: String
        var accent: String
        var preferredEffects: [String]?
    }

    enum Layer: String, Decodable, Sendable {
        /// Above the art, below the frame (clipped to the card).
        case under
        /// Above the art, clipped to the art window.
        case art
        /// On the frame only (the card minus the art window).
        case frame
        /// The whole card, on top of everything.
        case over
    }

    enum Blend: String, Decodable, Sendable {
        case normal, screen, multiply, overlay, softLight, add
    }

    enum Animation: String, Decodable, Sendable {
        case none, tilt, twinkle, drift, rise, fall, flicker, pulse, rotate, jitter
    }

    struct Effect: Decodable, Equatable, Sendable {
        var file: String
        var tile: Bool
        var layer: Layer
        var blend: Blend
        var opacity: Double
        var animation: Animation
        var frames: [String]?
        var tintWithAccent: Bool?
    }

    struct Masks: Decodable, Equatable, Sendable {
        var art: String
        var card: String
    }

    var version: Int
    /// "modern-fullart" for the current layout (informational).
    var style: String?
    var canvas: Canvas
    var regions: Regions
    var fonts: Fonts?
    var grades: [String: Grade]
    var themes: [String: Theme]
    var effects: [String: Effect]
    var back: String
    var masks: Masks

    func grade(_ grade: CardGrade) -> Grade? {
        grades[grade.rawValue]
    }

    func theme(_ theme: CardTheme) -> Theme? {
        themes[theme.rawValue] ?? themes[CardTheme.neutral.rawValue]
    }
}

/// The bundled pack: the manifest and its images, decoded once and kept.
final class CardPack: @unchecked Sendable {
    static let folderName = "ShioriCards"
    /// The app's pack; nil when the bundle has none (it always should).
    static let bundled: CardPack? = Bundle.main.url(forResource: folderName, withExtension: nil)
        .flatMap { try? CardPack(root: $0) }

    let root: URL
    let manifest: CardManifest
    /// The PostScript name of the pack's name font, registered on load.
    let nameFont: String?
    private let lock = NSLock()
    private var images: [String: CGImage] = [:]

    init(root: URL) throws {
        self.root = root
        manifest = try JSONDecoder().decode(
            CardManifest.self,
            from: Data(contentsOf: root.appendingPathComponent("manifest.json"))
        )
        nameFont = manifest.fonts?.name.flatMap { Self.registerFont(root.appendingPathComponent($0)) }
    }

    /// The image at a manifest path, decoded once.
    func image(_ path: String?) -> CGImage? {
        guard let path, !path.isEmpty else { return nil }
        if let cached = lock.withLock({ images[path] }) {
            return cached
        }
        let url = root.appendingPathComponent(path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(
                  source,
                  0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              )
        else { return nil }
        lock.withLock { images[path] = image }
        return image
    }

    /// Registers a font file for this process and returns its PostScript name.
    private static func registerFont(_ url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path),
              let provider = CGDataProvider(url: url as CFURL),
              let font = CGFont(provider) else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return font.postScriptName as String?
    }
}

/// A manifest rectangle (`x`, `y`, `w`, `h`, optional `cornerRadius`).
struct CardManifestRect: Decodable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var cornerRadius: Double?

    enum CodingKeys: String, CodingKey {
        case x, y, cornerRadius
        case width = "w"
        case height = "h"
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
