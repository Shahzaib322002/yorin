import UIKit

/// The bitmaps the long strip shows, made off the main thread: a page's border crop or a
/// slice's band copied into a bitmap of its own (a crop shares its page's pixels, which Core
/// Animation would copy out on the main thread as it scrolls in), "Enhance" (`PageEnhance`) and
/// the colour filters (`PageFilterRenderer`) applied, all in the format Core Animation draws
/// without converting. Kept in a cache bounded by memory; a few are made at a time.
@MainActor
enum StripPageRender {
    /// What a cell shows for a loaded page.
    struct Request: @unchecked Sendable {
        /// Names the bitmap: the page's image, band, enhance width and filters.
        let key: String
        let source: UIImage
        let rows: Range<Int>?
        let enhance: PageEnhance.Parameters?
        let filters: ReaderFilterConfig
        /// Width over height of the image placed in a whole page's cell.
        let aspectRatio: CGFloat?
        /// A rotated image (rare in strips): placed whole, shifted to the slice's band.
        let shifted: Bool
        /// The bitmap, when there is nothing to make or it is made already.
        let ready: UIImage?
        /// What to show until it is made.
        let placeholder: UIImage?
    }

    static let cache = StripBitmapCache()
    /// Bitmaps being made, so prefetching and the cell do not make one twice.
    private static var making: [String: Task<UIImage?, Never>] = [:]
    /// Renders at a time: enough to keep ahead of scrolling, few enough to leave the phone's
    /// cores to drawing.
    private static let gate = ConcurrencyGate(limit: 2)

    /// What to show for `page` (loaded) in a cell `pixelWidth` pixels wide, as one `slice` of
    /// it or whole; nil when it has no image.
    static func request(page: ReaderPage, slice: StripSlice?, model: ReaderModel, pixelWidth: CGFloat) -> Request? {
        let settings = ReaderSettings.shared
        let crop = settings.display(for: model.seriesFlags, mode: model.readingMode).cropBorders
        guard page.state == .ready, let image = page.displayImage(cropped: crop), let cgImage = image.cgImage else {
            return nil
        }
        let filters = settings.filters(for: model.mangaID)
        let aspectRatio = image.size.height > 0 ? image.size.width / image.size.height : nil
        guard image.imageOrientation == .up else {
            return Request(
                key: "\(page.id)|rotated", source: image, rows: nil, enhance: nil, filters: filters,
                aspectRatio: aspectRatio, shifted: slice != nil, ready: image, placeholder: nil
            )
        }
        let rows = slice.flatMap { StripBand.rows(of: image, band: $0.band, pageHeight: $0.pageHeight) }
        let pieceWidth = cgImage.width
        let enhance = settings.enhancePages && pixelWidth > 0
            ? PageEnhance.parameters(
                imagePixelWidth: pieceWidth,
                displayPixelWidth: pixelWidth,
                sourcePixelWidth: Int((CGFloat(pieceWidth) * page.decodeScale).rounded())
            )
            : nil
        let cropped = image !== page.image
        let key = [
            page.id,
            "\(ObjectIdentifier(cgImage).hashValue)",
            "\(cgImage.width)x\(cgImage.height)",
            rows.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "whole",
            enhance.map { _ in "e\(Int(pixelWidth))" } ?? "",
            filters.changesPages ? Self.filtersKey(filters) : "",
        ].joined(separator: "|")
        let plain = !cropped && rows == nil && enhance == nil && !filters.changesPages
        return Request(
            key: key,
            source: image,
            rows: rows,
            enhance: enhance,
            filters: filters,
            aspectRatio: aspectRatio,
            shifted: slice != nil && rows == nil,
            ready: plain ? image : cache.image(for: key),
            placeholder: !cropped && rows == nil && !filters.changesPages ? image : nil
        )
    }

    /// The bitmap for `request`, made now (or joined, when already being made) and cached.
    static func make(_ request: Request) async -> UIImage? {
        if let ready = request.ready ?? cache.image(for: request.key) {
            return ready
        }
        if let task = making[request.key] {
            return await task.value
        }
        let task = Task<UIImage?, Never> {
            let image = await gate.run(priority: .userInitiated) {
                render(request)
            }
            if let image {
                cache.store(image, for: request.key)
            }
            return image
        }
        making[request.key] = task
        let image = await task.value
        making[request.key] = nil
        return image
    }

    /// Makes the bitmap of a cell about to scroll in (the strip's prefetching).
    static func prefetch(_ entry: StripEntry, model: ReaderModel, pixelWidth: CGFloat) {
        guard case let .page(page) = entry.item,
              let request = request(page: page, slice: entry.slice, model: model, pixelWidth: pixelWidth),
              request.ready == nil, making[request.key] == nil else { return }
        Task { _ = await make(request) }
    }

    /// Band, enhance, filters, then a copy in Core Animation's own format. Call it off the main
    /// thread.
    private nonisolated static func render(_ request: Request) -> UIImage? {
        guard var output = request.source.cgImage else { return nil }
        if let rows = request.rows {
            guard let band = output.cropping(to: CGRect(
                x: 0,
                y: rows.lowerBound,
                width: output.width,
                height: rows.count
            )) else { return nil }
            output = band
        }
        if let enhance = request.enhance, let enhanced = PageEnhance.render(output, parameters: enhance) {
            output = enhanced
        }
        if request.filters.changesPages {
            output = PageFilterRenderer.render(UIImage(cgImage: output), filters: request.filters).cgImage ?? output
        }
        guard let copy = PageDecoder.detachedCopy(of: output) else { return nil }
        return UIImage(cgImage: copy, scale: request.source.scale, orientation: .up)
    }

    nonisolated static func filtersKey(_ filters: ReaderFilterConfig) -> String {
        "f\(filters.grayscale ? 1 : 0)\(filters.invertedColors ? 1 : 0)"
            + (filters.colorFilter ? "c\(filters.colorFilterValue)m\(filters.colorFilterMode.rawValue)" : "")
    }
}

/// The strip's bitmaps by key, bounded by memory; the system also empties it under pressure.
final class StripBitmapCache: @unchecked Sendable {
    private let cache = NSCache<NSString, UIImage>()

    init(megabytes: Int = 128) {
        cache.totalCostLimit = megabytes * 1024 * 1024
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, for key: String) {
        let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: bytes)
    }
}

/// Runs at most `limit` pieces of work at a time, in the order they ask, off the caller's
/// thread: page decodes and strip renders, so they do not all compete for the cores at once.
actor ConcurrencyGate {
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func run<T: Sendable>(priority: TaskPriority, _ work: @escaping @Sendable () -> T) async -> T {
        if running < limit {
            running += 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
        let value = await Task.detached(priority: priority, operation: work).value
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
        return value
    }
}
