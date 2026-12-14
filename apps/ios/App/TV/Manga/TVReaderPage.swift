import CoreGraphics
import Foundation
import ImageIO
import MangaCore
import Observation

/// What a page is decoded for: the size it is shown at, in pixels. The shared `PageDownsample` adds 1.5× of
/// headroom for phones; the TV shows pages at one fixed size, so the target is divided by it and pages decode
/// at exactly the size they are shown at, never more.
struct TVPageTarget: Equatable, Sendable {
    var width: CGFloat
    var height: CGFloat?

    var decodeTarget: PageDecodeTarget {
        PageDecodeTarget(
            width: (width / PageDownsample.headroom).rounded(.down),
            height: height.map { ($0 / PageDownsample.headroom).rounded(.down) }
        )
    }
}

/// Runs a few page decodes at a time, so a preload does not take every core from the picture being shown.
actor TVDecodeGate {
    static let shared = TVDecodeGate(limit: 2)
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        if running < limit {
            running += 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
        let value = await Task.detached(priority: .userInitiated, operation: work).value
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
        return value
    }
}

/// One page of a chapter in the TV reader: its image as it loads, decoded with ImageIO at the size it is shown at.
/// A tall page (a webtoon's) is cut into bands no taller than the GPU takes in one texture.
@MainActor
@Observable
final class TVReaderPage: Identifiable {
    enum State: Equatable {
        case queued, loading, ready, failed(String)
    }

    /// The tallest band of a page, in pixels.
    nonisolated static let bandHeight = 4096

    nonisolated let id: String
    let chapterID: Int64
    let index: Int
    private var page: Page
    private(set) var state = State.queued
    /// The page's bands from the top; one for an ordinary page.
    private(set) var bands: [CGImage] = []
    /// Width over height of the page.
    private(set) var aspect: CGFloat?
    @ObservationIgnored var target: TVPageTarget?

    init(chapterID: Int64, page: Page) {
        id = "\(chapterID)-\(page.index)"
        self.chapterID = chapterID
        index = page.index
        self.page = page
    }

    var isLoaded: Bool {
        state == .ready
    }

    func load(from source: (any Source)?) async {
        if case .failed = state {} else if state != .queued {
            return
        }
        state = .loading
        do {
            guard let source else { throw SourceError.unsupported("This chapter's source is not installed.") }
            if page.imageURL == nil {
                page.imageURL = try await source.imageURL(page)
            }
            let data = try await source.fetchImage(page)
            let target = target?.decodeTarget
            let decoded = await TVDecodeGate.shared.run { () -> Decoded? in
                guard let page = PageDecoder.decode(data, target: target) else { return nil }
                return Decoded(bands: Self.slice(page.image), original: page.originalSize)
            }
            guard let decoded else { throw URLError(.cannotDecodeContentData) }
            guard state == .loading else { return }
            bands = decoded.bands
            aspect = decoded.original.height > 0 ? decoded.original.width / decoded.original.height : nil
            state = .ready
        } catch {
            if state == .loading {
                state = .failed(TVPlayerModel.text(error))
            }
        }
    }

    /// Frees the pixels (a page far from the one being read); the shape is kept so the strip does not jump.
    func unload() {
        guard state == .ready || state == .loading else { return }
        bands = []
        state = .queued
    }

    func retry() {
        if case .failed = state {
            state = .queued
        }
    }

    /// A decoded page, handed back from the decode queue.
    private struct Decoded: @unchecked Sendable {
        let bands: [CGImage]
        let original: CGSize
    }

    /// Cuts an image into bands of at most `bandHeight` pixels, each a bitmap of its own.
    nonisolated static func slice(_ image: CGImage) -> [CGImage] {
        guard image.height > bandHeight else { return [image] }
        var bands: [CGImage] = []
        var top = 0
        while top < image.height {
            let height = min(bandHeight, image.height - top)
            guard let piece = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) else {
                return [image]
            }
            bands.append(PageDecoder.detachedCopy(of: piece) ?? piece)
            top += height
        }
        return bands
    }
}
