import CoreGraphics

/// Finds a comic page's panels for panel by panel reading, on the device: the gutters between
/// panels are found on a small greyscale copy of the page with row and column profiles, and the
/// page is cut along them again and again (XY-cut) until no gutter crosses a piece. Pieces too
/// small to be panels (page numbers, stray text) join their nearest panel. When the cut does not
/// look like a comic layout, the whole page is one panel.
enum PanelDetector {
    /// Pixels at least this light (or at most this dark, on black pages) count as gutter.
    static let lightThreshold: UInt8 = 200
    static let darkThreshold: UInt8 = 55
    /// The share of a gutter line that may still be ink (scan dust, a speech bubble's tail).
    static let inkAllowance = 0.01
    /// A gutter is at least this fraction of the page's long side thick.
    static let minimumGutter = 0.006
    /// Pieces under this fraction of the page's area are specks, dropped.
    static let noiseArea = 0.004
    /// Pieces under this fraction of the page's area, or thinner than `minimumSide` of a side,
    /// are not panels on their own and join their nearest panel.
    static let smallArea = 0.025
    static let minimumSide = 0.06
    /// Panels that cover less of the page than this mean the cut went wrong.
    static let minimumCoverage = 0.45
    /// More panels than this is not a comic layout (a page of text, a texture).
    static let maximumPanels = 16
    /// How far past its border a panel is shown, as a fraction of the page's short side.
    static let padding = 0.012
    /// The long side of the copy the page is measured on.
    static let sampleSide: CGFloat = 600

    /// The whole page, the answer when the page has no clear panels.
    static let wholePage = [CGRect(x: 0, y: 0, width: 1, height: 1)]

    /// The panels of a `width` × `height` greyscale page (row major), in reading order: rows top
    /// to bottom, panels in a row right to left in `rightToLeft`, left to right otherwise. Rects
    /// are fractions of the page (0…1). A page without clear panels gives `wholePage`.
    static func panels(gray: [UInt8], width: Int, height: Int, rightToLeft: Bool) -> [CGRect] {
        guard width > 8, height > 8, gray.count >= width * height else { return wholePage }
        let page = Grid(gray: gray, width: width, height: height)
        let gap = max(2, Int((Double(max(width, height)) * minimumGutter).rounded()))
        var found: [Box] = []
        page.cut(page.trimmed(Box(x: 0, y: 0, width: width, height: height)), gap: gap, rightToLeft: rightToLeft) {
            found.append($0)
        }
        let pageArea = Double(width * height)
        let merged = merge(found, pageArea: pageArea, width: width, height: height)
        let coverage = merged.reduce(0) { $0 + Double($1.area) } / pageArea
        guard merged.count >= 2, merged.count <= maximumPanels, coverage >= minimumCoverage else {
            return wholePage
        }
        let pad = Double(min(width, height)) * padding
        return merged.map { box in
            let minX = max(0, Double(box.x) - pad)
            let minY = max(0, Double(box.y) - pad)
            let maxX = min(Double(width), Double(box.x + box.width) + pad)
            let maxY = min(Double(height), Double(box.y + box.height) + pad)
            return CGRect(
                x: minX / Double(width),
                y: minY / Double(height),
                width: (maxX - minX) / Double(width),
                height: (maxY - minY) / Double(height)
            )
        }
    }

    /// `panels` of an image, measured on a small greyscale copy.
    static func panels(of image: CGImage, rightToLeft: Bool) -> [CGRect] {
        let scale = min(1, sampleSide / CGFloat(max(image.width, image.height)))
        let width = max(9, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(9, Int((CGFloat(image.height) * scale).rounded()))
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
            context.interpolationQuality = .medium
            // Transparent pixels count as white, as on a white page.
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return wholePage }
        return panels(gray: gray, width: width, height: height, rightToLeft: rightToLeft)
    }

    // MARK: Pieces

    /// A piece of the page, in sample pixels.
    struct Box: Equatable {
        var x: Int
        var y: Int
        var width: Int
        var height: Int

        var area: Int {
            width * height
        }

        func union(_ other: Box) -> Box {
            let minX = min(x, other.x)
            let minY = min(y, other.y)
            let maxX = max(x + width, other.x + other.width)
            let maxY = max(y + height, other.y + other.height)
            return Box(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        /// The empty space between two boxes (0 when they touch or overlap).
        func distance(to other: Box) -> Int {
            let dx = max(0, max(other.x - (x + width), x - (other.x + other.width)))
            let dy = max(0, max(other.y - (y + height), y - (other.y + other.height)))
            return dx + dy
        }
    }

    /// Drops specks and joins small pieces to their nearest panel, keeping reading order.
    static func merge(_ boxes: [Box], pageArea: Double, width: Int, height: Int) -> [Box] {
        let kept = boxes.filter { Double($0.area) >= pageArea * noiseArea }
        func isSmall(_ box: Box) -> Bool {
            Double(box.area) < pageArea * smallArea
                || Double(box.width) < Double(width) * minimumSide
                || Double(box.height) < Double(height) * minimumSide
        }
        var panels = kept.filter { !isSmall($0) }
        guard !panels.isEmpty else { return kept }
        for small in kept where isSmall(small) {
            guard let nearest = panels.indices
                .min(by: { panels[$0].distance(to: small) < panels[$1].distance(to: small) })
            else { continue }
            panels[nearest] = panels[nearest].union(small)
        }
        return panels
    }

    /// The page's pixels, with the tests the cut needs.
    struct Grid {
        let gray: [UInt8]
        let width: Int
        let height: Int
        /// Whether the gutters are dark: the page's outer edge is mostly dark.
        let darkGutters: Bool

        init(gray: [UInt8], width: Int, height: Int) {
            self.gray = gray
            self.width = width
            self.height = height
            var dark = 0
            var total = 0
            for x in 0 ..< width {
                for y in [0, height - 1] {
                    total += 1
                    dark += gray[y * width + x] <= PanelDetector.darkThreshold ? 1 : 0
                }
            }
            for y in 0 ..< height {
                for x in [0, width - 1] {
                    total += 1
                    dark += gray[y * width + x] <= PanelDetector.darkThreshold ? 1 : 0
                }
            }
            darkGutters = dark * 2 > total
        }

        private func isGutter(_ value: UInt8) -> Bool {
            darkGutters ? value <= PanelDetector.darkThreshold : value >= PanelDetector.lightThreshold
        }

        private func allowance(_ count: Int) -> Int {
            Int(Double(count) * PanelDetector.inkAllowance)
        }

        /// Whether row `y` is gutter across the box.
        func blankRow(_ y: Int, in box: Box) -> Bool {
            var ink = 0
            let limit = allowance(box.width)
            let start = y * width
            for x in box.x ..< box.x + box.width where !isGutter(gray[start + x]) {
                ink += 1
                if ink > limit {
                    return false
                }
            }
            return true
        }

        /// Whether column `x` is gutter down the box.
        func blankColumn(_ x: Int, in box: Box) -> Bool {
            var ink = 0
            let limit = allowance(box.height)
            for y in box.y ..< box.y + box.height where !isGutter(gray[y * width + x]) {
                ink += 1
                if ink > limit {
                    return false
                }
            }
            return true
        }

        /// The box without the gutter around its content; empty when it is all gutter.
        func trimmed(_ box: Box) -> Box {
            var top = box.y
            var bottom = box.y + box.height
            while top < bottom, blankRow(top, in: box) {
                top += 1
            }
            while bottom > top, blankRow(bottom - 1, in: box) {
                bottom -= 1
            }
            guard bottom > top else { return Box(x: box.x, y: box.y, width: 0, height: 0) }
            let rows = Box(x: box.x, y: top, width: box.width, height: bottom - top)
            var left = rows.x
            var right = rows.x + rows.width
            while left < right, blankColumn(left, in: rows) {
                left += 1
            }
            while right > left, blankColumn(right - 1, in: rows) {
                right -= 1
            }
            return Box(x: left, y: rows.y, width: right - left, height: rows.height)
        }

        /// The pieces of a box between gutters at least `gap` thick, along rows or columns.
        private func split(_ box: Box, gap: Int, rows: Bool) -> [Box] {
            let length = rows ? box.height : box.width
            var pieces: [Box] = []
            var start = 0
            var blankRun = 0
            for offset in 0 ..< length {
                let blank = rows ? blankRow(box.y + offset, in: box) : blankColumn(box.x + offset, in: box)
                if blank {
                    blankRun += 1
                    continue
                }
                if blankRun >= gap, offset - blankRun > start {
                    pieces.append(piece(of: box, from: start, to: offset - blankRun, rows: rows))
                    start = offset
                } else if blankRun >= gap {
                    start = offset
                }
                blankRun = 0
            }
            if length - blankRun > start {
                pieces.append(piece(of: box, from: start, to: length - blankRun, rows: rows))
            }
            return pieces
        }

        private func piece(of box: Box, from start: Int, to end: Int, rows: Bool) -> Box {
            rows
                ? Box(x: box.x, y: box.y + start, width: box.width, height: end - start)
                : Box(x: box.x + start, y: box.y, width: end - start, height: box.height)
        }

        /// Cuts a box along its gutters, rows first, and hands each panel to `emit` in reading
        /// order.
        func cut(_ box: Box, gap: Int, rightToLeft: Bool, depth: Int = 0, emit: (Box) -> Void) {
            guard box.width > 0, box.height > 0 else { return }
            guard depth < 12 else {
                emit(box)
                return
            }
            let rows = split(box, gap: gap, rows: true)
            if rows.count > 1 {
                for row in rows {
                    cut(trimmed(row), gap: gap, rightToLeft: rightToLeft, depth: depth + 1, emit: emit)
                }
                return
            }
            let columns = split(box, gap: gap, rows: false)
            if columns.count > 1 {
                for column in rightToLeft ? columns.reversed() : columns {
                    cut(trimmed(column), gap: gap, rightToLeft: rightToLeft, depth: depth + 1, emit: emit)
                }
                return
            }
            emit(box)
        }
    }
}
