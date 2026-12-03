import CoreImage
import UIKit

/// Legacy AI cards that aren't 5:7 (most are 1024 × 1536, 2:3) are never stretched: the image is
/// aspect-fitted and centred (`CardSpec.fitRect`) over a blurred, darkened copy of itself that
/// covers the whole card. A 5:7 image needs no backdrop.
enum CardLegacyBackdrop {
    /// The copy is shrunk to this width before blurring (cheap, and softer than a big blur).
    static let workWidth: CGFloat = 96
    static let blurRadius: Double = 6
    /// Black over the blurred copy.
    static let darkening: CGFloat = 0.45

    /// Whether `image` needs a backdrop on the card.
    static func needed(for image: CGSize) -> Bool {
        image.width > 0 && image.height > 0 && !CardSpec.isCardShaped(image)
    }

    /// Draws the backdrop for `image` into `rect` (the card, in the context's units).
    static func draw(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        let size = CGSize(width: image.width, height: image.height)
        guard needed(for: size), let blurred = blurred(image) else { return }
        let cover = CardGeometry.coverFit(CGSize(width: blurred.width, height: blurred.height), into: rect)
        UIGraphicsPushContext(ctx)
        UIImage(cgImage: blurred).draw(in: cover)
        UIGraphicsPopContext()
        ctx.saveGState()
        ctx.setFillColor(UIColor.black.withAlphaComponent(darkening).cgColor)
        ctx.fill(rect)
        ctx.restoreGState()
    }

    /// A small blurred copy (edges clamped, so the blur doesn't fade to clear at the borders).
    static func blurred(_ image: CGImage) -> CGImage? {
        let scale = min(1, workWidth / CGFloat(max(image.width, 1)))
        let input = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = input.extent
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(blurRadius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent) else { return nil }
        return context.createCGImage(output, from: extent)
    }

    private nonisolated(unsafe) static let context = CIContext(options: [.cacheIntermediates: false])
}
