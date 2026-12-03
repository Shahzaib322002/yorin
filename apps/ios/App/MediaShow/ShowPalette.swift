import SwiftUI
import UIKit

/// The show page's background colour: the strongest hue in the poster, eased into a calm tint for the theme. Plain
/// maths on RGB triples so it runs in unit tests; the page feeds it a 48 px copy of the art. Same numbers as Android.
enum ShowPalette {
    struct RGB: Hashable, Sendable {
        var red: Int
        var green: Int
        var blue: Int

        init(_ red: Int, _ green: Int, _ blue: Int) {
            self.red = min(255, max(0, red))
            self.green = min(255, max(0, green))
            self.blue = min(255, max(0, blue))
        }

        var color: Color {
            Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
        }
    }

    static let buckets = 24
    static let minSaturation = 0.18
    static let minValue = 0.12
    static let maxValue = 0.98
    /// Below this share of colourful pixels the art counts as grey and the page keeps its own colours.
    static let minColourfulShare = 0.04

    /// The dominant colourful colour, or nil for grey, near-black or empty art. Pixels are weighted by
    /// saturation × brightness, so a small vivid area beats a large muddy one but a single speck doesn't.
    static func dominant(_ pixels: [RGB]) -> RGB? {
        guard !pixels.isEmpty else { return nil }
        var weight = [Double](repeating: 0, count: buckets)
        var red = weight
        var green = weight
        var blue = weight
        var colourful = 0
        for pixel in pixels {
            let colour = hsv(pixel)
            guard colour.saturation >= minSaturation, colour.value >= minValue, colour.value <= maxValue
            else { continue }
            colourful += 1
            let bucket = min(buckets - 1, max(0, Int(colour.hue / 360 * Double(buckets))))
            let amount = colour.saturation * colour.value
            weight[bucket] += amount
            red[bucket] += amount * Double(pixel.red)
            green[bucket] += amount * Double(pixel.green)
            blue[bucket] += amount * Double(pixel.blue)
        }
        guard Double(colourful) / Double(pixels.count) >= minColourfulShare else { return nil }
        // Neighbouring buckets count together so a hue sitting on a bucket edge isn't split in two.
        let score = { (index: Int) in
            weight[index] + 0.5 * (weight[(index + 1) % buckets] + weight[(index + buckets - 1) % buckets])
        }
        guard let best = (0 ..< buckets).max(by: { score($0) < score($1) }), weight[best] > 0 else { return nil }
        let total = weight[best]
        return RGB(
            Int((red[best] / total).rounded()),
            Int((green[best] / total).rounded()),
            Int((blue[best] / total).rounded())
        )
    }

    /// `colour` as the page tint: dark → a deep shade (lightness 0.22–0.30, saturation ≤ 0.55), light → a pale wash
    /// (lightness 0.88–0.92, saturation ≤ 0.45).
    static func tint(_ colour: RGB, dark: Bool) -> RGB {
        let hsl = hsl(colour)
        return fromHSL(
            hue: hsl.hue,
            saturation: min(hsl.saturation, dark ? 0.55 : 0.45),
            lightness: dark ? min(0.30, max(0.22, hsl.lightness)) : min(0.92, max(0.88, hsl.lightness))
        )
    }

    /// `#rrggbb` (AniList's cover colour), or nil.
    static func parseHex(_ hex: String?) -> RGB? {
        guard var digits = hex else { return nil }
        if digits.hasPrefix("#") {
            digits.removeFirst()
        }
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        return RGB((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
    }

    /// The poster's colour, else AniList's cover colour, else nil (the theme's own background).
    static func pick(sampled: RGB?, aniListColour: String?) -> RGB? {
        sampled ?? parseHex(aniListColour)
    }

    /// The page colour: the tint mixed 75 % (dark) / 85 % (light) into the background, or the background itself.
    static func pageColour(_ picked: RGB?, background: RGB, dark: Bool) -> RGB {
        guard let picked else { return background }
        let tinted = tint(picked, dark: dark)
        let ratio = dark ? 0.75 : 0.85
        let mix = { (from: Int, to: Int) in Int((Double(from) + (Double(to) - Double(from)) * ratio).rounded()) }
        return RGB(
            mix(background.red, tinted.red),
            mix(background.green, tinted.green),
            mix(background.blue, tinted.blue)
        )
    }

    // MARK: Colour spaces

    struct HSV {
        var hue: Double
        var saturation: Double
        var value: Double
    }

    struct HSL {
        var hue: Double
        var saturation: Double
        var lightness: Double
    }

    static func hsv(_ pixel: RGB) -> HSV {
        let red = Double(pixel.red) / 255
        let green = Double(pixel.green) / 255
        let blue = Double(pixel.blue) / 255
        let maxC = max(red, green, blue)
        let delta = maxC - min(red, green, blue)
        return HSV(
            hue: hue(red, green, blue, maxC: maxC, delta: delta),
            saturation: maxC == 0 ? 0 : delta / maxC,
            value: maxC
        )
    }

    static func hsl(_ colour: RGB) -> HSL {
        let red = Double(colour.red) / 255
        let green = Double(colour.green) / 255
        let blue = Double(colour.blue) / 255
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let lightness = (maxC + minC) / 2
        let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * lightness - 1))
        return HSL(
            hue: hue(red, green, blue, maxC: maxC, delta: delta),
            saturation: min(1, max(0, saturation)),
            lightness: lightness
        )
    }

    private static func hue(_ red: Double, _ green: Double, _ blue: Double, maxC: Double, delta: Double) -> Double {
        guard delta > 0 else { return 0 }
        let value = switch maxC {
        case red: 60 * ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        case green: 60 * ((blue - red) / delta + 2)
        default: 60 * ((red - green) / delta + 4)
        }
        return value < 0 ? value + 360 : value
    }

    static func fromHSL(hue: Double, saturation: Double, lightness: Double) -> RGB {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let second = chroma * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
        let match = lightness - chroma / 2
        let (red, green, blue) = switch Int(hue / 60) {
        case 0: (chroma, second, 0.0)
        case 1: (second, chroma, 0.0)
        case 2: (0.0, chroma, second)
        case 3: (0.0, second, chroma)
        case 4: (second, 0.0, chroma)
        default: (chroma, 0.0, second)
        }
        return RGB(
            Int(((red + match) * 255).rounded()),
            Int(((green + match) * 255).rounded()),
            Int(((blue + match) * 255).rounded())
        )
    }
}

/// Samples posters into `ShowPalette` colours, remembered by URL so reopening a title paints at once.
@MainActor
enum ShowPaletteSampler {
    private static var cache: [String: ShowPalette.RGB] = [:]

    static func cached(_ url: String?) -> ShowPalette.RGB? {
        url.flatMap { cache[$0] }
    }

    static func sample(_ url: String?) async -> ShowPalette.RGB? {
        guard let url else { return nil }
        if let hit = cache[url] {
            return hit
        }
        guard let image = await MediaImages.load(url) else { return nil }
        let pixels = await Task.detached(priority: .utility) { pixels(of: image, side: 48) }.value
        guard let colour = ShowPalette.dominant(pixels) else { return nil }
        if cache.count > 60 {
            cache.removeAll()
        }
        cache[url] = colour
        return colour
    }

    /// The image drawn into a `side`-px square, as opaque RGB pixels.
    nonisolated static func pixels(of image: UIImage, side: Int) -> [ShowPalette.RGB] {
        guard let cgImage = image.cgImage else { return [] }
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }
        var result: [ShowPalette.RGB] = []
        result.reserveCapacity(side * side)
        for index in stride(from: 0, to: data.count, by: 4) where data[index + 3] >= 128 {
            let red = Int(data[index])
            let green = Int(data[index + 1])
            let blue = Int(data[index + 2])
            result.append(ShowPalette.RGB(red, green, blue))
        }
        return result
    }
}

extension Color {
    /// This colour's RGB in the given scheme, for mixing with `ShowPalette`.
    func showRGB(dark: Bool) -> ShowPalette.RGB {
        let resolved = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return ShowPalette.RGB(Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}
