import UIKit

/// The grey bars in an uploaded card-art JPEG (the crop zoomed out past aspect-fill): the
/// fraction of the width covered on the left and right, and of the height on top and bottom,
/// each 0…0.5. Sent to pull-card as `art_fill` and stored as `cards.scores.art_fill`.
struct CardArtFill: Codable, Equatable, Hashable, Sendable {
    var left: Double = 0
    var top: Double = 0
    var right: Double = 0
    var bottom: Double = 0

    static let none = CardArtFill()

    /// The bars' colour, #808080.
    static let grey = CGColor(srgbRed: 128 / 255, green: 128 / 255, blue: 128 / 255, alpha: 1)

    init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// Missing sides read as 0.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        left = try container.decodeIfPresent(Double.self, forKey: .left) ?? 0
        top = try container.decodeIfPresent(Double.self, forKey: .top) ?? 0
        right = try container.decodeIfPresent(Double.self, forKey: .right) ?? 0
        bottom = try container.decodeIfPresent(Double.self, forKey: .bottom) ?? 0
    }

    /// No bars.
    var isEmpty: Bool {
        left <= 0 && top <= 0 && right <= 0 && bottom <= 0
    }

    /// A side's fraction as sent: 0…0.5, below 0.005 → 0, else rounded to 3 decimals.
    static func normalized(_ value: Double) -> Double {
        guard value.isFinite, value >= 0.005 else { return 0 }
        return (min(value, 0.5) * 1000).rounded() / 1000
    }

    /// The bars around `image` (where the panel is drawn, in output pixels) in an output of `size`.
    static func of(image: CGRect, in size: CGSize) -> CardArtFill {
        guard size.width > 0, size.height > 0 else { return .none }
        return CardArtFill(
            left: normalized(Double(image.minX / size.width)),
            top: normalized(Double(image.minY / size.height)),
            right: normalized(Double((size.width - image.maxX) / size.width)),
            bottom: normalized(Double((size.height - image.maxY) / size.height))
        )
    }

    /// The panel inside an art JPEG of `size` pixels: the image minus the bars, on whole pixels
    /// and one pixel further in on a barred side (JPEG blurs the edge). The whole image when
    /// there are no bars (or they would leave nothing).
    func innerRect(in size: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: size)
        guard !isEmpty, left + right < 1, top + bottom < 1 else { return whole }
        func inset(_ fraction: Double) -> CGFloat {
            fraction > 0 ? 1 : 0
        }
        let minX = (CGFloat(left) * size.width).rounded(.up) + inset(left)
        let minY = (CGFloat(top) * size.height).rounded(.up) + inset(top)
        let maxX = (size.width - CGFloat(right) * size.width).rounded(.down) - inset(right)
        let maxY = (size.height - CGFloat(bottom) * size.height).rounded(.down) - inset(bottom)
        guard maxX > minX, maxY > minY else { return whole }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// `image` cut to its panel (itself when there are no bars).
    func inner(_ image: CGImage) -> CGImage {
        let size = CGSize(width: image.width, height: image.height)
        let rect = innerRect(in: size)
        guard rect != CGRect(origin: .zero, size: size) else { return image }
        return image.cropping(to: rect) ?? image
    }
}

/// The crop's output: the frame (the art window's shape, at most 1428 × 2028, JPEG 0.85) with the
/// panel at its place, never stretched, and #808080 where it doesn't reach.
enum CardArtExport {
    struct Upload: Equatable {
        var jpeg: Data
        var fill: CardArtFill
    }

    /// The output's size and where the panel (`pixels` big) goes in it, for `frame` (the
    /// frame in the panel's pixels, `CardCrop.frameRect`).
    static func placement(pixels: CGSize, frame: CGRect) -> (output: CGSize, image: CGRect) {
        let output = CardCrop.outputSize(for: frame.size)
        guard frame.width > 0 else { return (output, .zero) }
        let factor = output.width / frame.width
        let rect = CGRect(
            x: -frame.minX * factor,
            y: -frame.minY * factor,
            width: pixels.width * factor,
            height: pixels.height * factor
        )
        return (output, rect)
    }

    static func upload(_ image: UIImage, frame: CGRect) -> Upload? {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let (output, rect) = placement(pixels: pixels, frame: frame)
        guard output.width > 0, output.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: output, format: format).image { context in
            context.cgContext.setFillColor(CardArtFill.grey)
            context.cgContext.fill(CGRect(origin: .zero, size: output))
            image.draw(in: rect)
        }
        guard let jpeg = rendered.jpegData(compressionQuality: CardRules.jpegQuality) else { return nil }
        return Upload(jpeg: jpeg, fill: CardArtFill.of(image: rect, in: output))
    }
}
