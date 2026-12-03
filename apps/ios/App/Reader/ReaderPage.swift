import ExtensionRuntime
import Foundation
import MangaCore
import Observation
import UIKit

/// One page of a chapter in the reader, with its image as it loads. The image shown is decoded
/// at the size the reader shows it (`PageDownsample`); screenshots, saving, sharing and "Set as
/// cover" read the page's file again at full resolution.
@MainActor
@Observable
final class ReaderPage: Identifiable {
    enum State: Equatable {
        case queued, loading, ready, failed(String)
    }

    nonisolated let id: String
    let chapterID: Int64
    let index: Int
    var page: Page
    /// The downloaded image, when the chapter is downloaded.
    let localURL: URL?
    /// The image as shown: downsampled to the reader's width when the page is wider.
    private(set) var image: UIImage?
    private(set) var state: State = .queued
    /// Width over height once the image has loaded. Kept when the image is unloaded, so a page
    /// scrolled past keeps its height in the long strip instead of collapsing and jolting the view.
    private(set) var aspectRatio: CGFloat?
    /// The page's own size in pixels (not the shown image's), kept like `aspectRatio`, for
    /// planning screenshots.
    private(set) var pixelSize: CGSize?
    /// The part of the page inside its plain margins, in the page's own pixels (J2K's crop
    /// borders); nil when there is nothing to crop. Kept like `aspectRatio`.
    private(set) var contentRect: CGRect?
    /// What pages are decoded for; set by the reader.
    @ObservationIgnored var decodeTarget: PageDecodeTarget?
    @ObservationIgnored private var croppedImage: UIImage?
    #if DEBUG
        /// Milliseconds each page takes to load on top of reading it, for UI tests.
        static var debugLoadDelay: ClosedRange<Int>?
    #endif

    init(chapterID: Int64, page: Page, localURL: URL? = nil) {
        id = "\(chapterID)-\(page.index)"
        self.chapterID = chapterID
        index = page.index
        self.page = page
        self.localURL = localURL
        // Seen before (this chapter read earlier): its place in the long strip is known at once.
        if let shape = PageShapeCache.shared.shape(for: id) {
            aspectRatio = shape.pixelSize.height > 0 ? shape.pixelSize.width / shape.pixelSize.height : nil
            pixelSize = shape.pixelSize
            contentRect = shape.contentRect
        }
    }

    /// Pages decoded at a time: the nearest pages first, without starving drawing of the cores.
    private static let decodeGate = ConcurrencyGate(limit: 2)

    func load(from source: (any Source)?) async {
        guard state == .queued || state.isFailure else { return }
        state = .loading
        do {
            #if DEBUG
                // UI tests read the strip while its pages are still arriving.
                if let delay = Self.debugLoadDelay {
                    try await Task.sleep(for: .milliseconds(Int.random(in: delay)))
                }
            #endif
            let data: Data
            if let localURL {
                data = try Data(contentsOf: localURL)
            } else {
                guard let source else { throw SourceError.unsupported("Reading without the extension") }
                if page.imageURL == nil {
                    page.imageURL = try await source.imageURL(page)
                }
                data = try await source.fetchImage(page)
            }
            try await show(data)
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Decodes `data` for the reader off the main thread and shows it; when `replacing` the
    /// image shown, only if the page is still loaded by then.
    private func show(_ data: Data, replacing: Bool = false) async throws {
        let target = decodeTarget
        let decoded = await Self.decodeGate.run(priority: .userInitiated) {
            PageDecoder.decode(data, target: target)
        }
        if replacing, state != .ready {
            return
        }
        let shown: UIImage
        let original: CGSize
        if let decoded {
            #if DEBUG
                PageDecodeLog.record(page: id, decoded)
            #endif
            shown = UIImage(cgImage: decoded.image)
            original = decoded.originalSize
        } else {
            // Formats ImageIO cannot thumbnail: decoded whole, as before.
            guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            shown = await image.byPreparingForDisplay() ?? image
            original = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        }
        if contentRect == nil, shown.imageOrientation == .up, let cgImage = shown.cgImage {
            let size = CGSize(width: cgImage.width, height: cgImage.height)
            let measured = await Task.detached(priority: .utility) {
                // Measured on the shown image, kept in the page's own pixels.
                BorderCrop.contentRect(of: cgImage).map { PageDownsample.scaledRect($0, from: size, to: original) }
            }.value
            if measured != contentRect {
                contentRect = measured
            }
        }
        croppedImage = nil
        image = shown
        // Set only when they change: the long strip lays itself out again on every change.
        if original.height > 0, original != pixelSize {
            aspectRatio = original.width / original.height
            pixelSize = original
        }
        if let pixelSize {
            PageShapeCache.shared.store(PageShape(pixelSize: pixelSize, contentRect: contentRect), for: id)
        }
    }

    /// How many of the page's own pixels each pixel of the shown image stands for (1 when the
    /// page is shown at full resolution), so "Enhance" judges the page by its own width.
    var decodeScale: CGFloat {
        guard let pixelSize, let width = image?.cgImage?.width, width > 0 else { return 1 }
        return max(1, pixelSize.width / CGFloat(width))
    }

    /// Whether the image shown is smaller than the page.
    var isDownsampled: Bool {
        decodeScale > 1
    }

    /// Whether the loaded image is notably smaller than `decodeTarget` now wants it.
    var needsRedecode: Bool {
        guard state == .ready, let pixelSize, let width = image?.cgImage?.width else { return false }
        return PageDownsample.needsRedecode(source: pixelSize, decodedWidth: CGFloat(width), target: decodeTarget)
    }

    /// Decodes a loaded page again when the reader's target grew past what it was decoded for
    /// (rotated to landscape, a wider window), keeping the old image on screen meanwhile.
    func redecode(from source: (any Source)?) async {
        guard needsRedecode, let data = await imageData(from: source) else { return }
        try? await show(data, replacing: true)
    }

    /// The page's image at full resolution, for screenshots, saving and sharing: the loaded one
    /// when it is not downsampled, else read or downloaded again and decoded whole, without
    /// keeping it, so the full size bitmap is not held in memory.
    func fullImage(from source: (any Source)?) async -> UIImage? {
        if let image, !isDownsampled {
            return image
        }
        guard let data = await imageData(from: source) else { return nil }
        let decoded = await Task.detached(priority: .userInitiated) {
            PageDecoder.decode(data, target: nil)
        }.value
        guard let image = decoded.map({ UIImage(cgImage: $0.image) }) ?? UIImage(data: data) else { return nil }
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        if size != pixelSize {
            pixelSize = size
        }
        return image
    }

    /// The page's image file as stored or served (for "Set as cover").
    func imageData(from source: (any Source)?) async -> Data? {
        do {
            if let localURL {
                return try Data(contentsOf: localURL)
            }
            guard let source else { return nil }
            if page.imageURL == nil {
                page.imageURL = try await source.imageURL(page)
            }
            return try await source.fetchImage(page)
        } catch {
            return nil
        }
    }

    /// The image as shown: without its margins when cropping borders.
    func displayImage(cropped: Bool) -> UIImage? {
        guard cropped, let image, let rect = contentRect, let cgImage = image.cgImage else { return image }
        if let croppedImage {
            return croppedImage
        }
        let decoded = CGSize(width: cgImage.width, height: cgImage.height)
        // The margins were measured in the page's own pixels; the shown image may be smaller.
        let shownRect = PageDownsample.scaledRect(rect, from: pixelSize ?? decoded, to: decoded)
        guard !shownRect.isEmpty, let piece = cgImage.cropping(to: shownRect) else { return image }
        let cropped = UIImage(cgImage: piece, scale: image.scale, orientation: .up)
        croppedImage = cropped
        return cropped
    }

    /// Width over height as shown, for holding the page's place in the long strip.
    func displayAspectRatio(cropped: Bool) -> CGFloat? {
        guard cropped, let rect = contentRect, rect.height > 0 else { return aspectRatio }
        return rect.width / rect.height
    }

    /// The shown image's size in memory, for the reader's budget.
    var imageBytes: Int {
        guard let cgImage = image?.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }

    /// Frees the image of a page far from the one being read.
    func unload() {
        guard state == .ready else { return }
        image = nil
        croppedImage = nil
        state = .queued
    }
}

extension ReaderPage.State {
    var isFailure: Bool {
        if case .failed = self {
            return true
        }
        return false
    }
}

/// What is known of a page's shape: its own size in pixels and its content inside plain margins.
struct PageShape: Equatable, Sendable {
    let pixelSize: CGSize
    let contentRect: CGRect?
}

/// Page shapes by page, kept for the app's run: a chapter opened again lays its pages out at
/// their real heights at once, instead of at a placeholder's that changes (and moves the strip)
/// as each page arrives.
@MainActor
final class PageShapeCache {
    static let shared = PageShapeCache()

    private var shapes: [String: PageShape] = [:]
    private var order: [String] = []
    let limit: Int

    init(limit: Int = 5000) {
        self.limit = limit
    }

    func shape(for id: String) -> PageShape? {
        shapes[id]
    }

    func store(_ shape: PageShape, for id: String) {
        if shapes.updateValue(shape, forKey: id) == nil {
            order.append(id)
        }
        // The oldest go first, a batch at a time.
        if order.count > limit {
            let dropped = order.count - limit + limit / 10
            for old in order.prefix(dropped) {
                shapes[old] = nil
            }
            order.removeFirst(dropped)
        }
    }

    var count: Int {
        shapes.count
    }
}
