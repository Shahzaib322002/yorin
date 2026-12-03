import UIKit

/// The name banner's text (CARD_SPEC §6) at the baselines in `CardTextLayout`, in canvas
/// units. Flavor and stats are not on the front (they're on the back and in the details).
struct CardTextDrawer {
    let ctx: CGContext
    let pack: CardPack
    let face: CardFace

    private var colors: CardManifest.TextColors {
        pack.manifest.grade(face.grade)?.text
            ?? CardManifest.TextColors(name: "#FFFFFF", body: "#E7E5E4", muted: "#A8A29E")
    }

    func draw() {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        drawName()
        drawLine(
            face.seriesLine,
            size: CardTextLayout.seriesSize,
            weight: .semibold,
            baseline: CardTextLayout.seriesBaseline
        )
        drawFooter()
    }

    // MARK: Fonts

    /// The pack's display face, else the system's bold serif.
    static func nameFont(_ pack: CardPack, size: CGFloat) -> UIFont {
        if let name = pack.nameFont, let font = UIFont(name: name, size: size) {
            return font
        }
        let system = UIFont.systemFont(ofSize: size, weight: .bold)
        return system.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? system
    }

    static func attributes(
        _ font: UIFont,
        _ hex: String,
        alignment: NSTextAlignment = .left,
        kern: CGFloat = 0
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = alignment
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.35)
        shadow.shadowOffset = CGSize(width: 0, height: 3)
        shadow.shadowBlurRadius = 6
        return [
            .font: font,
            .foregroundColor: UIColor(cgColor: CardColor.cgColor(hex)),
            .paragraphStyle: paragraph,
            .shadow: shadow,
            .kern: kern,
        ]
    }

    /// One line whose baseline sits at `baseline`, between the banner's insets.
    private func draw(
        _ text: String,
        font: UIFont,
        color: String,
        baseline: CGFloat,
        alignment: NSTextAlignment = .left,
        kern: CGFloat = 0,
        from left: CGFloat = CardTextLayout.left,
        to right: CGFloat = CardTextLayout.right
    ) {
        let rect = CGRect(x: left, y: baseline - font.ascender, width: right - left, height: font.lineHeight)
        (text as NSString).draw(
            in: rect,
            withAttributes: Self.attributes(font, color, alignment: alignment, kern: kern)
        )
    }

    // MARK: Blocks

    private func drawName() {
        let text = String(face.name.prefix(CardRules.nameLimit))
        let size = CardTextLayout.fittingSize(
            start: CardTextLayout.nameSize,
            minimum: CardTextLayout.nameMinSize,
            available: CardTextLayout.right - CardTextLayout.left
        ) { size in
            (text as NSString).size(withAttributes: [.font: Self.nameFont(pack, size: size)]).width
        }
        draw(text, font: Self.nameFont(pack, size: size), color: colors.name, baseline: CardTextLayout.nameBaseline)
    }

    private func drawLine(_ text: String, size: CGFloat, weight: UIFont.Weight, baseline: CGFloat) {
        draw(text, font: .systemFont(ofSize: size, weight: weight), color: colors.muted, baseline: baseline)
    }

    /// "S1·2026" right (the wordmark is drawn centre; the card number is on the back only).
    private func drawFooter() {
        let font = UIFont.monospacedDigitSystemFont(ofSize: CardTextLayout.footerSize, weight: .semibold)
        let third = (CardTextLayout.right - CardTextLayout.left) / 3
        draw(
            face.season,
            font: font,
            color: colors.muted,
            baseline: CardTextLayout.footerBaseline,
            alignment: .right,
            kern: 1,
            from: CardTextLayout.right - third
        )
    }
}
