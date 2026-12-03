import CoreGraphics
import Foundation
import Testing
@testable import Tachiyomi

/// Panel detection on synthetic pages: white pages with black-bordered boxes for panels.
struct PanelDetectionTests {
    private let width = 300
    private let height = 450

    /// A white page with each box drawn as a black 3 pixel border around a light grey inside.
    private func page(_ boxes: [CGRect], background: UInt8 = 255, ink: UInt8 = 0) -> [UInt8] {
        var gray = [UInt8](repeating: background, count: width * height)
        for box in boxes {
            let minX = Int(box.minX)
            let minY = Int(box.minY)
            let maxX = Int(box.maxX)
            let maxY = Int(box.maxY)
            for y in minY ..< maxY {
                for x in minX ..< maxX {
                    let border = x < minX + 3 || x >= maxX - 3 || y < minY + 3 || y >= maxY - 3
                    gray[y * width + x] = border ? ink : 230
                }
            }
        }
        return gray
    }

    /// Where a found panel's middle falls, in page pixels.
    private func center(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX * CGFloat(width), y: rect.midY * CGFloat(height))
    }

    private func panel(_ found: CGRect, matches box: CGRect) -> Bool {
        box.contains(center(found))
            && abs(found.minX * CGFloat(width) - box.minX) < 12
            && abs(found.maxY * CGFloat(height) - box.maxY) < 12
    }

    private var grid: [CGRect] {
        [
            CGRect(x: 20, y: 20, width: 120, height: 195),
            CGRect(x: 160, y: 20, width: 120, height: 195),
            CGRect(x: 20, y: 235, width: 120, height: 195),
            CGRect(x: 160, y: 235, width: 120, height: 195),
        ]
    }

    @Test func aTwoByTwoGridReadsLeftToRight() {
        let found = PanelDetector.panels(gray: page(grid), width: width, height: height, rightToLeft: false)
        #expect(found.count == 4)
        guard found.count == 4 else { return }
        // Top left, top right, bottom left, bottom right.
        for (rect, box) in zip(found, [grid[0], grid[1], grid[2], grid[3]]) {
            #expect(panel(rect, matches: box))
        }
    }

    @Test func aTwoByTwoGridReadsRightToLeftInMangaMode() {
        let found = PanelDetector.panels(gray: page(grid), width: width, height: height, rightToLeft: true)
        #expect(found.count == 4)
        guard found.count == 4 else { return }
        // Top right, top left, bottom right, bottom left.
        for (rect, box) in zip(found, [grid[1], grid[0], grid[3], grid[2]]) {
            #expect(panel(rect, matches: box))
        }
    }

    @Test func threeRowsReadTopToBottomEachInReadingOrder() {
        let boxes = [
            CGRect(x: 20, y: 20, width: 260, height: 120),
            CGRect(x: 20, y: 160, width: 80, height: 130),
            CGRect(x: 120, y: 160, width: 160, height: 130),
            CGRect(x: 20, y: 310, width: 260, height: 120),
        ]
        let ltr = PanelDetector.panels(gray: page(boxes), width: width, height: height, rightToLeft: false)
        #expect(ltr.count == 4)
        if ltr.count == 4 {
            for (rect, box) in zip(ltr, boxes) {
                #expect(panel(rect, matches: box))
            }
        }
        let rtl = PanelDetector.panels(gray: page(boxes), width: width, height: height, rightToLeft: true)
        #expect(rtl.count == 4)
        if rtl.count == 4 {
            for (rect, box) in zip(rtl, [boxes[0], boxes[2], boxes[1], boxes[3]]) {
                #expect(panel(rect, matches: box))
            }
        }
    }

    @Test func aTallPanelBesideTwoStackedOnesReadsByColumn() {
        // No gutter crosses the page: the cut goes down the middle first.
        let boxes = [
            CGRect(x: 20, y: 20, width: 120, height: 410),
            CGRect(x: 160, y: 20, width: 120, height: 195),
            CGRect(x: 160, y: 235, width: 120, height: 195),
        ]
        let rtl = PanelDetector.panels(gray: page(boxes), width: width, height: height, rightToLeft: true)
        #expect(rtl.count == 3)
        if rtl.count == 3 {
            for (rect, box) in zip(rtl, [boxes[1], boxes[2], boxes[0]]) {
                #expect(panel(rect, matches: box))
            }
        }
    }

    @Test func dropsSpecksLikePageNumbers() {
        var gray = page(grid)
        // A small mark at the bottom margin.
        for y in 438 ..< 442 {
            for x in 148 ..< 152 {
                gray[y * width + x] = 0
            }
        }
        let found = PanelDetector.panels(gray: gray, width: width, height: height, rightToLeft: false)
        #expect(found.count == 4)
    }

    @Test func blackGuttersWorkToo() {
        let gray = page(grid, background: 0, ink: 255)
        let found = PanelDetector.panels(gray: gray, width: width, height: height, rightToLeft: false)
        #expect(found.count == 4)
    }

    @Test func aPageWithoutGuttersIsOnePanel() {
        // Art across the whole page: a gradient with no blank lines.
        var gray = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                gray[y * width + x] = UInt8(60 + (x + y) % 120)
            }
        }
        let found = PanelDetector.panels(gray: gray, width: width, height: height, rightToLeft: true)
        #expect(found == PanelDetector.wholePage)
    }

    @Test func aBlankOrSinglePanelPageIsTheWholePage() {
        let blank = [UInt8](repeating: 255, count: width * height)
        #expect(PanelDetector.panels(gray: blank, width: width, height: height, rightToLeft: false)
            == PanelDetector.wholePage)
        let single = page([CGRect(x: 20, y: 20, width: 260, height: 410)])
        #expect(PanelDetector.panels(gray: single, width: width, height: height, rightToLeft: false)
            == PanelDetector.wholePage)
    }

    @Test func panelsAreFractionsOfThePageWithABitOfMargin() {
        let found = PanelDetector.panels(gray: page(grid), width: width, height: height, rightToLeft: false)
        for rect in found {
            #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1)
        }
        if let first = found.first {
            #expect(first.minX * CGFloat(width) < 20)
            #expect(first.maxX * CGFloat(width) > 140)
        }
    }

    @Test func detectsOnAnImageToo() throws {
        var gray = page(grid)
        let image = try #require(gray.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.makeImage()
        })
        #expect(PanelDetector.panels(of: image, rightToLeft: false).count == 4)
    }

    @Test func panelByPanelIsKeptInTheSeriesFlags() {
        var flags = SeriesReaderFlags(readingMode: .rightToLeft)
        flags.panelByPanel = true
        let encoded = flags.applied(to: 0)
        #expect(SeriesReaderFlags(viewerFlags: encoded).panelByPanel)
        #expect(SeriesReaderFlags(viewerFlags: encoded).readingMode == .rightToLeft)
        // It alone does not make the series' display settings its own.
        var only = SeriesReaderFlags()
        only.panelByPanel = true
        #expect(!only.isCustomized)
    }
}
