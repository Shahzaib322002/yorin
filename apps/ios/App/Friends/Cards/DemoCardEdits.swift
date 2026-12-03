#if DEBUG
    import ImageIO
    import UIKit
    import UniformTypeIdentifiers

    /// Stand-in AI card edits (frame_style "edit", CARD_SPEC §12) for the demo: the whole card
    /// drawn procedurally — a themed gradient, the scene, an ornate border and glow, the grade
    /// gem and the card name (plus the flavor line for M/S) as big lettering — as the AI would;
    /// the app draws nothing over it. The S card comes as a looping GIF only.
    extension DemoCards {
        /// The `card-frames` object for a demo card: its animated or still card edit, else the
        /// border stand-in.
        static func frameImage(path: String) -> Data? {
            let id = path.split(separator: "/").last.map { String($0.dropLast(4)) } ?? ""
            let cards = cards(me: "me", rival: "milo")
            if let card = cards.first(where: { $0.id == id }), card.frameStyle == .edit,
               let index = cards.firstIndex(of: card) {
                return path.hasSuffix(".gif") ? animation(card) : edit(card, art: art(index))
            }
            return customFrame(art: art(0))
        }

        /// The AI draws 2:3 cards; the demo lays them out at 1400 × 2100 and renders them smaller.
        private static let layout = CGSize(width: 1400, height: 2100)

        /// A 12-frame looping 512 × 768 GIF card: a moonlit scene whose halo breathes, twinkling
        /// stars and a pulsing border glow, drawn fresh for every frame.
        static func animation(_ card: ShioriCard) -> Data? {
            let canvas = layout
            let size = CGSize(width: 512, height: 768)
            let accent = UIColor(cgColor: CardColor.cgColor(card.accentHex, fallback: card.grade.rankHex))
            let data = NSMutableData()
            let count = 12
            guard let destination = CGImageDestinationCreateWithData(
                data,
                UTType.gif.identifier as CFString,
                count,
                nil
            ) else { return nil }
            let loop = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
            CGImageDestinationSetProperties(destination, loop as CFDictionary)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            for index in 0 ..< count {
                let phase = Double(index) / Double(count)
                let frame = UIGraphicsImageRenderer(size: size, format: format).image { context in
                    let ctx = context.cgContext
                    ctx.scaleBy(x: size.width / canvas.width, y: size.height / canvas.height)
                    draw(ctx, card: card, accent: accent) { rect in
                        scene(ctx, rect: rect, phase: phase, accent: accent)
                    }
                }
                guard let image = frame.cgImage else { return nil }
                let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]]
                CGImageDestinationAddImage(destination, image, delay as CFDictionary)
            }
            return CGImageDestinationFinalize(destination) ? data as Data : nil
        }

        /// A night sky over hills: a moon with a breathing halo and stars twinkling in turn.
        private static func scene(_ ctx: CGContext, rect: CGRect, phase: Double, accent: UIColor) {
            let pulse = 0.5 + 0.5 * sin(phase * 2 * .pi)
            let moon = CGPoint(x: rect.midX + 260, y: rect.minY + 620)
            for ring in stride(from: 1.0, through: 0.2, by: -0.2) {
                let radius = 170 + 160 * ring * (0.7 + 0.3 * pulse)
                ctx.setFillColor(accent.withAlphaComponent(0.10 * (1.2 - ring)).cgColor)
                ctx.fillEllipse(in: CGRect(
                    x: moon.x - radius,
                    y: moon.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
            }
            ctx.setFillColor(UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: moon.x - 150, y: moon.y - 150, width: 300, height: 300))
            for star in 0 ..< 18 {
                let twinkle = 0.5 + 0.5 * sin((phase + Double(star) / 18) * 2 * .pi)
                let x = rect.minX + rect.width * (Double(star) * 0.618).truncatingRemainder(dividingBy: 1)
                let y = rect.minY + 900 * (Double(star) * 0.382 + 0.05).truncatingRemainder(dividingBy: 1)
                let radius = 4 + 12 * twinkle
                ctx.setFillColor(UIColor(white: 1, alpha: 0.3 + 0.7 * twinkle).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
            let hills = UIBezierPath()
            hills.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            hills.addLine(to: CGPoint(x: rect.minX, y: rect.minY + 1250))
            hills.addCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY + 1150),
                controlPoint1: CGPoint(x: rect.minX + 450, y: rect.minY + 980),
                controlPoint2: CGPoint(x: rect.maxX - 500, y: rect.minY + 1400)
            )
            hills.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            hills.close()
            ctx.setFillColor(UIColor(red: 0.06, green: 0.04, blue: 0.14, alpha: 1).cgColor)
            ctx.addPath(hills.cgPath)
            ctx.fillPath()
            ctx.setStrokeColor(accent.withAlphaComponent(0.4 + 0.5 * pulse).cgColor)
            ctx.setLineWidth(8 + 10 * pulse)
            ctx.stroke(rect.insetBy(dx: 6, dy: 6))
        }

        /// A still 1024 × 1536 card edit (as the image model returns it for R/E).
        static func edit(_ card: ShioriCard, art: Data?) -> Data? {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 1024, height: 1536)
            let accent = UIColor(cgColor: CardColor.cgColor(card.accentHex, fallback: card.grade.rankHex))
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                context.cgContext.scaleBy(x: size.width / layout.width, y: size.height / layout.height)
                draw(context.cgContext, card: card, accent: accent) { window in
                    if let art, let picture = UIImage(data: art) {
                        picture.draw(in: CardGeometry.coverFit(picture.size, into: window))
                    }
                }
            }
            return image.pngData()
        }

        /// The card around a `scene` drawn into the art window: background, glow, ornaments,
        /// lettering and the grade gem.
        private static func draw(
            _ ctx: CGContext,
            card: ShioriCard,
            accent: UIColor,
            scene: (CGRect) -> Void
        ) {
            let rect = CGRect(origin: .zero, size: layout)
            background(ctx, rect: rect, accent: accent)
            let window = rect.insetBy(dx: 36, dy: 36)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: window, cornerWidth: 70, cornerHeight: 70, transform: nil))
            ctx.clip()
            scene(window)
            ctx.restoreGState()
            glow(ctx, rect: rect, accent: accent)
            ornaments(ctx, rect: rect, accent: accent)
            lettering(ctx, card: card, rect: rect, accent: accent)
            gem(ctx, grade: card.grade, center: CGPoint(x: rect.maxX - 150, y: 150), accent: accent)
        }

        /// The grade gem the AI paints in: a faceted hexagon with the grade letter.
        private static func gem(_ ctx: CGContext, grade: CardGrade, center: CGPoint, accent: UIColor) {
            let radius: CGFloat = 70
            let hexagon = UIBezierPath()
            for corner in 0 ..< 6 {
                let angle = CGFloat(corner) * .pi / 3 - .pi / 2
                let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                if corner == 0 {
                    hexagon.move(to: point)
                } else {
                    hexagon.addLine(to: point)
                }
            }
            hexagon.close()
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 30, color: accent.cgColor)
            ctx.setFillColor(accent.cgColor)
            ctx.addPath(hexagon.cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.setStrokeColor(UIColor(red: 1, green: 0.84, blue: 0.45, alpha: 1).cgColor)
            ctx.setLineWidth(8)
            ctx.addPath(hexagon.cgPath)
            ctx.strokePath()
            let letter = NSAttributedString(string: grade.rank, attributes: [
                .font: UIFont.systemFont(ofSize: 80, weight: .black),
                .foregroundColor: UIColor.white,
            ])
            let box = letter.size()
            letter.draw(at: CGPoint(x: center.x - box.width / 2, y: center.y - box.height / 2))
        }

        private static func background(_ ctx: CGContext, rect: CGRect, accent: UIColor) {
            let colors = [
                UIColor(white: 0.05, alpha: 1).cgColor,
                accent.withAlphaComponent(0.9).cgColor,
                UIColor(white: 0.02, alpha: 1).cgColor,
            ]
            if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.5, 1]) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
            }
        }

        /// A soft accent glow over the lower art, where the lettering sits.
        private static func glow(_ ctx: CGContext, rect: CGRect, accent: UIColor) {
            let colors = [
                UIColor.clear.cgColor,
                accent.withAlphaComponent(0.25).cgColor,
                UIColor.black
                    .withAlphaComponent(0.75).cgColor,
            ]
            if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.55, 1]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: rect.height * 0.55),
                    end: CGPoint(x: 0, y: rect.maxY),
                    options: []
                )
            }
        }

        /// A double gold border, diamonds at the edge midpoints and arcs at the corners.
        private static func ornaments(_ ctx: CGContext, rect: CGRect, accent: UIColor) {
            let gold = UIColor(red: 1, green: 0.84, blue: 0.45, alpha: 1)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 24, color: accent.cgColor)
            ctx.setStrokeColor(gold.cgColor)
            for (inset, width) in [(CGFloat(40), CGFloat(10)), (70, 4)] {
                ctx.setLineWidth(width)
                ctx.addPath(CGPath(
                    roundedRect: rect.insetBy(dx: inset, dy: inset),
                    cornerWidth: 80 - inset / 2,
                    cornerHeight: 80 - inset / 2,
                    transform: nil
                ))
                ctx.strokePath()
            }
            ctx.setFillColor(gold.cgColor)
            let mids = [
                CGPoint(x: rect.midX, y: 40), CGPoint(x: rect.midX, y: rect.maxY - 40),
                CGPoint(x: 40, y: rect.midY), CGPoint(x: rect.maxX - 40, y: rect.midY),
            ]
            for mid in mids {
                let diamond = UIBezierPath()
                diamond.move(to: CGPoint(x: mid.x, y: mid.y - 34))
                diamond.addLine(to: CGPoint(x: mid.x + 34, y: mid.y))
                diamond.addLine(to: CGPoint(x: mid.x, y: mid.y + 34))
                diamond.addLine(to: CGPoint(x: mid.x - 34, y: mid.y))
                diamond.close()
                ctx.addPath(diamond.cgPath)
            }
            ctx.fillPath()
            ctx.setLineWidth(6)
            for corner in [
                CGPoint(x: 0, y: 0),
                CGPoint(x: rect.maxX, y: 0),
                CGPoint(x: 0, y: rect.maxY),
                CGPoint(x: rect.maxX, y: rect.maxY),
            ] {
                for radius in [CGFloat(140), 190] {
                    ctx.addEllipse(in: CGRect(
                        x: corner.x - radius,
                        y: corner.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    ))
                }
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        /// The name as big glowing serif lettering; M/S also get the flavor in italics.
        private static func lettering(_ ctx: CGContext, card: ShioriCard, rect: CGRect, accent: UIColor) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let shadow = NSShadow()
            shadow.shadowColor = accent
            shadow.shadowBlurRadius = 30
            let serif = UIFont.systemFont(ofSize: 132, weight: .black).fontDescriptor.withDesign(.serif)
            let nameFont = serif.map { UIFont(descriptor: $0, size: 132) } ?? .systemFont(ofSize: 132, weight: .black)
            let name = NSAttributedString(string: card.cardName.uppercased(), attributes: [
                .font: nameFont,
                .foregroundColor: UIColor(red: 1, green: 0.93, blue: 0.75, alpha: 1),
                .strokeColor: UIColor(red: 0.45, green: 0.25, blue: 0.05, alpha: 1),
                .strokeWidth: -2.5,
                .shadow: shadow,
                .paragraphStyle: paragraph,
                .kern: 4,
            ])
            let flavors = card.grade >= .mythic
            let nameBox = CGRect(x: 120, y: rect.maxY - (flavors ? 600 : 470), width: rect.width - 240, height: 330)
            name.draw(with: nameBox, options: [.usesLineFragmentOrigin], context: nil)
            guard flavors else { return }
            let italic = UIFont.italicSystemFont(ofSize: 50)
            NSAttributedString(string: "“\(card.flavor)”", attributes: [
                .font: italic,
                .foregroundColor: UIColor(white: 1, alpha: 0.9),
                .shadow: shadow,
                .paragraphStyle: paragraph,
            ]).draw(
                with: CGRect(x: 160, y: rect.maxY - 280, width: rect.width - 320, height: 150),
                options: [.usesLineFragmentOrigin],
                context: nil
            )
        }
    }
#endif
