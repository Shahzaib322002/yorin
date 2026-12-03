import SceneKit
import SwiftUI

/// What the 3D viewer opens on: a card, its loaded images and the face it showed.
struct CardViewerItem: Identifiable {
    let card: ShioriCard
    let images: CardImages
    let side: CardSide
    /// A pose held from the start (DEBUG screenshots).
    var pose: CardSpin?

    var id: String {
        card.id
    }
}

/// The card full screen as a 3D object: drag to turn it (it coasts on and settles back upright),
/// double-tap or Flip to turn it over, pinch to zoom, tilt the phone for a little parallax.
/// Over a dark backdrop tinted with the rank's colour; Close, or pull down beside the card, to go.
struct CardViewer3D: View {
    let item: CardViewerItem
    /// The face showing when it closed, so the carousel can match it.
    let onClose: (CardSide) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var controller: CardViewerController
    @State private var textures: Textures?
    @State private var pull: CGFloat = 0
    @State private var notice: ExportNotice?

    private struct Textures {
        var front: UIImage
        var back: UIImage
    }

    init(item: CardViewerItem, onClose: @escaping (CardSide) -> Void) {
        self.item = item
        self.onClose = onClose
        _controller = State(initialValue: CardViewerController(side: item.side, pose: item.pose))
    }

    private var grade: CardGrade {
        item.card.grade
    }

    private var accessibilityLabel: String {
        let side = controller.facing == .front ? "front" : "back"
        return "\(item.card.cardName), \(grade.name), showing the \(side)"
    }

    private var rankColor: Color {
        Color(cgColor: CardColor.cgColor(grade.rankHex))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let textures {
                    CardSceneView(controller: controller, front: textures.front, back: textures.back, grade: grade)
                        .ignoresSafeArea()
                        .accessibilityElement()
                        .accessibilityLabel(accessibilityLabel)
                        .accessibilityHint("Use the actions to flip the card over or close the viewer.")
                        .accessibilityAction(named: "Flip") { controller.flip() }
                        .accessibilityAction(named: "Close") { close() }
                } else {
                    ProgressView().tint(.white)
                }
                chrome
            }
            .task { await render(width: textureWidth(proxy.size)) }
        }
        .background { backdrop.ignoresSafeArea() }
        .offset(y: pull)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .exportNotice($notice)
        .onAppear {
            controller.onDismissDrag = { pull = $0 }
            controller.onDismissEnd = { distance, velocity in
                if distance > 140 || velocity > 900 {
                    close()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { pull = 0 }
                }
            }
            controller.setReduceMotion(reduceMotion)
        }
        .onChange(of: reduceMotion) { _, now in controller.setReduceMotion(now) }
        .onDisappear { controller.tearDown() }
    }

    /// Black with the rank's colour glowing behind the card, fading as the viewer is pulled away.
    private var backdrop: some View {
        let fade = 1 - min(pull / 400, 0.6)
        return ZStack {
            Color.black
            RadialGradient(
                colors: [rankColor.opacity(0.42), rankColor.opacity(0.12), .clear],
                center: UnitPoint(x: 0.5, y: 0.45),
                startRadius: 10,
                endRadius: 520
            )
        }
        .opacity(fade)
    }

    private var chrome: some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.card.cardName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(grade.name) · \(item.card.serialText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(rankColor)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            Spacer()
            HStack(spacing: 10) {
                Button { controller.flip() } label: {
                    Label("Flip", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                }
                Button { saveImage() } label: {
                    Label("Save image", systemImage: "arrow.down.to.line")
                }
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .font(.subheadline.weight(.semibold))
            .disabled(textures == nil)
            Text("Drag to turn · double-tap to flip · pinch to zoom")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.top, 4)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.white)
    }

    private func close() {
        onClose(controller.facing)
        dismiss()
    }

    private func textureWidth(_ size: CGSize) -> CGFloat {
        CardViewerLayout.textureWidth(
            cardPoints: CardViewerLayout.cardPoints(in: size),
            displayScale: displayScale,
            maxZoom: CardZoom.range.upperBound
        )
    }

    /// Draws both faces off the main actor, flattened onto the edge's colour (no transparency to
    /// sort, and the corners' last pixels match the edge).
    private func render(width: CGFloat) async {
        guard textures == nil, let pack = CardPack.bundled else { return }
        let face = CardFace(card: item.card, zone: CardStore.shared.zone)
        let backFace = CardBackFace(card: item.card)
        let images = item.images
        let fill = CardColor.cgColor(grade.rankHex)
        let scale = width / CardSpec.width
        let drawn = await Task.detached(priority: .userInitiated) {
            let front = CardRenderer.render(
                face,
                art: images.art,
                customFrame: images.customFrame,
                pack: pack,
                scale: scale
            )
            let back = CardBackRenderer.render(backFace, scale: scale)
            return (Self.opaque(front, fill: fill), Self.opaque(back, fill: fill))
        }.value
        textures = Textures(front: drawn.0, back: drawn.1)
    }

    private nonisolated static func opaque(_ image: UIImage, fill: CGColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            context.cgContext.setFillColor(fill)
            context.fill(CGRect(origin: .zero, size: image.size))
            image.draw(at: .zero)
        }
    }

    private func saveImage() {
        let background = UIColor(white: 0.04, alpha: 1)
        guard let image = controller.snapshot(background: background) else { return }
        Task {
            do {
                try await ImageExport.saveToPhotos(image)
                notice = .saved
            } catch {
                notice = .failed(error.localizedDescription)
            }
        }
    }
}

/// The `SCNView`, made and torn down by the controller.
private struct CardSceneView: UIViewRepresentable {
    let controller: CardViewerController
    let front: UIImage
    let back: UIImage
    let grade: CardGrade

    func makeCoordinator() -> CardViewerController {
        controller
    }

    func makeUIView(context _: Context) -> SCNView {
        let view = controller.makeView(front: front, back: back, grade: grade)
        controller.start()
        return view
    }

    func updateUIView(_: SCNView, context _: Context) {}

    static func dismantleUIView(_: SCNView, coordinator: CardViewerController) {
        coordinator.tearDown()
    }
}
