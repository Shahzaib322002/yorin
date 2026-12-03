import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
@testable import Tachiyomi

/// Zooming the card crop out past aspect-fill: the clamping, the grey-barred export, `art_fill`
/// on the wire and in `cards.scores`, and the panel (minus the bars) drawn on card fronts.
struct CardCropZoomOutTests {
    /// The frame in points: the art window's shape, at its master size.
    private let frame = CGSize(width: 1428, height: 2028)
    /// A wide panel: fill 2.028 pt/px, fit 0.714 pt/px.
    private let wide = CGSize(width: 2000, height: 1000)
    /// A tall panel: fill 1.428 pt/px, fit 0.507 pt/px.
    private let tall = CGSize(width: 1000, height: 4000)

    private func close(_ lhs: CGFloat, _ rhs: CGFloat, _ tolerance: CGFloat = 0.01) -> Bool {
        abs(lhs - rhs) <= tolerance
    }

    private func close(_ lhs: CGSize, _ rhs: CGSize) -> Bool {
        close(lhs.width, rhs.width) && close(lhs.height, rhs.height)
    }

    private func close(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        close(lhs.minX, rhs.minX) && close(lhs.minY, rhs.minY) && close(lhs.size, rhs.size)
    }

    // MARK: Zoom

    @Test func minZoomIsAspectFit() {
        #expect(close(CardCrop.minZoom(image: wide, frame: frame), 0.714 / 2.028, 0.0001))
        #expect(close(CardCrop.minZoom(image: tall, frame: frame), 0.507 / 1.428, 0.0001))
        // A panel in the frame's own shape: fit is fill.
        #expect(close(CardCrop.minZoom(image: CGSize(width: 714, height: 1014), frame: frame), 1, 0.0001))
        // An extreme strip keeps at least `minPanel` of the frame.
        #expect(CardCrop.minZoom(image: CGSize(width: 100, height: 5000), frame: frame) == CardCrop.minPanel)
        let minimum = CardCrop.minZoom(image: wide, frame: frame)
        #expect(CardCrop.clampedZoom(0.1, image: wide, frame: frame) == minimum)
        #expect(CardCrop.clampedZoom(0.5, image: wide, frame: frame) == 0.5)
        #expect(CardCrop.clampedZoom(10, image: wide, frame: frame) == CardCrop.maxZoom)
    }

    // MARK: Clamping

    @Test func coveringAxesStayCoveredAndSmallerAxesStayInside() {
        let far = CGSize(width: 10000, height: 10000)
        let back = CGSize(width: -10000, height: -10000)
        // Zoom 1: wide covers, height fills exactly.
        #expect(close(
            CardCrop.clamped(offset: far, image: wide, frame: frame, zoom: 1),
            CGSize(width: 1314, height: 0)
        ))
        // Zoom 0.6 (1.2168 pt/px, 2433.6 × 1216.8): x covers (slack 502.8), y inside (slack 405.6).
        #expect(close(
            CardCrop.clamped(offset: far, image: wide, frame: frame, zoom: 0.6),
            CGSize(width: 502.8, height: 405.6)
        ))
        #expect(close(
            CardCrop.clamped(offset: back, image: wide, frame: frame, zoom: 0.6),
            CGSize(width: -502.8, height: -405.6)
        ))
        // Inside the limits nothing moves.
        let free = CGSize(width: 100, height: -300)
        #expect(close(CardCrop.clamped(offset: free, image: wide, frame: frame, zoom: 0.6), free))
        // Fit (1428 × 714): x pinned; y moves until a bar is half the frame (357, not 657).
        let fit = CardCrop.minZoom(image: wide, frame: frame)
        #expect(close(
            CardCrop.clamped(offset: far, image: wide, frame: frame, zoom: fit),
            CGSize(width: 0, height: 357)
        ))
        // Tall at zoom 0.5 (0.714 pt/px, 714 × 2856): x inside (357), y covers (414).
        #expect(close(
            CardCrop.clamped(offset: back, image: tall, frame: frame, zoom: 0.5),
            CGSize(width: -357, height: -414)
        ))
        // Below the minimum the zoom counts as the minimum.
        #expect(close(
            CardCrop.clamped(offset: far, image: wide, frame: frame, zoom: 0.01),
            CGSize(width: 0, height: 357)
        ))
    }

    // MARK: Rects

    @Test func frameAndCropRectsReachPastThePanelWhenZoomedOut() {
        let fit = CardCrop.minZoom(image: wide, frame: frame)
        let rect = CardCrop.frameRect(image: wide, frame: frame, zoom: fit, offset: .zero)
        let height = 2028 / 0.714
        #expect(close(rect, CGRect(x: 0, y: 500 - height / 2, width: 2000, height: height)))
        #expect(close(
            CardCrop.cropRect(image: wide, frame: frame, zoom: fit, offset: .zero),
            CGRect(origin: .zero, size: wide)
        ))
        // At aspect-fill and above the frame rect is the crop, as before.
        let filled = CardCrop.frameRect(image: wide, frame: frame, zoom: 1, offset: .zero)
        #expect(close(filled, CardCrop.cropRect(image: wide, frame: frame, zoom: 1, offset: .zero)))
        #expect(close(filled, CGRect(x: 1000 - 352.07, y: 0, width: 704.14, height: 1000)))
    }

    @Test func exportPlacesThePanelUnstretched() {
        let fit = CardCrop.minZoom(image: wide, frame: frame)
        let rect = CardCrop.frameRect(image: wide, frame: frame, zoom: fit, offset: .zero)
        let (output, image) = CardArtExport.placement(pixels: wide, frame: rect)
        #expect(output == CGSize(width: 1428, height: 2028))
        #expect(close(image, CGRect(x: 0, y: 657, width: 1428, height: 714)))
        #expect(close(image.width / image.height, 2))
    }

    // MARK: art_fill

    private func fill(_ image: CGSize, zoom: CGFloat, offset: CGSize) -> CardArtFill {
        let rect = CardCrop.frameRect(image: image, frame: frame, zoom: zoom, offset: offset)
        let (output, placed) = CardArtExport.placement(pixels: image, frame: rect)
        return CardArtFill.of(image: placed, in: output)
    }

    @Test func artFillBothSidesOneSideAndNone() {
        #expect(fill(wide, zoom: 0.6, offset: .zero) == CardArtFill(top: 0.2, bottom: 0.2))
        #expect(fill(wide, zoom: 0.6, offset: CGSize(width: 0, height: 10000)) == CardArtFill(top: 0.4))
        #expect(fill(wide, zoom: 0.6, offset: CGSize(width: 0, height: -10000)) == CardArtFill(bottom: 0.4))
        let fit = CardCrop.minZoom(image: wide, frame: frame)
        #expect(fill(wide, zoom: fit, offset: .zero) == CardArtFill(top: 0.324, bottom: 0.324))
        #expect(fill(wide, zoom: fit, offset: CGSize(width: 0, height: 10000)) == CardArtFill(top: 0.5, bottom: 0.148))
        #expect(fill(tall, zoom: 0.5, offset: CGSize(width: -10000, height: 0)) == CardArtFill(right: 0.5))
        let none = fill(wide, zoom: 1, offset: CGSize(width: 500, height: 0))
        #expect(none == .none && none.isEmpty)
        #expect(fill(wide, zoom: 3, offset: .zero) == .none)
    }

    @Test func artFillValuesAreRoundedAndLimited() {
        #expect(CardArtFill.normalized(0.0049) == 0)
        #expect(CardArtFill.normalized(0.005) == 0.005)
        #expect(CardArtFill.normalized(0.12345) == 0.123)
        #expect(CardArtFill.normalized(0.7) == 0.5)
        #expect(CardArtFill.normalized(-0.2) == 0)
        #expect(CardArtFill.of(
            image: CGRect(x: 3, y: -5, width: 1000, height: 2000),
            in: CGSize(width: 1000, height: 2000)
        )
            == .none)
    }

    @Test func exportedJPEGHasGreyBarsAndTheFill() throws {
        let panel = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let pixels = CGSize(width: panel.size.width * panel.scale, height: panel.size.height * panel.scale)
        let fit = CardCrop.minZoom(image: pixels, frame: frame)
        let rect = CardCrop.frameRect(image: pixels, frame: frame, zoom: fit, offset: .zero)
        let upload = try #require(CardArtExport.upload(panel, frame: rect))
        #expect(upload.fill == CardArtFill(top: 0.324, bottom: 0.324))
        let source = try #require(CGImageSourceCreateWithData(upload.jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(abs(CGFloat(image.width) / CGFloat(image.height) - CardCrop.aspect) < 0.01)
        let top = try #require(Self.pixel(image, x: image.width / 2, y: 4))
        #expect(top.allSatisfy { abs(Int($0) - 128) <= 2 })
        let middle = try #require(Self.pixel(image, x: image.width / 2, y: image.height / 2))
        #expect(middle[0] > 200 && middle[1] < 60 && middle[2] < 60)
    }

    /// One pixel's RGB.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            // Bitmap y runs up; move the wanted pixel onto (0, 0).
            ctx.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
            return true
        }
        return drawn ? Array(data.prefix(3)) : nil
    }

    // MARK: The wire

    private let context = CardSeriesContext(
        seriesTitle: "Solo Leveling",
        sourceName: "MangaDex",
        chapterName: "Chapter 201",
        chapterNumber: nil,
        genres: ["Action"],
        seriesKey: "abc"
    )

    private func body(_ fill: CardArtFill?) throws -> [String: Any] {
        let request = CardPullRequest(artPath: "u1/x.jpg", context: context, artFill: fill)
        let data = try JSONEncoder().encode(request)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func artFillIsSentOnlyWhenThereAreBars() throws {
        #expect(try body(nil)["art_fill"] == nil)
        #expect(try body(.none)["art_fill"] == nil)
        let sent = try #require(try body(CardArtFill(top: 0.2, bottom: 0.15))["art_fill"] as? [String: Double])
        #expect(sent == ["left": 0, "top": 0.2, "right": 0, "bottom": 0.15])
        #expect(try body(nil)["art_path"] as? String == "u1/x.jpg")
    }

    @Test func scoresDecodeArtFill() throws {
        func scores(_ json: String) throws -> CardScores {
            try JSONDecoder().decode(CardScores.self, from: Data(json.utf8))
        }
        let full = try scores(#"{"composition":6,"art_fill":{"left":0,"top":0.25,"right":0,"bottom":0.1}}"#)
        #expect(full.artFill == CardArtFill(top: 0.25, bottom: 0.1))
        #expect(full.composition == 6)
        #expect(try scores(#"{"art_fill":{"left":0.1}}"#).artFill == CardArtFill(left: 0.1))
        #expect(try scores(#"{"composition":6}"#).artFill == nil)
        #expect(try scores(#"{"art_fill":null}"#).artFill == nil)
    }

    // MARK: Drawing the panel

    @Test func innerRectIsThePanelMinusTheBars() {
        let size = CGSize(width: 1428, height: 2028)
        let barred = CardArtFill(top: 0.25, bottom: 0.1)
        #expect(barred.innerRect(in: size) == CGRect(x: 0, y: 508, width: 1428, height: 1316))
        let sides = CardArtFill(left: 0.2, right: 0.1)
        #expect(sides.innerRect(in: size) == CGRect(x: 287, y: 0, width: 997, height: 2028))
        #expect(CardArtFill.none.innerRect(in: size) == CGRect(origin: .zero, size: size))
        // Bars that would leave nothing: the whole image.
        #expect(CardArtFill(left: 0.5, right: 0.5).innerRect(in: size) == CGRect(origin: .zero, size: size))
    }

    @MainActor
    @Test func cardImagesCarryOnlyThePanel() async throws {
        let store = CardStore(service: { nil }, me: { "u1" })
        var card = ShioriCardsTests.card("c1")
        card.artPath = "u1/\(UUID().uuidString.lowercased()).jpg"
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200))
            .jpegData(withCompressionQuality: 0.8) {
                UIColor.gray.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
            }
        await store.images.store(jpeg, bucket: CardBucket.art, path: card.artPath)
        let plain = try #require(await store.images(for: card).art)
        let full = CGSize(width: plain.width, height: plain.height)
        card.scores = CardScores(artFill: CardArtFill(top: 0.25, bottom: 0.25))
        let art = try #require(await store.images(for: card).art)
        let inner = CardArtFill(top: 0.25, bottom: 0.25).innerRect(in: full)
        #expect(art.width == plain.width)
        #expect(CGFloat(art.height) == inner.height)
        #expect(art.height < plain.height / 2 + 1)
    }
}
