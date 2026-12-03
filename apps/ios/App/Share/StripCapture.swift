import CoreGraphics

/// A point on the strip: a page, and how far down it (0 is its top, 1 its bottom). Unlike a y
/// offset it survives pages changing height as their images load, and carries over between
/// layouts of different widths (the reader with side padding, the capture screen without).
struct StripAnchor: Equatable, Comparable {
    var page: Int
    var fraction: CGFloat

    static func < (lhs: StripAnchor, rhs: StripAnchor) -> Bool {
        lhs.page == rhs.page ? lhs.fraction < rhs.fraction : lhs.page < rhs.page
    }
}

/// The vertical stretch of the strip a long screenshot covers.
struct StripSelection: Equatable {
    var top: StripAnchor
    var bottom: StripAnchor

    /// The pages it touches, top to bottom. A bottom right at a page's top does not take that page.
    var pages: ClosedRange<Int> {
        let last = bottom.fraction <= 0 && bottom.page > top.page ? bottom.page - 1 : bottom.page
        return top.page ... max(top.page, last)
    }

    /// The part of `page` it covers, as fractions of the page's height.
    func span(of page: Int) -> ClosedRange<CGFloat> {
        let from = page == top.page ? top.fraction : 0
        let to = page == bottom.page ? bottom.fraction : 1
        return min(from, to) ... max(from, to)
    }
}

/// Pages stacked top to bottom with `gap` between them: converts y offsets to anchors and back.
struct StripLayout: Equatable {
    var heights: [CGFloat]
    var gap: CGFloat = 0

    var totalHeight: CGFloat {
        heights.reduce(0, +) + gap * CGFloat(max(heights.count - 1, 0))
    }

    /// Where `page` starts.
    func top(of page: Int) -> CGFloat {
        let count = min(max(page, 0), heights.count)
        return heights.prefix(count).reduce(0, +) + gap * CGFloat(count)
    }

    func y(of anchor: StripAnchor) -> CGFloat {
        guard heights.indices.contains(anchor.page) else { return anchor.page < 0 ? 0 : totalHeight }
        return top(of: anchor.page) + heights[anchor.page] * min(max(anchor.fraction, 0), 1)
    }

    /// The anchor at `y`, clamped to the strip; a y in a gap belongs to the next page's top.
    func anchor(at y: CGFloat) -> StripAnchor {
        guard !heights.isEmpty else { return StripAnchor(page: 0, fraction: 0) }
        var start: CGFloat = 0
        for (page, height) in heights.enumerated() {
            if y < start + height || page == heights.count - 1 {
                let fraction = height > 0 ? (y - start) / height : 0
                return StripAnchor(page: page, fraction: min(max(fraction, 0), 1))
            }
            start += height
            if y < start + gap {
                return StripAnchor(page: page + 1, fraction: 0)
            }
            start += gap
        }
        return StripAnchor(page: heights.count - 1, fraction: 1)
    }

    /// `selection`'s top and bottom edges.
    func range(of selection: StripSelection) -> ClosedRange<CGFloat> {
        let top = y(of: selection.top)
        return top ... max(top, y(of: selection.bottom))
    }

    /// The selection from `top` to `bottom` (clamped and ordered), at least `minHeight` tall
    /// when the strip allows.
    func selection(from top: CGFloat, to bottom: CGFloat, minHeight: CGFloat = 0) -> StripSelection {
        let total = totalHeight
        var upper = min(max(min(top, bottom), 0), total)
        var lower = min(max(max(top, bottom), 0), total)
        if lower - upper < minHeight {
            lower = min(upper + minHeight, total)
            upper = max(lower - minHeight, 0)
        }
        return StripSelection(top: anchor(at: upper), bottom: anchor(at: lower))
    }
}

/// How the selected parts of the page images go into one tall image: each page's crop, in its
/// own pixels, scaled to a common width. The width is the widest page's, at most `maxWidth`;
/// past `maxHeight` the image stops, which `truncatedAt` marks so the screen can say so.
struct StitchPlan: Equatable {
    struct Slice: Equatable {
        let page: Int
        /// In the page image's pixels.
        let crop: CGRect
        /// In the stitched image's pixels.
        let destination: CGRect
    }

    static let maxWidth: CGFloat = 1440
    /// About 80 MB of pixels at the full width: enough for a long scene, safe for memory.
    static let maxHeight: CGFloat = 14400

    let width: CGFloat
    let height: CGFloat
    let slices: [Slice]
    /// Where the image stops when the selection is longer than `maxHeight`.
    let truncatedAt: StripAnchor?

    var truncated: Bool {
        truncatedAt != nil
    }

    /// The plan for `selection` over pages of the given pixel sizes (nil for a page whose size is
    /// unknown yet, which is left out). Nil when nothing would be drawn.
    static func make(
        selection: StripSelection,
        pixelSizes: [CGSize?],
        maxWidth: CGFloat = maxWidth,
        maxHeight: CGFloat = maxHeight
    ) -> StitchPlan? {
        let pages = selection.pages.filter { pixelSizes.indices.contains($0) }
        let sizes = pages.compactMap { page in pixelSizes[page].map { (page, $0) } }
            .filter { $0.1.width > 0 && $0.1.height > 0 }
        guard let widest = sizes.map(\.1.width).max() else { return nil }
        let width = min(widest, maxWidth).rounded()
        var slices: [Slice] = []
        var bottom: CGFloat = 0
        var truncatedAt: StripAnchor?
        for (page, size) in sizes {
            let span = selection.span(of: page)
            var cropHeight = (span.upperBound - span.lowerBound) * size.height
            guard cropHeight >= 0.5 else { continue }
            let scale = width / size.width
            var drawn = cropHeight * scale
            if bottom + drawn > maxHeight {
                drawn = maxHeight - bottom
                cropHeight = drawn / scale
                truncatedAt = StripAnchor(page: page, fraction: span.lowerBound + cropHeight / size.height)
            }
            let top = bottom.rounded()
            bottom += drawn
            slices.append(Slice(
                page: page,
                crop: CGRect(x: 0, y: span.lowerBound * size.height, width: size.width, height: cropHeight),
                destination: CGRect(x: 0, y: top, width: width, height: bottom.rounded() - top)
            ))
            if truncatedAt != nil {
                break
            }
        }
        let height = bottom.rounded()
        guard height >= 1, !slices.isEmpty else { return nil }
        return StitchPlan(width: width, height: height, slices: slices, truncatedAt: truncatedAt)
    }
}
