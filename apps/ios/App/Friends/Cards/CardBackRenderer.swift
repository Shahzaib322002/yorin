import CoreText
import SwiftUI
import UIKit

/// What a card's back shows, ready to draw off the main actor.
struct CardBackFace: Hashable, Sendable {
    var name: String
    var grade: CardGrade
    var content: CardBackContent

    init(card: ShioriCard) {
        name = card.cardName
        grade = card.grade
        content = CardBackContent(grade: card.grade, series: card.seriesTitle, serial: card.serial)
    }
}

/// The print-ready back (Cards v1.2 "Pull back" + "Halo") as an image, `scale` × 1500 × 2100.
enum CardBackRenderer {
    static func render(_ face: CardBackFace, scale: CGFloat = 1) -> UIImage {
        render(face.content, scale: scale)
    }

    static func render(_ content: CardBackContent, scale: CGFloat = 1) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let width = (CardSpec.width * scale).rounded()
        let size = CGSize(width: width, height: CardSpec.height(forWidth: width).rounded())
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            CardBackArt.draw(content, in: context.cgContext, size: size)
        }
    }

    /// The 1500 × 2100 PNG.
    static func png(_ face: CardBackFace) -> Data? {
        render(face).pngData()
    }
}

/// Draws the back with Core Graphics in a top-left-origin context, the design's 750 × 1050 space
/// scaled uniformly to `size` (5:7). A port of `PAT[0]`, the `Halo` layout, `K()`, `T()`, `defs()`
/// and `extras()` from card-backs.html.
enum CardBackArt {
    typealias Design = CardBackDesign

    static func draw(_ content: CardBackContent, in ctx: CGContext, size: CGSize) {
        let palette = CardBackPalette.of(content.grade)
        let scale = min(size.width / Design.size.width, size.height / Design.size.height)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(
            x: (size.width - Design.size.width * scale) / 2,
            y: (size.height - Design.size.height * scale) / 2
        )
        ctx.scaleBy(x: scale, y: scale)
        let card = CGRect(origin: .zero, size: Design.size)
        let radius = CardSpec.cornerRadius(width: Design.size.width)
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        // Text draws through UIKit into this context.
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        background(palette, ctx: ctx)
        extras(palette, ctx: ctx)
        ctx.saveGState()
        ctx.setAlpha(palette.strength * min(Design.patternStrength, 1))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        pullBack(palette, ctx: ctx)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        halo(palette, content: content, ctx: ctx)
    }

    // MARK: Background and extras

    private static func background(_ palette: CardBackPalette, ctx: CGContext) {
        // bg: radial at (.5, .42), r .85 of the bounding box (an ellipse on a 5:7 card).
        ellipseGradient(
            ctx,
            ellipse(center: CGPoint(x: 375, y: 0.42 * 1050), radii: CGSize(width: 0.85 * 750, height: 0.85 * 1050)),
            stops: [Stop(0, palette.background.inner, 1), Stop(1, palette.background.outer, 1)],
            extend: true
        )
    }

    private static func extras(_ palette: CardBackPalette, ctx: CGContext) {
        if palette.aurora {
            for (rect, hex, alpha) in [
                (CGRect(x: 120 - 380, y: 180 - 260, width: 760, height: 520), "#5FFFE0", 0.18),
                (CGRect(x: 660 - 400, y: 880 - 300, width: 800, height: 600), "#FF6CD0", 0.16),
                (CGRect(x: 560 - 300, y: 300 - 240, width: 600, height: 480), "#8A7CFF", 0.2),
            ] {
                ellipseGlow(ctx, rect, hex: hex, alpha: alpha)
            }
        }
        if palette.stars {
            ellipseGlow(ctx, CGRect(x: 560 - 360, y: 250 - 280, width: 720, height: 560), hex: "#F2A7C8", alpha: 0.2)
            for star in Design.stars() {
                ctx.setFillColor(color("#FFFFFF", star.opacity))
                ctx.fillEllipse(in: ellipse(
                    center: star.center,
                    radii: CGSize(width: star.radius, height: star.radius)
                ))
            }
        }
    }

    // MARK: Pattern P1 "Pull back"

    private static func pullBack(_ palette: CardBackPalette, ctx: CGContext) {
        let accent = palette.accent
        // The diamond lattice (56 px tiles).
        let tile = Design.latticeTile
        let lattice = CGMutablePath()
        for y in stride(from: CGFloat(0), to: Design.size.height, by: tile) {
            for x in stride(from: CGFloat(0), to: Design.size.width, by: tile) {
                lattice.addLines(between: [
                    CGPoint(x: x, y: y + tile / 2), CGPoint(x: x + tile / 2, y: y),
                    CGPoint(x: x + tile, y: y + tile / 2), CGPoint(x: x + tile / 2, y: y + tile),
                ])
                lattice.closeSubpath()
            }
        }
        stroke(ctx, lattice, color(accent, 0.16), width: 1)
        // The vignette: black 30 % at (.5, .43) fading out by 60 % of r .7.
        ellipseGradient(
            ctx,
            Self.ellipse(center: CGPoint(x: 375, y: 0.43 * 1050), radii: CGSize(width: 0.7 * 750, height: 0.7 * 1050)),
            stops: [Stop(0, "#000000", 0.3), Stop(0.6, "#000000", 0)],
            extend: false
        )
        // The double frame: metal outer line, accent inner line.
        let outer = CGRect(x: 18, y: 18, width: 714, height: 1014)
        strokeMetal(
            ctx,
            CGPath(roundedRect: outer, cornerWidth: 18, cornerHeight: 18, transform: nil),
            width: 2,
            box: outer,
            palette: palette
        )
        let inner = CGRect(x: 28, y: 28, width: 694, height: 994)
        stroke(
            ctx,
            CGPath(roundedRect: inner, cornerWidth: 12, cornerHeight: 12, transform: nil),
            color(accent, 0.55),
            width: 1
        )
        corners(accent, ctx: ctx)
        edgeMarks(accent, ctx: ctx)
        ring(accent, ctx: ctx)
    }

    /// The dotted ring (36 dots) and its 48 ticks round the logo.
    private static func ring(_ accent: String, ctx: CGContext) {
        ctx.setFillColor(color(accent, 0.55))
        for (center, radius) in Design.ringDots() {
            ctx.fillEllipse(in: ellipse(center: center, radii: CGSize(width: radius, height: radius)))
        }
        let ticks = CGMutablePath()
        for (start, end) in Design.ringTicks() {
            ticks.move(to: start)
            ticks.addLine(to: end)
        }
        stroke(ctx, ticks, color(accent, 0.28), width: 1)
    }

    /// Two arcs (r 70 and 52) round each inner corner, and a small diamond 24 px in.
    private static func corners(_ accent: String, ctx: CGContext) {
        for (cx, cy, sx, sy) in [(28.0, 28.0, 1.0, 1.0), (722, 28, -1, 1), (28, 1022, 1, -1), (722, 1022, -1, -1)] {
            let arcs = CGMutablePath()
            for radius in [70.0, 52.0] {
                // From (cx, cy + sy·r) to (cx + sx·r, cy) round the centre (cx + sx·r, cy + sy·r).
                let center = CGPoint(x: cx + sx * radius, y: cy + sy * radius)
                let start = atan2(0, -sx)
                let end = atan2(-sy, 0)
                arcs.move(to: CGPoint(x: cx, y: cy + sy * radius))
                arcs.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: sx * sy < 0)
            }
            stroke(ctx, arcs, color(accent, 0.7), width: 1.2)
            let spot = CGPoint(x: cx + sx * 24, y: cy + sy * 24)
            var turn = CGAffineTransform(rotationAngle: .pi / 4)
                .concatenating(CGAffineTransform(translationX: spot.x, y: spot.y))
            let diamond = CGPath(rect: CGRect(x: -5, y: -5, width: 10, height: 10), transform: &turn)
            stroke(ctx, diamond, color(accent, 1), width: 1.2)
        }
    }

    /// ✦ on the middle of each edge.
    private static func edgeMarks(_ accent: String, ctx: CGContext) {
        for point in [
            CGPoint(x: 375, y: 26),
            CGPoint(x: 375, y: 1030),
            CGPoint(x: 26, y: 525),
            CGPoint(x: 724, y: 525),
        ] {
            text(
                "✦",
                font: .systemFont(ofSize: 18),
                color: color(accent, 1),
                at: CGPoint(x: point.x, y: point.y + 6)
            )
        }
    }

    // MARK: Layout L25 "Halo"

    private static func halo(_ palette: CardBackPalette, content: CardBackContent, ctx: CGContext) {
        let center = Design.haloCenter
        let radius = Design.haloRadius
        ellipseGradient(
            ctx,
            Self.ellipse(center: center, radii: CGSize(width: radius, height: radius)),
            stops: [Stop(0, palette.accent, 0.32), Stop(0.5, palette.accent, 0.08), Stop(1, palette.accent, 0)],
            extend: false
        )
        logo(palette, ctx: ctx)
        if let series = content.seriesLine {
            var size = Design.seriesSize
            let kern: CGFloat = 3.4
            while size > 6, CardMetadataFont.width(series, size: size, kern: kern) > Design.seriesMaxWidth {
                size -= 0.25
            }
            text(
                series,
                font: CardMetadataFont.font(size: size),
                color: color(palette.ink, 0.5),
                kern: kern,
                at: CGPoint(x: 375, y: Design.seriesBaseline)
            )
        }
        if let number = content.numberLine {
            text(
                number,
                font: CardMetadataFont.font(size: Design.numberSize),
                color: color(palette.ink, 0.3),
                kern: 3,
                at: CGPoint(x: 375, y: Design.numberBaseline)
            )
        }
    }

    /// 栞 in the grade's metal gradient (diagonal over its box), centred on the halo, 95 %.
    private static func logo(_ palette: CardBackPalette, ctx: CGContext) {
        guard let path = logoPath(size: Design.logoSize) else { return }
        let box = path.boundingBox
        let placed = CGMutablePath()
        placed.addPath(path, transform: CGAffineTransform(
            translationX: Design.haloCenter.x - box.midX,
            y: Design.haloCenter.y - box.midY
        ))
        let bounds = placed.boundingBox
        ctx.saveGState()
        ctx.setAlpha(0.95)
        ctx.addPath(placed)
        ctx.clip()
        drawMetal(ctx, palette: palette, box: bounds)
        ctx.restoreGState()
    }

    /// 栞's outline in Hiragino Mincho (the heaviest weight iOS has), y down, origin at its pen.
    static func logoPath(size: CGFloat) -> CGPath? {
        let names = ["HiraMinProN-W6", "HiraMinProN-W3"]
        for name in names {
            let font = CTFontCreateWithName(name as CFString, size, nil)
            var characters: [UniChar] = Array("栞".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count), glyphs[0] != 0 else {
                continue
            }
            var flip = CGAffineTransform(scaleX: 1, y: -1)
            if let path = CTFontCreatePathForGlyph(font, glyphs[0], &flip) {
                return path
            }
        }
        return nil
    }

    // MARK: Helpers

    private static func color(_ hex: String, _ alpha: CGFloat) -> CGColor {
        let base = CardColor.cgColor(hex)
        return base.copy(alpha: alpha * base.alpha) ?? base
    }

    private static func stroke(_ ctx: CGContext, _ path: CGPath, _ color: CGColor, width: CGFloat) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// A stroke filled with the metal gradient laid over `box` (SVG objectBoundingBox 0,0 → 1,1).
    private static func strokeMetal(
        _ ctx: CGContext,
        _ path: CGPath,
        width: CGFloat,
        box: CGRect,
        palette: CardBackPalette
    ) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(width)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        drawMetal(ctx, palette: palette, box: box)
        ctx.restoreGState()
    }

    private static func drawMetal(_ ctx: CGContext, palette: CardBackPalette, box: CGRect) {
        let last = CGFloat(max(palette.metal.count - 1, 1))
        let stops = palette.metal.enumerated().map { Stop(CGFloat($0.offset) / last, $0.element, 1) }
        guard let gradient = gradient(stops) else { return }
        ctx.saveGState()
        ctx.concatenate(CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY))
        ctx.drawLinearGradient(
            gradient,
            start: .zero,
            end: CGPoint(x: 1, y: 1),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    /// One gradient stop: where, which colour and how opaque.
    struct Stop {
        var location: CGFloat
        var hex: String
        var alpha: CGFloat

        init(_ location: CGFloat, _ hex: String, _ alpha: CGFloat) {
            self.location = location
            self.hex = hex
            self.alpha = alpha
        }
    }

    private static func gradient(_ stops: [Stop]) -> CGGradient? {
        CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: stops.map { color($0.hex, $0.alpha) } as CFArray,
            locations: stops.map(\.location)
        )
    }

    /// The box of an ellipse round `center`.
    static func ellipse(center: CGPoint, radii: CGSize) -> CGRect {
        CGRect(x: center.x - radii.width, y: center.y - radii.height, width: radii.width * 2, height: radii.height * 2)
    }

    /// A radial gradient stretched to fill `ellipse` (SVG's objectBoundingBox radial on a
    /// non-square box): `stops` from its centre (0) to its rim (1).
    private static func ellipseGradient(_ ctx: CGContext, _ ellipse: CGRect, stops: [Stop], extend: Bool) {
        guard let gradient = gradient(stops), ellipse.width > 0, ellipse.height > 0 else { return }
        ctx.saveGState()
        // Bound it by the ellipse itself (the live Canvas doesn't always stop at the end circle).
        if !extend {
            ctx.addEllipse(in: ellipse)
            ctx.clip()
        }
        ctx.translateBy(x: ellipse.midX, y: ellipse.midY)
        ctx.scaleBy(x: ellipse.width / 2, y: ellipse.height / 2)
        ctx.drawRadialGradient(
            gradient,
            startCenter: .zero,
            startRadius: 0,
            endCenter: .zero,
            endRadius: 1,
            options: extend ? [.drawsAfterEndLocation] : []
        )
        ctx.restoreGState()
    }

    /// An ellipse filled with its own radial glow: `hex` at `alpha` in the middle, clear at the rim.
    private static func ellipseGlow(_ ctx: CGContext, _ rect: CGRect, hex: String, alpha: CGFloat) {
        ellipseGradient(ctx, rect, stops: [Stop(0, hex, alpha), Stop(1, hex, 0)], extend: false)
    }

    /// One line centred on `point.x` with its baseline on `point.y` (SVG text-anchor middle; the
    /// letter spacing after the last glyph counts, as in the browser), into the current UIKit
    /// context (`draw` pushes the card's).
    private static func text(_ string: String, font: UIFont, color: CGColor, kern: CGFloat = 0, at point: CGPoint) {
        let attributed = NSAttributedString(string: string, attributes: [
            .font: font,
            .foregroundColor: UIColor(cgColor: color),
            .kern: kern,
        ])
        let width = attributed.size().width
        attributed.draw(at: CGPoint(x: point.x - width / 2, y: point.y - font.ascender))
    }
}

/// The back of a card on screen (the flip side): the live Canvas drawing.
struct CardBackImage: View {
    let face: CardBackFace

    var body: some View {
        CardBackCanvas(content: face.content)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Back of \(face.name), \(face.grade.name)")
    }
}
