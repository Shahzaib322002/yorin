import CoreGraphics
import UIKit

/// What a card shows, ready to draw.
struct CardFace: Hashable, Sendable {
    var name: String
    var flavor: String
    var seriesLine: String
    var stats: CardStats
    var serial: String
    var season: String
    var grade: CardGrade
    var theme: CardTheme
    var effects: [String]
    var accentHex: String?
    var frameStyle: CardFrameStyle

    init(card: ShioriCard, zone: TimeZone) {
        name = card.cardName
        flavor = card.flavor
        seriesLine = card.seriesLine
        stats = card.stats
        serial = card.serialText
        season = card.seasonText(zone: zone)
        grade = card.grade
        theme = card.theme
        effects = card.effects
        accentHex = card.accentHex
        frameStyle = card.frameStyle
    }
}

/// Draws cards with Core Graphics from the pack, in the spec's layer order: the PNG export
/// (1500 × 2100, the animations at rest and the holo at a fixed 30° tilt) and the live view's
/// static parts.
enum CardRenderer {
    /// The export's tilt: 30° of a 45° full swing, sideways.
    static let exportTilt = CGPoint(x: 30.0 / 45.0, y: 0)
    /// Tiled textures move this far (canvas pixels) at full tilt.
    static let holoTravel: CGFloat = 600
    static let foilTravel: CGFloat = 240

    /// The card at `scale` × the canvas (1 → 1500 × 2100 pixels), drawing only the layers
    /// `include` accepts. Transparent outside the rounded card. `animationFrame`: frame 0 of
    /// an animated card edit, drawn as the whole card (the live view's Reduce Motion still);
    /// exports, uploads and thumbnails leave it out and draw the static edit.
    static func render(
        _ face: CardFace,
        art: CGImage?,
        customFrame: CGImage? = nil,
        animationFrame: CGImage? = nil,
        pack: CardPack,
        scale: CGFloat = 1,
        tilt: CGPoint = exportTilt,
        include: (CardLayer) -> Bool = { _ in true }
    ) -> UIImage {
        let manifest = pack.manifest
        let canvas = manifest.canvas.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let size = CGSize(width: (canvas.width * scale).rounded(), height: (canvas.height * scale).rounded())
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            ctx.scaleBy(x: size.width / canvas.width, y: size.height / canvas.height)
            ctx.interpolationQuality = .high
            let drawer = Drawer(
                ctx: ctx,
                pack: pack,
                face: face,
                art: art,
                customFrame: customFrame,
                animationFrame: animationFrame,
                tilt: tilt
            )
            ctx.addPath(cardPath(manifest))
            ctx.clip()
            let layers = plan(
                face,
                manifest: manifest,
                customFrame: customFrame != nil,
                animation: animationFrame != nil
            )
            for layer in layers where include(layer) {
                drawer.draw(layer)
            }
        }
    }

    /// The layers a card is drawn with (export, live view, thumbnails and the render upload).
    static func plan(_ face: CardFace, manifest: CardManifest, customFrame: Bool, animation: Bool) -> [CardLayer] {
        CardLayerPlan.layers(for: face, manifest: manifest, customFrame: customFrame, animation: animation)
    }

    /// The 1500 × 2100 PNG.
    static func exportPNG(_ face: CardFace, art: CGImage?, customFrame: CGImage? = nil, pack: CardPack) -> Data? {
        render(face, art: art, customFrame: customFrame, pack: pack).pngData()
    }

    /// The card's rounded rect (CardSpec: 2.4 % of the width); art and every overlay clip to it.
    static func cardPath(_ manifest: CardManifest) -> CGPath {
        let size = manifest.canvas.size
        let radius = CardSpec.cornerRadius(width: size.width)
        return CGPath(
            roundedRect: CGRect(origin: .zero, size: size),
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
    }

    static func blendMode(_ blend: CardManifest.Blend) -> CGBlendMode {
        switch blend {
        case .normal: .normal
        case .screen: .screen
        case .multiply: .multiply
        case .overlay: .overlay
        case .softLight: .softLight
        case .add: .plusLighter
        }
    }

    /// Where a tiled texture starts for a tilt: the tile's origin, wrapped into one tile.
    static func tileOrigin(tilt: CGPoint, travel: CGFloat, tile: CGSize) -> CGPoint {
        func wrap(_ value: CGFloat, _ size: CGFloat) -> CGFloat {
            guard size > 0 else { return 0 }
            let rest = value.truncatingRemainder(dividingBy: size)
            return rest > 0 ? rest - size : rest
        }
        return CGPoint(x: wrap(tilt.x * travel, tile.width), y: wrap(tilt.y * travel, tile.height))
    }

    /// An effect's image ready to composite: aura-style effects tinted with the accent.
    static func effectImage(_ id: String, pack: CardPack, accentHex: String?) -> CGImage? {
        guard let effect = pack.manifest.effects[id], let image = pack.image(effect.file) else { return nil }
        guard effect.tintWithAccent == true else { return image }
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: size)
            UIImage(cgImage: image).draw(in: rect)
            context.cgContext.setBlendMode(.sourceIn)
            context.cgContext.setFillColor(CardColor.cgColor(accentHex, fallback: "#FFFFFF"))
            context.cgContext.fill(rect)
        }.cgImage
    }
}

/// Draws one card's layers into a top-left-origin context in canvas units.
private struct Drawer {
    let ctx: CGContext
    let pack: CardPack
    let face: CardFace
    let art: CGImage?
    let customFrame: CGImage?
    let animationFrame: CGImage?
    let tilt: CGPoint

    private var manifest: CardManifest {
        pack.manifest
    }

    private var grade: CardManifest.Grade? {
        manifest.grade(face.grade)
    }

    private var canvasRect: CGRect {
        CGRect(origin: .zero, size: manifest.canvas.size)
    }

    func draw(_ layer: CardLayer) {
        switch layer {
        case .base: image(grade?.base, in: canvasRect)
        case .art: drawArt()
        case .customFrame:
            if let customFrame {
                if CardLayerPlan.isEdit(face, customFrame: true) {
                    drawEditImage(customFrame)
                } else {
                    UIImage(cgImage: customFrame).draw(in: canvasRect)
                }
            }
        case .scrim: drawScrim()
        case let .effect(id): drawEffect(id)
        default: drawDecoration(layer)
        }
    }

    /// The frame and what sits on it.
    private func drawDecoration(_ layer: CardLayer) {
        switch layer {
        case .frame: image(grade?.frame, in: canvasRect)
        case .ornament: image(manifest.theme(face.theme)?.ornament, in: canvasRect)
        case .emblem: image(manifest.theme(face.theme)?.emblem, in: manifest.regions.emblem.cgRect)
        case .badge: image(grade?.badge, in: manifest.regions.badge.cgRect)
        case .text: CardTextDrawer(ctx: ctx, pack: pack, face: face).draw()
        case .animatedFrame: drawAnimationFrame()
        case .wordmark: drawWordmark()
        case .backdrop: drawBackdrop()
        default: break
        }
    }

    /// The name banner's scrim: the grade's ink, clear at the banner's top, `opacity` at its
    /// bottom, clipped to the art window (whose rounded corners it follows).
    private func drawScrim() {
        let scrim = grade?.bannerScrim ?? .standard
        let banner = manifest.regions.banner.cgRect
        let ink = CardColor.cgColor(scrim.color, fallback: "#0F0E17")
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [ink.copy(alpha: 0) ?? ink, ink.copy(alpha: scrim.opacity) ?? ink] as CFArray,
            locations: [0, 1]
        ) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.saveGState()
        ctx.clip(to: banner)
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: banner.midX, y: banner.minY),
            end: CGPoint(x: banner.midX, y: banner.maxY),
            options: []
        )
        ctx.restoreGState()
        maskImage(manifest.masks.art, blend: .destinationIn)
        ctx.endTransparencyLayer()
    }

    private func image(_ path: String?, in rect: CGRect, blend: CGBlendMode = .normal, alpha: CGFloat = 1) {
        guard let image = pack.image(path) else { return }
        UIImage(cgImage: image).draw(in: rect, blendMode: blend, alpha: alpha)
    }

    private func drawArt() {
        guard let art else { return }
        let rect = CardGeometry.artRect(manifest)
        masked(manifest.masks.art) {
            UIImage(cgImage: art).draw(in: CardGeometry.coverFit(
                CGSize(width: art.width, height: art.height),
                into: rect
            ))
        }
    }

    private func drawAnimationFrame() {
        animationFrame.map(drawEditImage)
    }

    /// An AI card (v1.2): the image aspect-fitted and centred in the card (a 5:7 one fills it, a
    /// legacy 2:3 one sits over `drawBackdrop`), clipped only by the card's rounded rect.
    private func drawEditImage(_ image: CGImage) {
        let rect = CardGeometry.editRect(CGSize(width: image.width, height: image.height), canvas: canvasRect.size)
        UIImage(cgImage: image).draw(in: rect)
    }

    /// The AI image this card draws as, for the backdrop: the GIF's frame 0 or the still edit.
    private var editImage: CGImage? {
        if let animationFrame, CardLayerPlan.isAnimated(face, animation: true) {
            return animationFrame
        }
        guard let customFrame, CardLayerPlan.isEdit(face, customFrame: true) else { return nil }
        return customFrame
    }

    /// Behind a non-5:7 AI image: a blurred, darkened copy of it covering the card.
    private func drawBackdrop() {
        guard let image = editImage else { return }
        CardLegacyBackdrop.draw(image, in: canvasRect, ctx: ctx)
    }

    private func drawEffect(_ id: String) {
        guard let effect = manifest.effects[id],
              let image = CardRenderer.effectImage(id, pack: pack, accentHex: face.accentHex) else { return }
        ctx.saveGState()
        ctx.setBlendMode(CardRenderer.blendMode(effect.blend))
        ctx.setAlpha(effect.opacity * CardLayerPlan.editEffectOpacity(
            face,
            effect: id,
            customFrame: customFrame != nil
        ))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        // Over an AI card the passes cover its image only (CardLayerPlan.editEffects).
        let edit = editClip
        if let edit {
            ctx.addPath(edit)
            ctx.clip()
        }
        if effect.tile {
            let travel = id == "foil_noise" ? CardRenderer.foilTravel : CardRenderer.holoTravel
            tile(image, travel: effect.animation == .tilt ? travel : 0)
        } else {
            UIImage(cgImage: image).draw(in: canvasRect)
        }
        if edit == nil {
            applyClip(CardLayerPlan.clip(for: effect.layer))
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// The AI card's rounded rect when this card draws as a still edit, else nil.
    private var editClip: CGPath? {
        guard let customFrame, CardLayerPlan.isEdit(face, customFrame: true) else { return nil }
        let rect = CardGeometry.editRect(
            CGSize(width: customFrame.width, height: customFrame.height),
            canvas: canvasRect.size
        )
        return CGPath(rect: rect, transform: nil)
    }

    private func tile(_ image: CGImage, travel: CGFloat) {
        let size = CGSize(width: image.width, height: image.height)
        let origin = CardRenderer.tileOrigin(tilt: tilt, travel: travel, tile: size)
        let picture = UIImage(cgImage: image)
        var y = origin.y
        while y < canvasRect.height {
            var x = origin.x
            while x < canvasRect.width {
                picture.draw(in: CGRect(origin: CGPoint(x: x, y: y), size: size))
                x += size.width
            }
            y += size.height
        }
    }

    /// Keeps what was drawn in the current transparency layer only inside the clip.
    private func applyClip(_ clip: CardClip) {
        switch clip {
        case .card:
            maskImage(manifest.masks.card, blend: .destinationIn)
        case .art:
            maskImage(manifest.masks.art, blend: .destinationIn)
        case .frameOnly:
            maskImage(manifest.masks.card, blend: .destinationIn)
            maskImage(manifest.masks.art, blend: .destinationOut)
        }
    }

    private func maskImage(_ path: String, blend: CGBlendMode) {
        image(path, in: canvasRect, blend: blend)
    }

    private func masked(_ mask: String, _ draw: () -> Void) {
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        maskImage(mask, blend: .destinationIn)
        ctx.endTransparencyLayer()
    }

    /// The wordmark, multiplied by the grade's tint (alpha from the wordmark).
    private func drawWordmark() {
        guard let grade, let image = pack.image(grade.wordmark) else { return }
        let rect = CardTextLayout.wordmarkRect(
            imageSize: CGSize(width: image.width, height: image.height),
            canvasWidth: canvasRect.width
        )
        let picture = UIImage(cgImage: image)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        picture.draw(in: rect)
        if let tint = grade.wordmarkTint {
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(CardColor.cgColor(tint))
            ctx.fill(rect)
            picture.draw(in: rect, blendMode: .destinationIn, alpha: 1)
        }
        ctx.endTransparencyLayer()
    }
}
