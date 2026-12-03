import UIKit

/// The print sheet (CARD_SPEC §15 "Exports"): front and back side by side at poker-card size,
/// about 63 × 88 mm at 300 dpi, with crop marks, as a one-page PDF. Geometry in 300-dpi pixels.
/// The trim keeps the card's exact 5:7 (745 × 1043 px ≈ 63.1 × 88.3 mm), so both faces scale
/// uniformly; the printer's own die-cut radius is up to the print shop.
enum CardPrintSheet {
    static let dpi: CGFloat = 300
    static let trimMillimetres = CGSize(width: 63, height: 88)
    /// 745 × 1043: 63 mm wide (rounded up to a multiple of 5) and 7/5 of that high.
    static let cardPixels: CGSize = {
        let width = (pixels(millimetres: trimMillimetres.width) / 5).rounded(.up) * 5
        return CGSize(width: width, height: CardSpec.height(forWidth: width))
    }()

    /// 10 mm.
    static let margin: CGFloat = 118
    static let gutter: CGFloat = 118
    /// 2 mm from the trim, 5 mm long.
    static let markOffset: CGFloat = 24
    static let markLength: CGFloat = 59
    static let markWidth: CGFloat = 2
    static let captionBaseline: CGFloat = 1268
    static let captionSize: CGFloat = 24

    /// 1844 × 1279.
    static var pagePixels: CGSize {
        CGSize(width: margin * 2 + cardPixels.width * 2 + gutter, height: margin * 2 + cardPixels.height)
    }

    /// The page in PDF points (1 pt = 1/72 in).
    static var pagePoints: CGSize {
        CGSize(width: pagePixels.width * 72 / dpi, height: pagePixels.height * 72 / dpi)
    }

    static func pixels(millimetres: CGFloat) -> CGFloat {
        (millimetres / 25.4 * dpi).rounded()
    }

    static var frontTrim: CGRect {
        CGRect(origin: CGPoint(x: margin, y: margin), size: cardPixels)
    }

    static var backTrim: CGRect {
        CGRect(origin: CGPoint(x: margin + cardPixels.width + gutter, y: margin), size: cardPixels)
    }

    /// Two marks per trim corner, along the extensions of the trim's edges, outside the card.
    static func cropMarks(_ trim: CGRect) -> [(CGPoint, CGPoint)] {
        var marks: [(CGPoint, CGPoint)] = []
        for x in [trim.minX, trim.maxX] {
            marks.append((
                CGPoint(x: x, y: trim.minY - markOffset - markLength),
                CGPoint(x: x, y: trim.minY - markOffset)
            ))
            marks.append((
                CGPoint(x: x, y: trim.maxY + markOffset),
                CGPoint(x: x, y: trim.maxY + markOffset + markLength)
            ))
        }
        for y in [trim.minY, trim.maxY] {
            marks.append((
                CGPoint(x: trim.minX - markOffset - markLength, y: y),
                CGPoint(x: trim.minX - markOffset, y: y)
            ))
            marks.append((
                CGPoint(x: trim.maxX + markOffset, y: y),
                CGPoint(x: trim.maxX + markOffset + markLength, y: y)
            ))
        }
        return marks
    }

    /// "<name> · No. 0042 · 63 × 88 mm · print at 100 %".
    static func caption(name: String, serial: String) -> String {
        "\(name) · \(serial) · 63 × 88 mm · print at 100 %"
    }

    /// The one-page PDF.
    static func pdf(front: UIImage, back: UIImage, caption: String) -> Data {
        let page = CGRect(origin: .zero, size: pagePoints)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: caption, kCGPDFContextCreator as String: Brand.name]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { context in
            context.beginPage()
            let ctx = context.cgContext
            ctx.scaleBy(x: 72 / dpi, y: 72 / dpi)
            draw(front: front, back: back, caption: caption, in: ctx)
        }
    }

    /// Draws the sheet in pixel units (the PDF scales them to points).
    static func draw(front: UIImage, back: UIImage, caption: String, in ctx: CGContext) {
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: pagePixels))
        ctx.interpolationQuality = .high
        front.draw(in: frontTrim)
        back.draw(in: backTrim)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(markWidth)
        for (start, end) in cropMarks(frontTrim) + cropMarks(backTrim) {
            ctx.move(to: start)
            ctx.addLine(to: end)
        }
        ctx.strokePath()
        let font = UIFont.systemFont(ofSize: captionSize)
        let text = NSAttributedString(string: caption, attributes: [
            .font: font,
            .foregroundColor: UIColor(cgColor: CardColor.cgColor("#6B7280")),
        ])
        let width = text.size().width
        text.draw(at: CGPoint(x: (pagePixels.width - width) / 2, y: captionBaseline - font.ascender))
    }

    /// Writes the PDF to a temporary file named for the card, for sharing.
    static func temporaryFile(_ data: Data, name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Share", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name).appendingPathExtension("pdf")
        try data.write(to: url)
        return url
    }
}
