import Photos
import UIKit

/// Getting generated images out of the app: encoded to a named file for the share sheet, or
/// saved to Photos (add only, so the app never asks to read the library).
enum ImageExport {
    enum ExportError: LocalizedError {
        case encoding
        case photosDenied

        var errorDescription: String? {
            switch self {
            case .encoding: "The image could not be encoded."
            case .photosDenied: "Allow adding photos in Settings to save images."
            }
        }
    }

    /// Up to this many pixels an image is PNG (crisp text on cards); past it, JPEG keeps tall
    /// screenshots to a size messaging apps accept.
    static let pngPixelLimit: CGFloat = 8_000_000

    /// The bytes and file extension for `image`.
    static func encoded(_ image: UIImage) -> (data: Data, fileExtension: String)? {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        if pixels <= pngPixelLimit, let png = image.pngData() {
            return (png, "png")
        }
        return image.jpegData(compressionQuality: 0.9).map { ($0, "jpg") }
    }

    /// A file name from a manga title: no path separators or reserved characters, not too long.
    static func fileName(_ title: String, suffix: String) -> String {
        let reserved = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = title.components(separatedBy: reserved).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        let base = String(cleaned.prefix(60)).trimmingCharacters(in: .whitespaces)
        return [base.isEmpty ? Brand.name : base, suffix].filter { !$0.isEmpty }.joined(separator: " - ")
    }

    /// Writes `image` to a fresh temporary file named `name`, for sharing.
    static func temporaryFile(_ image: UIImage, name: String) throws -> URL {
        guard let (data, fileExtension) = encoded(image) else { throw ExportError.encoding }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Share", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name).appendingPathExtension(fileExtension)
        try data.write(to: url)
        return url
    }

    /// Opens the share sheet with the image as a file (so "Save Image" and the file name come
    /// along) and an optional text, such as the manga's link.
    @MainActor
    static func share(_ image: UIImage, name: String, text: String? = nil) {
        guard let file = try? temporaryFile(image, name: name) else { return }
        present(items: [file] + (text.map { [$0] } ?? []))
    }

    @MainActor
    static func present(items: [Any]) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    /// Adds `image` to the photo library.
    static func saveToPhotos(_ image: UIImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.photosDenied }
        guard let (data, _) = encoded(image) else { throw ExportError.encoding }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
}

/// Draws a `StitchPlan`: each page's crop scaled into one bitmap, a page at a time, so pages
/// read back from disk or the network are released as soon as they are drawn.
@MainActor
enum ImageStitcher {
    static func render(_ plan: StitchPlan, image: (Int) async -> UIImage?) async -> UIImage? {
        let width = Int(plan.width)
        let height = Int(plan.height)
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return nil }
        // UIKit drawing (top-left origin, image orientation handled) into the bitmap.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        for slice in plan.slices {
            guard let page = await image(slice.page) else { continue }
            let pixelWidth = page.size.width * page.scale
            let pixelHeight = page.size.height * page.scale
            guard pixelWidth > 0 else { continue }
            let scale = slice.destination.width / slice.crop.width
            UIGraphicsPushContext(context)
            context.saveGState()
            context.clip(to: slice.destination)
            // The whole page, placed so its crop lands on the destination; the clip keeps the rest out.
            page.draw(in: CGRect(
                x: slice.destination.minX,
                y: slice.destination.minY - slice.crop.minY * scale,
                width: pixelWidth * scale,
                height: pixelHeight * scale
            ))
            context.restoreGState()
            UIGraphicsPopContext()
        }
        return context.makeImage().map { UIImage(cgImage: $0) }
    }
}
