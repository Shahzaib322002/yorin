import SwiftUI

/// The images a card needs to draw: its art, once made its custom frame and, for an animated
/// card edit in the detail view or the reveal, its decoded GIF.
struct CardImages: Equatable {
    var art: CGImage?
    var customFrame: CGImage?
    var animation: CardFrameAnimation?

    static func == (lhs: CardImages, rhs: CardImages) -> Bool {
        lhs.art === rhs.art && lhs.customFrame === rhs.customFrame && lhs.animation === rhs.animation
    }
}

/// A card as it lives on screen: static layers drawn by `CardRenderer`, animated effects and
/// the holo as SwiftUI layers that move with time and with the device's tilt (or a drag).
/// With Reduce Motion (or `animated` off) it is one still image, like the export.
struct CardLiveView: View {
    let face: CardFace
    let images: CardImages
    var animated = true
    var interactive = true
    /// Drag to tilt; off inside the detail pager, where a drag swipes to the next card (the
    /// device's tilt still moves the holo).
    var draggable = true
    /// A dimmed box with a spinner until drawn; off in the carousel, which shows the album
    /// thumbnail underneath and cross-fades to the drawn card.
    var showsLoading = true
    /// Drawn until the card is (the carousel's album thumbnail), inside the tilted layer so no
    /// static copy is left behind the moving card.
    var placeholder: ShioriCard?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var tilt = CardTilt()
    @State private var layers: RenderedLayers?

    private struct RenderedLayers {
        var key: String
        var still: UIImage?
        var below: UIImage?
        var top: UIImage?
    }

    private var pack: CardPack? {
        .bundled
    }

    private var moving: Bool {
        animated && !reduceMotion
    }

    /// The animated card edit's GIF, when there is one to play (or, with Reduce Motion, to show
    /// frame 0 of).
    private var liveAnimation: CardFrameAnimation? {
        guard animated, let animation = images.animation,
              CardLayerPlan.isAnimated(face, animation: true) else { return nil }
        return animation
    }

    var body: some View {
        GeometryReader { proxy in
            let canvas = pack?.manifest.canvas.size ?? CGSize(width: 1500, height: 2100)
            let scale = CardGeometry.scale(canvas: canvas, fitting: proxy.size)
            let size = CGSize(width: canvas.width * scale, height: canvas.height * scale)
            card(scale: scale, size: size)
                .frame(width: size.width, height: size.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: renderKey(scale)) { await render(scale: scale) }
        }
        .aspectRatio(5.0 / 7.0, contentMode: .fit)
        .onAppear {
            if moving, interactive {
                tilt.start()
            }
        }
        .onDisappear { tilt.stop() }
        .onChange(of: moving) { _, now in
            if now, interactive {
                tilt.start()
            } else {
                tilt.stop()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(face.grade.name) card: \(face.name). \(face.seriesLine). \(face.flavor)")
    }

    @ViewBuilder
    private func card(scale: CGFloat, size: CGSize) -> some View {
        let radius = CardSpec.cornerRadius(width: size.width)
        // One fixed card-sized box, flattened, then clipped to the card: nothing the layers draw
        // (blended effects, the shine) can reach past the card's rounded rect.
        ZStack(alignment: .topLeading) {
            if let pack, let layers {
                if moving {
                    TimelineView(.animation) { context in
                        let time = context.date.timeIntervalSinceReferenceDate
                        ZStack(alignment: .topLeading) {
                            // The backdrop (a non-5:7 edit's blurred copy) is in `below`; the GIF over it.
                            layers.below.map { Image(uiImage: $0).resizable() }
                            if let animation = liveAnimation {
                                CardFrameAnimationView(animation: animation, size: size, time: time)
                            }
                            effects(pack, belowFrame: true, scale: scale, time: time)
                            layers.top.map { Image(uiImage: $0).resizable() }
                            effects(pack, belowFrame: false, scale: scale, time: time)
                            CardShineLayer(grade: face.grade, tilt: tilt.current, time: time)
                        }
                        .frame(width: size.width, height: size.height)
                        .compositingGroup()
                    }
                } else if let still = layers.still {
                    ZStack {
                        Image(uiImage: still).resizable()
                        CardShineLayer(grade: face.grade, context: animated ? .detail : .neighbour)
                    }
                    .compositingGroup()
                }
            } else if showsLoading {
                RoundedRectangle(cornerRadius: radius).fill(.black.opacity(0.25)).overlay { ProgressView() }
            } else {
                // The carousel's thumbnail until the card is drawn.
                if let placeholder {
                    CardMiniature(card: placeholder)
                } else {
                    Color.clear
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .rotation3DEffect(.degrees(moving ? Double(tilt.current.x) * 8 : 0), axis: (x: 0, y: 1, z: 0))
        .rotation3DEffect(.degrees(moving ? Double(-tilt.current.y) * 8 : 0), axis: (x: 1, y: 0, z: 0))
        .gesture(dragGesture(size: size), including: interactive && draggable && moving ? .all : .none)
        .animation(.interactiveSpring, value: tilt.drag)
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { tilt.drag = CardTilt.tilt(drag: $0.translation, in: size) }
            .onEnded { _ in tilt.drag = nil }
    }

    /// The effects drawn live: below the frame only the animated ones (the still ones are in
    /// the `below` image); above it all of them.
    private func effects(_ pack: CardPack, belowFrame: Bool, scale: CGFloat, time: Double) -> some View {
        let plan = CardLayerPlan.layers(
            for: face,
            manifest: pack.manifest,
            customFrame: images.customFrame != nil,
            animation: liveAnimation != nil
        )
        let ids: [String] = plan.compactMap { layer in
            guard case let .effect(id) = layer,
                  CardLayerPlan.isBelowFrame(layer, manifest: pack.manifest) == belowFrame,
                  let effect = pack.manifest.effects[id] else { return nil }
            return belowFrame && effect.animation == .none ? nil : id
        }
        let editRect: CGRect? = images.customFrame.flatMap { image in
            CardLayerPlan.isEdit(face, customFrame: true) && liveAnimation == nil
                ? CardGeometry.editRect(
                    CGSize(width: image.width, height: image.height),
                    canvas: pack.manifest.canvas.size
                )
                : nil
        }
        return ForEach(ids, id: \.self) { id in
            CardEffectLayer(
                id: id,
                face: face,
                pack: pack,
                scale: scale,
                time: time,
                tilt: tilt.current,
                editRect: editRect,
                opacityScale: CardLayerPlan.editEffectOpacity(face, effect: id, customFrame: editRect != nil)
            )
        }
    }

    private func renderKey(_ scale: CGFloat) -> String {
        "\(face.hashValue)-\(images.art.map { ObjectIdentifier($0).hashValue } ?? 0)-"
            + "\(images.customFrame.map { ObjectIdentifier($0).hashValue } ?? 0)-\(Int(scale * 1000))-\(moving)-"
            + "\(liveAnimation.map { ObjectIdentifier($0).hashValue } ?? 0)"
    }

    private func render(scale: CGFloat) async {
        guard let pack, scale > 0 else { return }
        let key = renderKey(scale)
        guard layers?.key != key else { return }
        let face = face
        var images = images
        // Only a live card plays (or, with Reduce Motion, shows frame 0 of) an animated edit.
        images.animation = liveAnimation
        let moving = moving
        let pixelScale = scale * displayScale
        var rendered = await Task.detached(priority: .userInitiated) { [images] in
            Self.draw(face, images: images, pack: pack, scale: pixelScale, moving: moving)
        }.value
        rendered.key = key
        if layers == nil, !showsLoading {
            withAnimation(.easeOut(duration: 0.25)) { layers = rendered }
        } else {
            layers = rendered
        }
    }

    /// The still, or the cached parts under and over the live layers.
    private nonisolated static func draw(
        _ face: CardFace,
        images: CardImages,
        pack: CardPack,
        scale pixelScale: CGFloat,
        moving: Bool
    ) -> RenderedLayers {
        let firstFrame = images.animation?.frames.first
        func pass(_ include: (CardLayer) -> Bool) -> UIImage {
            CardRenderer.render(
                face,
                art: images.art,
                customFrame: images.customFrame,
                animationFrame: firstFrame,
                pack: pack,
                scale: pixelScale,
                include: include
            )
        }
        if !moving {
            return RenderedLayers(key: "", still: pass { _ in true })
        }
        let manifest = pack.manifest
        // An animated edit's GIF plays under these, as its own view.
        let below = pass { layer in
            guard layer != .animatedFrame, CardLayerPlan.isBelowFrame(layer, manifest: manifest) else {
                return false
            }
            if case let .effect(id) = layer {
                return manifest.effects[id]?.animation == CardManifest.Animation.none
            }
            return true
        }
        let top = pass { layer in
            if case .effect = layer {
                return false
            }
            return !CardLayerPlan.isBelowFrame(layer, manifest: manifest)
        }
        return RenderedLayers(key: "", below: below, top: top)
    }
}

/// One effect as a SwiftUI layer: its image (tiled for holo/foil), moved by its animation,
/// clipped to its region and blended onto what is below.
private struct CardEffectLayer: View {
    let id: String
    let face: CardFace
    let pack: CardPack
    let scale: CGFloat
    let time: Double
    let tilt: CGPoint
    /// Over a still AI card: its image's rect (canvas pixels), the only place the pass draws.
    var editRect: CGRect?
    /// The factor on the manifest's opacity (Epic's faint holo over an AI card).
    var opacityScale = 1.0

    var body: some View {
        if let effect = pack.manifest.effects[id],
           let image = CardEffectImages.shared.image(id, pack: pack, accent: face.accentHex) {
            let canvas = pack.manifest.canvas.size
            let travel = id == "foil_noise" ? CardRenderer.foilTravel : CardRenderer.holoTravel
            let pose = CardMotion.pose(
                effect.animation,
                opacity: CardShineStyle.packOpacity(effect.opacity * opacityScale, effect: id, grade: face.grade),
                time: time,
                tilt: tilt,
                tileTravel: travel
            )
            content(effect, image: image, pose: pose, canvas: canvas)
                .frame(width: canvas.width * scale, height: canvas.height * scale, alignment: .topLeading)
                .clipped()
                .mask { mask(effect.layer, canvas: canvas) }
                .opacity(pose.opacity)
                .blendMode(Self.blendMode(effect.blend))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func content(
        _ effect: CardManifest.Effect,
        image: CGImage,
        pose: CardEffectPose,
        canvas: CGSize
    ) -> some View {
        if effect.tile {
            let tile = CGSize(width: image.width, height: image.height)
            let origin = CardRenderer.tileOrigin(
                tilt: CGPoint(x: pose.offset.width, y: pose.offset.height),
                travel: 1,
                tile: tile
            )
            Image(decorative: image, scale: 1 / scale)
                .resizable(resizingMode: .tile)
                .frame(width: (canvas.width + tile.width) * scale, height: (canvas.height + tile.height) * scale)
                .offset(x: origin.x * scale, y: origin.y * scale)
        } else {
            ZStack(alignment: .topLeading) {
                still(image, canvas: canvas)
                if let wrap = pose.wrap {
                    still(image, canvas: canvas).offset(y: wrap * scale)
                }
            }
            .offset(x: pose.offset.width * scale, y: pose.offset.height * scale)
            .rotationEffect(.degrees(pose.rotation), anchor: UnitPoint(x: 0.5, y: 925 / canvas.height))
            .scaleEffect(pose.scale)
        }
    }

    private func still(_ image: CGImage, canvas: CGSize) -> some View {
        Image(decorative: image, scale: 1).resizable().frame(width: canvas.width * scale, height: canvas.height * scale)
    }

    @ViewBuilder
    private func mask(_ layer: CardManifest.Layer, canvas: CGSize) -> some View {
        if let editRect {
            let rect = CardGeometry.scaled(editRect, by: scale)
            Rectangle()
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .frame(width: canvas.width * scale, height: canvas.height * scale, alignment: .topLeading)
        } else {
            packMask(layer, canvas: canvas)
        }
    }

    @ViewBuilder
    private func packMask(_ layer: CardManifest.Layer, canvas: CGSize) -> some View {
        let masks = pack.manifest.masks
        let path: String? = switch CardLayerPlan.clip(for: layer) {
        case .card: masks.card
        case .art: masks.art
        case .frameOnly: nil
        }
        if let path, let mask = pack.image(path) {
            Image(decorative: mask, scale: 1).resizable().frame(
                width: canvas.width * scale,
                height: canvas.height * scale
            )
        } else if let mask = CardEffectImages.shared.frameOnlyMask(pack) {
            Image(decorative: mask, scale: 1).resizable().frame(
                width: canvas.width * scale,
                height: canvas.height * scale
            )
        }
    }

    static func blendMode(_ blend: CardManifest.Blend) -> BlendMode {
        switch blend {
        case .normal: .normal
        case .screen: .screen
        case .multiply: .multiply
        case .overlay: .overlay
        case .softLight: .softLight
        case .add: .plusLighter
        }
    }
}

/// Tinted effect images and the frame-only mask, made once per pack.
final class CardEffectImages: @unchecked Sendable {
    static let shared = CardEffectImages()
    private let lock = NSLock()
    private var images: [String: CGImage] = [:]

    func image(_ id: String, pack: CardPack, accent: String?) -> CGImage? {
        let tinted = pack.manifest.effects[id]?.tintWithAccent == true
        let key = tinted ? "\(id)|\(accent ?? "")" : id
        if let cached = lock.withLock({ images[key] }) {
            return cached
        }
        guard let image = CardRenderer.effectImage(id, pack: pack, accentHex: accent) else { return nil }
        lock.withLock { images[key] = image }
        return image
    }

    /// The card minus the art window.
    func frameOnlyMask(_ pack: CardPack) -> CGImage? {
        if let cached = lock.withLock({ images["|frameOnly"] }) {
            return cached
        }
        guard let card = pack.image(pack.manifest.masks.card),
              let art = pack.image(pack.manifest.masks.art) else { return nil }
        let size = CGSize(width: card.width, height: card.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIImage(cgImage: card).draw(in: rect)
            UIImage(cgImage: art).draw(in: rect, blendMode: .destinationOut, alpha: 1)
        }.cgImage
        if let image {
            lock.withLock { images["|frameOnly"] = image }
        }
        return image
    }
}
