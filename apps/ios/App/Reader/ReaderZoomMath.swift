import CoreGraphics

/// The arithmetic behind the reader's zoom: page sizes for J2K's scale types, where a page opens,
/// double tap targets, and handing a drag from the long strip to its zoom frame.
enum ZoomMath {
    /// J2K's `MAX_ZOOM_SCALE`: pages zoom to five times their fitted size.
    static let pageMaxScale: CGFloat = 5
    /// J2K's `WebtoonRecyclerView.MAX_SCALE_RATE`.
    static let stripMaxScale: CGFloat = 3
    /// Double tap zooms to twice the fitted size, in both viewers, as J2K.
    static let doubleTapScale: CGFloat = 2

    /// The size, in points, a page of `pixels` is shown at before any zoom, for a scale type.
    static func baseSize(
        pixels: CGSize,
        viewport: CGSize,
        scaleType: PageScaleType,
        displayScale: CGFloat
    ) -> CGSize {
        guard pixels.width > 0, pixels.height > 0, viewport.width > 0, viewport.height > 0 else { return viewport }
        let width = viewport.width / pixels.width
        let height = viewport.height / pixels.height
        let factor: CGFloat
        switch scaleType {
        case .fitScreen: factor = min(width, height)
        case .stretch: return viewport
        case .fitWidth: factor = width
        case .fitHeight: factor = height
        case .original: factor = 1 / max(displayScale, 1)
        // J2K's smart fit: portrait pages fit the width, spreads fit the height.
        case .smartFit: factor = pixels.height > pixels.width ? width : height
        }
        return CGSize(width: pixels.width * factor, height: pixels.height * factor)
    }

    /// The pixel size of pages shown side by side (a double page spread): each scaled to the
    /// tallest one's height, their widths added up.
    static func spreadSize(_ pages: [CGSize]) -> CGSize {
        let height = pages.map(\.height).max() ?? 0
        guard height > 0 else { return .zero }
        let width = pages.reduce(0) { $0 + ($1.height > 0 ? $1.width * height / $1.height : 0) }
        return CGSize(width: width, height: height)
    }

    /// Insets that centre content smaller than the viewport.
    static func centeringInsets(content: CGSize, viewport: CGSize) -> (horizontal: CGFloat, vertical: CGFloat) {
        (max(0, (viewport.width - content.width) / 2), max(0, (viewport.height - content.height) / 2))
    }

    /// Where a page opens (J2K's zoom start position): the top, at the left, right or middle
    /// when wider than the screen. Smaller content is centred.
    static func startOffset(content: CGSize, viewport: CGSize, start: ZoomStart) -> CGPoint {
        let insets = centeringInsets(content: content, viewport: viewport)
        let spare = content.width - viewport.width
        let x: CGFloat = if spare <= 0 {
            -insets.horizontal
        } else {
            switch start {
            case .left, .automatic: 0
            case .right: spare
            case .center: spare / 2
            }
        }
        return CGPoint(x: x, y: content.height <= viewport.height ? -insets.vertical : 0)
    }

    /// The rect, in the unzoomed content's coordinates, to zoom to so that `point` ends up at the
    /// middle of the screen at `scale`, as J2K's double tap.
    static func zoomRect(around point: CGPoint, viewport: CGSize, scale: CGFloat) -> CGRect {
        let width = viewport.width / scale
        let height = viewport.height / scale
        return CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
    }

    /// The new offset of a horizontal pan by one screen ("navigate to pan"), kept inside the content.
    static func panOffset(current: CGFloat, viewport: CGFloat, range: ClosedRange<CGFloat>, forward: Bool) -> CGFloat {
        min(max(current + (forward ? viewport : -viewport), range.lowerBound), range.upperBound)
    }

    /// Hands a long strip drag that runs past the strip's start or end to the zoom frame, so the
    /// part of the zoomed screen beyond the edge can be reached (J2K pans its zoomed strip the same
    /// way at the first and last page). `inner` is the strip's offset and its range, in strip
    /// points; `outer` the zoom frame's offset and its maximum, in screen points.
    static func handoff(
        inner: CGFloat,
        innerRange: ClosedRange<CGFloat>,
        outer: CGFloat,
        outerMax: CGFloat,
        scale: CGFloat
    ) -> (inner: CGFloat, outer: CGFloat) {
        if inner < innerRange.lowerBound, outer > 0 {
            let move = min(outer, (innerRange.lowerBound - inner) * scale)
            return (inner + move / scale, outer - move)
        }
        if inner > innerRange.upperBound, outer < outerMax {
            let move = min(outerMax - outer, (inner - innerRange.upperBound) * scale)
            return (inner - move / scale, outer + move)
        }
        return (inner, outer)
    }
}

/// J2K's crop borders: finds the plain white or black margins around a page.
enum BorderCrop {
    /// How far from the edge colour a pixel may be and still count as margin.
    static let tolerance = 24
    /// Margins are only white-ish or black-ish, never coloured art.
    static let lightThreshold = 200
    static let darkThreshold = 55
    /// Never crop to less than this fraction of a side: a blank page stays whole.
    static let minimumKept: CGFloat = 0.3

    /// The part of a `width` × `height` greyscale image (row major) inside its margins, nil when
    /// there is nothing to crop.
    static func contentRect(gray: [UInt8], width: Int, height: Int) -> CGRect? {
        guard width > 2, height > 2, gray.count >= width * height else { return nil }
        func blank(_ count: Int, _ pixel: (Int) -> Int) -> Bool {
            let reference = pixel(0)
            guard reference >= lightThreshold || reference <= darkThreshold else { return false }
            // A few specks (scan dust, JPEG noise) do not make a line content.
            let allowed = max(1, count / 200)
            var outliers = 0
            for index in 0 ..< count where abs(pixel(index) - reference) > tolerance {
                outliers += 1
                if outliers > allowed {
                    return false
                }
            }
            return true
        }
        func row(_ y: Int) -> Bool {
            blank(width) { Int(gray[y * width + $0]) }
        }
        func column(_ x: Int) -> Bool {
            blank(height) { Int(gray[$0 * width + x]) }
        }
        var top = 0
        while top < height - 1, row(top) {
            top += 1
        }
        var bottom = height
        while bottom > top + 1, row(bottom - 1) {
            bottom -= 1
        }
        var left = 0
        while left < width - 1, column(left) {
            left += 1
        }
        var right = width
        while right > left + 1, column(right - 1) {
            right -= 1
        }
        let rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        guard rect.width >= CGFloat(width) * minimumKept, rect.height >= CGFloat(height) * minimumKept,
              rect.width < CGFloat(width) || rect.height < CGFloat(height) else { return nil }
        return rect
    }

    /// `contentRect` of `image`, measured on a small copy and returned in the image's pixels.
    static func contentRect(of image: CGImage) -> CGRect? {
        let sample: CGFloat = 400
        let scale = min(1, sample / CGFloat(max(image.width, image.height)))
        let width = max(3, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(3, Int((CGFloat(image.height) * scale).rounded()))
        var gray = [UInt8](repeating: 0, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            // Transparent pixels count as white, as on a white page.
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, let rect = contentRect(gray: gray, width: width, height: height) else { return nil }
        // Back to full size, rounding outwards so no content is lost.
        let sx = CGFloat(image.width) / CGFloat(width)
        let sy = CGFloat(image.height) / CGFloat(height)
        let minX = (rect.minX * sx).rounded(.down)
        let minY = (rect.minY * sy).rounded(.down)
        let maxX = min(CGFloat(image.width), (rect.maxX * sx).rounded(.up))
        let maxY = min(CGFloat(image.height), (rect.maxY * sy).rounded(.up))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
