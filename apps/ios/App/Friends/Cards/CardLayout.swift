import CoreGraphics
import Foundation

/// One step of drawing a card, bottom to top (CARD_SPEC §5).
enum CardLayer: Equatable, Sendable {
    case base
    case art
    /// An AI-made frame with the art in it, replacing base…ornament (CARD_SPEC §12).
    case customFrame
    /// The name banner's gradient scrim, under the text.
    case scrim
    case effect(String)
    case frame
    case ornament
    case emblem
    case badge
    case text
    case wordmark
    /// An animated card edit's GIF frame: the whole card (played live by the view, frame 0 for a
    /// Reduce Motion still).
    case animatedFrame
    /// Behind an AI card that isn't 5:7 (legacy 2:3): a blurred, darkened copy filling the card.
    case backdrop
}

/// Where an effect may draw.
enum CardClip: Equatable, Sendable {
    /// The rounded card.
    case card
    /// The art window (the whole card for full-art grades).
    case art
    /// The card minus the art window.
    case frameOnly
}

/// The order layers are drawn in. Effects keep the card's list order inside their group:
/// `under` after the art, `art` after those, then the frame and its decorations and text,
/// then `over` and finally `frame` effects (the foil and frost passes sit on top).
enum CardLayerPlan {
    /// `theme`: the card's theme; when given, the ornament layer is left out if that theme (or the
    /// neutral fallback) has no ornament.
    static func layers(
        effects: [String],
        manifest: CardManifest,
        customFrame: Bool = false,
        theme: CardTheme? = nil
    ) -> [CardLayer] {
        let known = effects.filter { manifest.effects[$0] != nil }
        func group(_ layer: CardManifest.Layer) -> [CardLayer] {
            known.filter { manifest.effects[$0]?.layer == layer }.map(CardLayer.effect)
        }
        if customFrame {
            return [.customFrame, .emblem, .badge, .scrim, .text, .wordmark] + group(.over) + group(.frame)
        }
        let drawsOrnament = theme.map { hasOrnament(manifest.theme($0)) } ?? true
        let ornament: [CardLayer] = drawsOrnament ? [.ornament] : []
        return [.base, .art] + group(.under) + group(.art)
            + [.frame] + ornament + [.emblem, .badge, .scrim, .text, .wordmark]
            + group(.over) + group(.frame)
    }

    /// Whether a card draws as an AI card edit: style edit and its image in hand (while it is
    /// pending, or didn't download, the card is drawn with the pack frame).
    static func isEdit(_ face: CardFace, customFrame: Bool) -> Bool {
        customFrame && face.frameStyle == .edit
    }

    /// Whether a card draws as an animated card edit: style edit and its GIF decoded (missing or
    /// undecodable falls back to the static edit).
    static func isAnimated(_ face: CardFace, animation: Bool) -> Bool {
        animation && face.frameStyle == .edit
    }

    /// The plan for a card: an animated or static AI card edit, a custom border or the pack frame.
    /// No card number on the front: it is printed on the back only (`CardBackContent`).
    /// `animation`: a GIF frame is at hand (only the live view passes one; exports stay static).
    static func layers(
        for face: CardFace,
        manifest: CardManifest,
        customFrame: Bool,
        animation: Bool = false
    ) -> [CardLayer] {
        if isAnimated(face, animation: animation) {
            return [.backdrop, .animatedFrame]
        }
        if isEdit(face, customFrame: customFrame) {
            return [.backdrop, .customFrame]
                + editEffects(face).filter { manifest.effects[$0] != nil }.map(CardLayer.effect)
        }
        return layers(effects: face.effects, manifest: manifest, customFrame: customFrame, theme: face.theme)
    }

    /// The app's effects over a still AI card (clipped to the AI image), richer per grade (§12):
    /// Common, Uncommon and Rare none; Epic a faint holo only (`editEffectOpacity`); Legendary the
    /// holo and foil; Mythic and Secret also their own picked effects (sparkles, star dust, light
    /// rays…, as the server chose them for the card), then the holo and foil.
    static func editEffects(_ face: CardFace) -> [String] {
        let holo = ["holo_rainbow", "foil_noise"]
        switch face.grade {
        case .common, .uncommon, .rare: return []
        case .epic: return ["holo_rainbow"]
        case .legendary: return holo
        case .mythic, .secret: return face.effects.filter { !holo.contains($0) } + holo
        }
    }

    /// Epic's holo over an AI card draws at 40 % of the manifest's opacity.
    static let epicHoloOpacity = 0.4

    /// The factor on an effect's manifest opacity (live view, exports and renders alike): 0.4 for
    /// Epic's holo over an AI card, else 1.
    static func editEffectOpacity(_ face: CardFace, effect id: String, customFrame: Bool) -> Double {
        guard isEdit(face, customFrame: customFrame), face.grade == .epic, id == "holo_rainbow" else { return 1 }
        return epicHoloOpacity
    }

    static func hasOrnament(_ theme: CardManifest.Theme?) -> Bool {
        !(theme?.ornament ?? "").isEmpty
    }

    /// Below the frame: drawn under the frame in the live view.
    static func isBelowFrame(_ layer: CardLayer, manifest: CardManifest) -> Bool {
        switch layer {
        case .base, .art, .customFrame, .animatedFrame, .backdrop: true
        case let .effect(id): [.under, .art].contains(manifest.effects[id]?.layer)
        default: false
        }
    }

    static func clip(for layer: CardManifest.Layer) -> CardClip {
        switch layer {
        case .under, .over: .card
        case .art: .art
        case .frame: .frameOnly
        }
    }
}

/// Card geometry in master-canvas pixels and its scaling.
enum CardGeometry {
    /// `rect` scaled from the master canvas to a card `scale` times its size.
    static func scaled(_ rect: CGRect, by scale: CGFloat) -> CGRect {
        CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    }

    /// The scale that fits the canvas into `size` (uniform, the smaller side wins).
    static func scale(canvas: CGSize, fitting size: CGSize) -> CGFloat {
        guard canvas.width > 0, canvas.height > 0 else { return 1 }
        return min(size.width / canvas.width, size.height / canvas.height)
    }

    /// Where an AI card image goes (v1.2): aspect-fit and centred in the 5:7 card, never stretched
    /// (a legacy 1024 × 1536 image → 1400 × 2100, over its blurred backdrop; a 5:7 one fills it).
    static func editRect(_ image: CGSize, canvas: CGSize) -> CGRect {
        CardSpec.fitRect(image, in: canvas)
    }

    /// Where to draw an image so it covers `rect`, centred, keeping its aspect ratio.
    static func coverFit(_ image: CGSize, into rect: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0 else { return rect }
        let scale = max(rect.width / image.width, rect.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// The art window.
    static func artRect(_ manifest: CardManifest) -> CGRect {
        manifest.regions.art.cgRect
    }
}

/// The name banner's text in master-canvas pixels (CARD_SPEC §6; shared with Android,
/// tools/cards/ANDROID_CARDS.md). Positions are baselines.
enum CardTextLayout {
    /// Text runs from 56 px inside the banner's left edge to 56 px inside its right edge.
    static let left: CGFloat = 92
    static let right: CGFloat = 1408
    /// The card name: one line, bold, shrinks from 64 to 44 to fit. v1.2 moved the name and series
    /// up so neither reaches the card number's exclusion zone (CardSpec.cardIdExclusion, y ≥ 1932).
    static let nameBaseline: CGFloat = 1856
    static let nameSize: CGFloat = 64
    static let nameMinSize: CGFloat = 44
    /// "Series · Ch. 41".
    static let seriesBaseline: CGFloat = 1912
    static let seriesSize: CGFloat = 34
    /// Footer row: wordmark centre, season right (the card number is on the back only).
    static let footerBaseline: CGFloat = 2035
    static let footerSize: CGFloat = 24
    static let wordmarkHeight: CGFloat = 28
    /// The wordmark's centre sits on the footer text's middle (baseline minus ~0.35 em).
    static let wordmarkCenterY: CGFloat = 2027
    /// The wordmark's rect, centred on the canvas at `wordmarkHeight`.
    static func wordmarkRect(imageSize: CGSize, canvasWidth: CGFloat) -> CGRect {
        guard imageSize.height > 0 else { return .zero }
        let width = imageSize.width * wordmarkHeight / imageSize.height
        return CGRect(
            x: canvasWidth / 2 - width / 2,
            y: wordmarkCenterY - wordmarkHeight / 2,
            width: width,
            height: wordmarkHeight
        )
    }

    /// The largest size from `start` down to `minimum` (in steps of 2) at which `width(size)`
    /// fits `available`; `minimum` when nothing does (the text is then truncated).
    static func fittingSize(
        start: CGFloat,
        minimum: CGFloat,
        available: CGFloat,
        width: (CGFloat) -> CGFloat
    ) -> CGFloat {
        var size = start
        while size > minimum, width(size) > available {
            size -= 2
        }
        return max(size, minimum)
    }
}

/// The crop sheet's maths: a fixed frame in the art window's shape (1428:2028) over the
/// capture, panned and zoomed.
enum CardCrop {
    static let aspect: CGFloat = 1428.0 / 2028.0

    /// The largest frame of that shape inside `bounds`, centred.
    static func frame(in bounds: CGSize, inset: CGFloat = 24) -> CGRect {
        let width = max(bounds.width - 2 * inset, 1)
        let height = max(bounds.height - 2 * inset, 1)
        let size = width / height > aspect
            ? CGSize(width: height * aspect, height: height)
            : CGSize(width: width, height: width / aspect)
        return CGRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// The image's scale (points per pixel) at zoom 1: the image just covers the frame.
    static func baseScale(image: CGSize, frame: CGSize) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return 1 }
        return max(frame.width / image.width, frame.height / image.height)
    }

    /// The largest zoom: six times aspect-fill.
    static let maxZoom: CGFloat = 6

    /// The least share of the frame the panel keeps on each axis when zoomed out (pull-card drops
    /// an `art_fill` leaving under 10 % of panel). At zoom z the panel spans z of the frame on
    /// its tighter axis, so this is also a floor on the zoom (only extreme strips reach it).
    static let minPanel: CGFloat = 0.12

    /// The smallest zoom: the whole image inside the frame (aspect-fit), ≤ 1.
    static func minZoom(image: CGSize, frame: CGSize) -> CGFloat {
        guard image.width > 0, image.height > 0, frame.width > 0, frame.height > 0 else { return 1 }
        let fit = min(frame.width / image.width, frame.height / image.height)
        return min(max(fit / baseScale(image: image, frame: frame), minPanel), 1)
    }

    /// `zoom` kept between aspect-fit and `maxZoom`.
    static func clampedZoom(_ zoom: CGFloat, image: CGSize, frame: CGSize) -> CGFloat {
        min(max(zoom, minZoom(image: image, frame: frame)), maxZoom)
    }

    /// `offset` (the image centre's shift from the frame centre, in points) kept so that, per
    /// axis, an image larger than the frame still covers it and a smaller one stays inside it
    /// with no bar over half the frame (pull-card's `art_fill` limit).
    static func clamped(offset: CGSize, image: CGSize, frame: CGSize, zoom: CGFloat) -> CGSize {
        let scale = baseScale(image: image, frame: frame) * clampedZoom(zoom, image: image, frame: frame)
        func slack(_ shown: CGFloat, _ frame: CGFloat) -> CGFloat {
            shown >= frame ? (shown - frame) / 2 : min((frame - shown) / 2, shown / 2)
        }
        let slackX = slack(image.width * scale, frame.width)
        let slackY = slack(image.height * scale, frame.height)
        return CGSize(
            width: min(max(offset.width, -slackX), slackX),
            height: min(max(offset.height, -slackY), slackY)
        )
    }

    /// The frame in the image's pixels; it reaches past the image where the image doesn't
    /// cover the frame (zoomed out past aspect-fill).
    static func frameRect(image: CGSize, frame: CGSize, zoom: CGFloat, offset: CGSize) -> CGRect {
        let zoom = clampedZoom(zoom, image: image, frame: frame)
        let offset = clamped(offset: offset, image: image, frame: frame, zoom: zoom)
        let scale = baseScale(image: image, frame: frame) * zoom
        let width = frame.width / scale
        let height = frame.height / scale
        let centerX = image.width / 2 - offset.width / scale
        let centerY = image.height / 2 - offset.height / scale
        return CGRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
    }

    /// The part of the image (in its pixels) inside the frame.
    static func cropRect(image: CGSize, frame: CGSize, zoom: CGFloat, offset: CGSize) -> CGRect {
        frameRect(image: image, frame: frame, zoom: zoom, offset: offset)
            .intersection(CGRect(origin: .zero, size: image))
    }

    /// The upload's size: the crop's pixels, at most 1428 × 2028.
    static func outputSize(for crop: CGSize) -> CGSize {
        let limit = CardRules.artPixels
        let scale = min(1, limit.width / max(crop.width, 1), limit.height / max(crop.height, 1))
        return CGSize(width: (crop.width * scale).rounded(), height: (crop.height * scale).rounded())
    }
}
