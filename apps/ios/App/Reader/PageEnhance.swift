import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// "Enhance" for low-resolution scans in the long strip: a page (or slice) narrower than the
/// screen in pixels is upscaled to the screen's pixel width with Lanczos, then sharpened a little
/// (luminance sharpening, then a light unsharp mask), off the main thread and cached. It works on
/// the image as shown (borders already cropped, a slice's band already cut), and the colour
/// filters are drawn over whatever image is shown, so it composes with both.
enum PageEnhance {
    /// The filter chain's settings for one image.
    struct Parameters: Equatable, Sendable {
        /// Lanczos scale (aspect ratio 1).
        var scale: CGFloat
        /// `CISharpenLuminance`.
        var sharpness: Float
        var sharpenRadius: Float
        /// `CIUnsharpMask`.
        var unsharpRadius: Float
        var unsharpIntensity: Float
    }

    /// Images within this many pixels of the screen's width are left alone (rounding).
    static let tolerance: CGFloat = 2
    /// Upscaling stops here; beyond it there is nothing left to recover.
    static let maxScale: CGFloat = 4
    /// The sharpening's range, from barely upscaled to `fullStrengthScale` and more: kept mild,
    /// as halos on line art look worse than softness.
    static let sharpness: ClosedRange<Float> = 0.2 ... 0.45
    static let unsharpIntensity: ClosedRange<Float> = 0.15 ... 0.35
    static let unsharpRadius: ClosedRange<Float> = 1 ... 2
    static let sharpenRadius: Float = 1.5
    static let fullStrengthScale: CGFloat = 3

    /// Whether an image `imagePixelWidth` pixels wide shown `displayPixelWidth` pixels wide is
    /// enhanced: only when it is narrower.
    static func needsEnhance(imagePixelWidth: Int, displayPixelWidth: CGFloat) -> Bool {
        imagePixelWidth > 0 && displayPixelWidth.isFinite
            && CGFloat(imagePixelWidth) + tolerance < displayPixelWidth
    }

    /// The chain for an image, or nil when it needs none. Sharpening grows with the upscale, as
    /// a larger upscale softens more. Whether it is needed is judged by the page's own width
    /// (`sourcePixelWidth`), not the downsampled image's (`PageDownsample`): a page decoded
    /// narrower than the screen is not a low resolution scan.
    static func parameters(
        imagePixelWidth: Int,
        displayPixelWidth: CGFloat,
        sourcePixelWidth: Int? = nil
    ) -> Parameters? {
        guard imagePixelWidth > 0,
              needsEnhance(imagePixelWidth: sourcePixelWidth ?? imagePixelWidth, displayPixelWidth: displayPixelWidth)
        else {
            return nil
        }
        let scale = min(max(displayPixelWidth / CGFloat(imagePixelWidth), 1), maxScale)
        let strength = Float(min(max((scale - 1) / (fullStrengthScale - 1), 0), 1))
        func mix(_ range: ClosedRange<Float>) -> Float {
            range.lowerBound * (1 - strength) + range.upperBound * strength
        }
        return Parameters(
            scale: scale,
            sharpness: mix(sharpness),
            sharpenRadius: sharpenRadius,
            unsharpRadius: mix(unsharpRadius),
            unsharpIntensity: mix(unsharpIntensity)
        )
    }

    /// The output's size in pixels.
    static func outputSize(width: Int, height: Int, scale: CGFloat) -> CGSize {
        CGSize(width: (CGFloat(width) * scale).rounded(), height: (CGFloat(height) * scale).rounded())
    }

    /// In sRGB, as the other page filters.
    private nonisolated(unsafe) static let context = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
    ])

    /// The image upscaled and sharpened; nil when Core Image fails.
    nonisolated static func render(_ image: CGImage, parameters: Parameters) -> CGImage? {
        // Clamped, so the edges are not blended with transparency.
        let input = CIImage(cgImage: image).clampedToExtent()
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = input
        lanczos.scale = Float(parameters.scale)
        lanczos.aspectRatio = 1
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = lanczos.outputImage
        sharpen.sharpness = parameters.sharpness
        sharpen.radius = parameters.sharpenRadius
        let unsharp = CIFilter.unsharpMask()
        unsharp.inputImage = sharpen.outputImage
        unsharp.radius = parameters.unsharpRadius
        unsharp.intensity = parameters.unsharpIntensity
        let size = outputSize(width: image.width, height: image.height, scale: parameters.scale)
        guard let output = unsharp.outputImage, size.width > 0, size.height > 0 else { return nil }
        return context.createCGImage(output, from: CGRect(origin: .zero, size: size))
    }
}

/// Enhanced images, by page, crop, slice and target width. Bounded by memory; the system also
/// empties it under memory pressure.
final class PageEnhanceCache: @unchecked Sendable {
    static let shared = PageEnhanceCache()

    private let cache = NSCache<NSString, UIImage>()

    init(megabytes: Int = 160) {
        cache.totalCostLimit = megabytes * 1024 * 1024
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, for key: String) {
        let pixels = (image.cgImage?.width ?? 0) * (image.cgImage?.height ?? 0)
        cache.setObject(image, forKey: key as NSString, cost: pixels * 4)
    }
}

/// A page image (or slice) in the long strip, shown enhanced when "Enhance" is on and it is
/// narrower than the screen: the original until the enhanced one is ready.
struct EnhancedPageImage: View {
    let image: UIImage
    /// Names the image for the cache: its page, crop and slice.
    let key: String
    /// The page's own pixels per pixel of `image` (`ReaderPage.decodeScale`).
    var sourceScale: CGFloat = 1

    @Environment(\.displayScale) private var displayScale
    @State private var width: CGFloat = 0
    /// The enhanced image last made here, with its cache key.
    @State private var enhanced: (key: String, image: UIImage)?

    var body: some View {
        let target = target
        let shown = target.flatMap { target in
            enhanced?.key == target.key ? enhanced?.image : PageEnhanceCache.shared.image(for: target.key)
        } ?? image
        Image(uiImage: shown)
            .resizable()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .task(id: target?.key) { await enhance(target) }
    }

    private var target: (key: String, parameters: PageEnhance.Parameters)? {
        guard ReaderSettings.shared.enhancePages, image.imageOrientation == .up, let cgImage = image.cgImage,
              let parameters = PageEnhance.parameters(
                  imagePixelWidth: cgImage.width,
                  displayPixelWidth: (width * displayScale).rounded(),
                  sourcePixelWidth: Int((CGFloat(cgImage.width) * sourceScale).rounded())
              )
        else { return nil }
        return ("\(key)@\(Int((width * displayScale).rounded()))", parameters)
    }

    private func enhance(_ target: (key: String, parameters: PageEnhance.Parameters)?) async {
        guard let target, PageEnhanceCache.shared.image(for: target.key) == nil,
              let cgImage = image.cgImage else { return }
        let parameters = target.parameters
        let output = await Task.detached(priority: .userInitiated) {
            PageEnhance.render(cgImage, parameters: parameters)
        }.value
        guard !Task.isCancelled, let output else { return }
        let result = UIImage(cgImage: output)
        PageEnhanceCache.shared.store(result, for: target.key)
        enhanced = (target.key, result)
    }
}
