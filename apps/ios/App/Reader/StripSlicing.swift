import CoreGraphics

/// Very tall long strip pages (whole chapters in one image, as some webtoon sites serve) are shown
/// as slices: one strip item per slice, each showing its band of the page. Only the slices on
/// screen then have an image layer, none taller than a GPU texture may be, instead of one layer
/// tens of thousands of points tall. Slices meet exactly, with no gap between them; the page gap
/// stays between pages.
enum StripSlicing {
    /// Pages taller than this many screens at the strip's width are sliced.
    static let threshold: CGFloat = 3.5
    /// Slices are about this many screens tall.
    static let sliceScreens: CGFloat = 1

    /// The bands of a page `pageHeight` points tall, from its top, for a screen `viewport` tall:
    /// the whole page when it is not tall enough to slice, else bands of whole points about a
    /// screen tall that cover the page exactly, each starting where the one before ends.
    static func slices(pageHeight: CGFloat, viewport: CGFloat) -> [ClosedRange<CGFloat>] {
        let height = max(pageHeight, 0)
        guard viewport > 0, height > viewport * threshold else { return [0 ... height] }
        let count = Int((height / (viewport * sliceScreens)).rounded(.up))
        var bounds = (0 ... count).map { (height * CGFloat($0) / CGFloat(count)).rounded() }
        bounds[count] = height
        return zip(bounds, bounds.dropFirst()).map { $0 ... $1 }
    }

    /// The image rows a band shows of an image `pixelHeight` rows tall laid over a page
    /// `pageHeight` points tall. Neighbouring bands share their boundary, so every row is shown
    /// once: no seam, no overlap.
    static func pixelRows(of band: ClosedRange<CGFloat>, pageHeight: CGFloat, pixelHeight: Int) -> Range<Int> {
        guard pageHeight > 0, pixelHeight > 0 else { return 0 ..< 0 }
        func row(_ y: CGFloat) -> Int {
            min(pixelHeight, max(0, Int((y / pageHeight * CGFloat(pixelHeight)).rounded())))
        }
        let top = row(band.lowerBound)
        return top ..< max(top, row(band.upperBound))
    }

    /// One strip item: a whole item, or a band of a sliced page.
    struct Piece: Equatable {
        /// The item it shows (an index into the items).
        let item: Int
        let slice: Int
        let sliceCount: Int
        /// The band of the item, from its top.
        let band: ClosedRange<CGFloat>
        /// Where it lies down the strip.
        let span: ClosedRange<CGFloat>
    }

    /// The strip's items cut into pieces: items at `spans` (laid out with the page gap between
    /// them) whose `sliceable` flag is set are cut into bands, the rest stay whole.
    static func pieces(
        spans: [ClosedRange<CGFloat>],
        sliceable: [Bool],
        viewport: CGFloat
    ) -> [Piece] {
        spans.enumerated().flatMap { item, span -> [Piece] in
            let height = span.upperBound - span.lowerBound
            let bands = sliceable.indices.contains(item) && sliceable[item]
                ? slices(pageHeight: height, viewport: viewport)
                : [0 ... height]
            return bands.enumerated().map { slice, band in
                Piece(
                    item: item,
                    slice: slice,
                    sliceCount: bands.count,
                    band: band,
                    span: span.lowerBound + band.lowerBound ... span.lowerBound + band.upperBound
                )
            }
        }
    }
}

/// The long strip's width and gaps: its side padding for phones in portrait and for wider screens
/// (an iPad, landscape), and the gap between pages.
enum StripWidth {
    /// The page gap's choices, in points.
    static let gaps = [0, 2, 4, 8, 16, 24]
    /// The wide side padding's choices, in percent; -1 follows the phone's.
    static let widePaddings = [-1, 0, 5, 10, 15, 20, 25, 30, 35]

    static func clampedGap(_ gap: Int) -> Int {
        min(max(gap, 0), gaps.last ?? 0)
    }

    static func clampedWidePadding(_ padding: Int) -> Int {
        padding < 0 ? -1 : min(padding, widePaddings.last ?? 0)
    }

    /// Whether the strip is shown wide: on an iPad, or wider than tall.
    static func isWide(_ size: CGSize, pad: Bool) -> Bool {
        pad || size.width > size.height
    }

    /// The side padding in percent for a strip of `size`: the wide one when set and wide.
    static func sidePadding(phone: Int, wide: Int, size: CGSize, pad: Bool) -> Int {
        wide >= 0 && isWide(size, pad: pad) ? wide : phone
    }

    static func gapTitle(_ gap: Int) -> String {
        gap == 0 ? "None" : "\(gap) pt"
    }

    static func widePaddingTitle(_ padding: Int) -> String {
        padding < 0 ? "Same as side padding" : "\(padding)%"
    }
}
