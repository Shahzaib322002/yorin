import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// How wide, in pixels, the reader shows pages, so they are decoded no larger than that needs.
/// The long strip shows pages at its width; the paged viewer within the screen.
struct PageDecodeTarget: Equatable, Sendable {
    /// The width pages are shown at, in pixels.
    var width: CGFloat
    /// The height pages are fitted into, in pixels, when they are (the paged viewer): a wide page
    /// fitted to the height is shown wider than `width`.
    var height: CGFloat?
}

/// Decoding pages at the size they are shown, as Android readers do: webtoon sites serve pages
/// 1600 to 2400 pixels wide and tens of thousands tall, and decoding them whole kept hundreds of
/// megabytes per page and had the GPU scale every slice down while scrolling.
enum PageDownsample {
    /// Pages are decoded this many times the width they are shown at: enough for the strip's
    /// pinch zoom (up to 3×) to stay reasonably sharp at its usual 1.5–2×, and for rotation to a
    /// slightly wider strip, at about half the memory of 2× (see the commit's notes).
    static let headroom: CGFloat = 1.5
    /// A target changes the pages already decoded only when it grows by more than this.
    static let regrowth: CGFloat = 1.15

    /// The long strip's target: its width less the side padding (a fraction of the width on each
    /// side), in pixels.
    static func stripTarget(viewWidth: CGFloat, sidePadding: CGFloat, displayScale: CGFloat) -> PageDecodeTarget? {
        let width = (viewWidth - 2 * (viewWidth * sidePadding).rounded()) * displayScale
        guard width > 0, width.isFinite else { return nil }
        return PageDecodeTarget(width: width.rounded())
    }

    /// The paged viewer's target: the screen, in pixels.
    static func pagedTarget(viewSize: CGSize, displayScale: CGFloat) -> PageDecodeTarget? {
        let width = viewSize.width * displayScale
        let height = viewSize.height * displayScale
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        return PageDecodeTarget(width: width.rounded(), height: height.rounded())
    }

    /// The width a page of `source` pixels is decoded at for `target`: the width it is shown at
    /// with `headroom`, never more than its own (no upscaling). Nil when it is decoded as is.
    static func decodedWidth(source: CGSize, target: PageDecodeTarget?) -> CGFloat? {
        guard let target, source.width > 0, source.height > 0, target.width > 0 else { return nil }
        var shown = target.width
        if let height = target.height, height > 0 {
            // Fitted to the height, a wide page is shown wider than the screen.
            shown = max(shown, height * source.width / source.height)
        }
        let width = (shown * headroom).rounded(.up)
        return width < source.width ? width : nil
    }

    /// ImageIO's `kCGImageSourceThumbnailMaxPixelSize` (the longer side) for a page of `source`
    /// pixels so its width comes out at `decodedWidth`: driven by the width, as a tall webtoon
    /// page's longer side is its height. Nil when the page is decoded as is.
    static func maxPixelSize(source: CGSize, target: PageDecodeTarget?) -> Int? {
        guard let width = decodedWidth(source: source, target: target) else { return nil }
        let longer = source.height > source.width ? width * source.height / source.width : width
        return Int(longer.rounded(.up))
    }

    /// `rect` (in an image of `from` pixels) in the same image decoded at `to` pixels, on whole
    /// pixels and inside the image.
    static func scaledRect(_ rect: CGRect, from: CGSize, to: CGSize) -> CGRect {
        guard from.width > 0, from.height > 0 else { return rect }
        let scaleX = to.width / from.width
        let scaleY = to.height / from.height
        let scaled = CGRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral
        return scaled.intersection(CGRect(origin: .zero, size: to))
    }

    /// Whether a page of `source` pixels decoded `decodedWidth` wide should be decoded again for
    /// `target`: only when the target wants it notably wider (rotation to landscape, a wider iPad
    /// window, pages shown at their own size), never to make it smaller.
    static func needsRedecode(source: CGSize, decodedWidth: CGFloat, target: PageDecodeTarget?) -> Bool {
        guard decodedWidth > 0, source.width > decodedWidth else { return false }
        let wanted = self.decodedWidth(source: source, target: target) ?? source.width
        return wanted > decodedWidth * regrowth
    }
}

/// A page's image decoded off the main thread, with what was learnt on the way.
struct DecodedPage: @unchecked Sendable {
    let image: CGImage
    /// The page's own size in pixels, upright.
    let originalSize: CGSize
    let milliseconds: Double

    var decodedSize: CGSize {
        CGSize(width: image.width, height: image.height)
    }

    var downsampled: Bool {
        CGFloat(image.width) < originalSize.width
    }

    /// The decoded bitmap's size in bytes.
    var bytes: Int {
        image.bytesPerRow * image.height
    }
}

enum PageDecoder {
    /// Decodes `data` for `target` with ImageIO: downsampled when the page is wider than it is
    /// shown, decoded at once (not when first drawn, on the main thread), upright. Call it off
    /// the main thread.
    nonisolated static func decode(_ data: Data, target: PageDecodeTarget?) -> DecodedPage? {
        let started = DispatchTime.now()
        guard let source = CGImageSourceCreateWithData(
                  data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              let size = uprightSize(source) else { return nil }
        let maxPixelSize = PageDownsample.maxPixelSize(source: size, target: target)
            ?? Int(max(size.width, size.height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // JPEGs come out as big-endian XRGB, which Core Animation converts on the main thread the
        // first time a page is drawn: on a 900×16000 webtoon page, a 50–90 ms hitch mid-scroll.
        let image = drawsNatively(decoded) ? decoded : detachedCopy(of: decoded) ?? decoded
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        return DecodedPage(image: image, originalSize: size, milliseconds: elapsed)
    }

    /// Whether Core Animation draws `image` as is: 8-bit BGRA (32-bit little-endian, alpha or
    /// padding first), the format it keeps bitmaps in. Anything else it converts on the main thread.
    nonisolated static func drawsNatively(_ image: CGImage) -> Bool {
        let info = image.bitmapInfo
        let order = CGBitmapInfo(rawValue: info.rawValue & CGBitmapInfo.byteOrderMask.rawValue)
        let alphaFirst = [.premultipliedFirst, .noneSkipFirst].contains(image.alphaInfo)
        return image.bitsPerComponent == 8 && image.bitsPerPixel == 32 && order == .byteOrder32Little
            && alphaFirst && !info.contains(.floatComponents) && image.colorSpace?.model == .rgb
    }

    /// The image's size in pixels as shown, its EXIF orientation applied; nil when unreadable.
    nonisolated static func uprightSize(_ source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        // 5 to 8 are rotated a quarter turn.
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The image's own size in pixels, upright, without decoding it.
    nonisolated static func pixelSize(of data: Data) -> CGSize? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(uprightSize)
    }

    /// A band of a decoded image copied into a bitmap of its own, off the main thread: a crop
    /// shares its page's pixels, which Core Animation copies out on the main thread when it
    /// first draws it (a hitch for every slice of a tall page as it scrolls in).
    nonisolated static func detachedCopy(of image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: image.width,
                  height: image.height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

/// Keeps the reader's decoded pages under a memory budget: past it, the pages farthest from the
/// one being read are freed first, never those in the preload window.
enum PageMemoryBudget {
    /// A share of the device's memory, between 160 MB and 512 MB (an iPhone 14 Pro Max, 6 GB: 512 MB).
    static func limit(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        let share = Int(min(physicalMemory / 10, UInt64(Int.max)))
        return min(max(share, 160 << 20), 512 << 20)
    }

    /// The loaded pages to free, farthest first, until the rest fit in `limit` bytes. `pages`
    /// are (distance from the page being read, bytes); those within `keep` are never freed.
    static func pagesToFree(_ pages: [(distance: Int, bytes: Int)], keep: Int, limit: Int) -> [Int] {
        var total = pages.reduce(0) { $0 + $1.bytes }
        guard total > limit else { return [] }
        var freed: [Int] = []
        let order = pages.indices.sorted { pages[$0].distance > pages[$1].distance }
        for index in order where total > limit && pages[index].distance > keep {
            total -= pages[index].bytes
            freed.append(index)
        }
        return freed
    }
}

#if DEBUG
    /// Page decode measurements in debug builds: printed as `[PageDecode]` lines and kept for tests.
    @MainActor
    enum PageDecodeLog {
        struct Entry: Equatable {
            let page: String
            let original: CGSize
            let decoded: CGSize
            let milliseconds: Double
            let bytes: Int
        }

        private(set) static var entries: [Entry] = []

        static func record(page: String, _ decoded: DecodedPage) {
            let entry = Entry(
                page: page,
                original: decoded.originalSize,
                decoded: decoded.decodedSize,
                milliseconds: decoded.milliseconds,
                bytes: decoded.bytes
            )
            entries.append(entry)
            if entries.count > 200 {
                entries.removeFirst(entries.count - 200)
            }
            print(line(entry))
            if ProcessInfo.processInfo.arguments.contains(StripFrameMonitor.argument),
               let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
               let data = (line(entry) + "\n").data(using: .utf8) {
                // Alongside the frame stats, for reading after a UI test.
                let file = caches.appendingPathComponent("page-decode.log")
                if let handle = try? FileHandle(forWritingTo: file) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                } else {
                    try? data.write(to: file)
                }
            }
        }

        static func line(_ entry: Entry) -> String {
            "[PageDecode] \(entry.page) \(Int(entry.original.width))x\(Int(entry.original.height)) → "
                + "\(Int(entry.decoded.width))x\(Int(entry.decoded.height)) "
                + String(format: "%.1f ms %.1f MB", entry.milliseconds, Double(entry.bytes) / 1_048_576)
        }
    }
#endif
