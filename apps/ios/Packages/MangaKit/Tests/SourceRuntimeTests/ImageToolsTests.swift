import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SourceRuntime

struct ImageToolsTests {
    /// A 4×2 PNG: left half red, right half blue.
    func makeImage() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 2, y: 0, width: 2, height: 2))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ))
        try CGImageDestinationAddImage(destination, #require(context.makeImage()), nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// RGBA of the pixel at (x, y), top-left origin.
    func pixel(_ data: Data, x: Int, y: Int) throws -> [UInt8] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = (y * image.width + x) * 4
        return Array(bytes[offset ..< offset + 4])
    }

    @Test func readsTheSizeWithoutDecoding() throws {
        let size = try #require(ImageTools.size(of: makeImage()))
        #expect(size.width == 4)
        #expect(size.height == 2)
    }

    @Test func swapsTilesLikeCanvasDrawBitmap() throws {
        let original = try makeImage()
        let swapped = try ImageTools.apply(ImageTransform(width: 4, height: 2, tiles: [
            .init(sx: 0, sy: 0, sw: 2, sh: 2, dx: 2, dy: 0),
            .init(sx: 2, sy: 0, sw: 2, sh: 2, dx: 0, dy: 0),
        ]), to: original)
        #expect(try pixel(swapped, x: 0, y: 0)[2] == 255) // blue now on the left
        #expect(try pixel(swapped, x: 3, y: 1)[0] == 255) // red now on the right
    }

    @Test func stacksTilesVerticallyWithATopLeftOrigin() throws {
        // Left half on top, right half below: a 2×4 image, red over blue.
        let stacked = try ImageTools.apply(ImageTransform(width: 2, height: 4, tiles: [
            .init(sx: 0, sy: 0, sw: 2, sh: 2, dx: 0, dy: 0),
            .init(sx: 2, sy: 0, sw: 2, sh: 2, dx: 0, dy: 2),
        ]), to: makeImage())
        #expect(try pixel(stacked, x: 0, y: 0)[0] == 255)
        #expect(try pixel(stacked, x: 1, y: 3)[2] == 255)
    }
}
