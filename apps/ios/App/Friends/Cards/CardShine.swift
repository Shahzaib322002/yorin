import SwiftUI

/// A light touch of in-app shine over a card, a little stronger per grade (CARD_SPEC §4
/// "Animated in app"): a soft glare that follows the tilt on every grade from Uncommon, a faint
/// foil tint from Epic and a few small glints from Legendary. The pack's own holo and foil do
/// the heavy lifting; this only makes the light move. The art stays readable on every grade.
/// Gradients and a small Canvas only, clipped to the card's rounded rect by the layer itself.
struct CardShineStyle: Equatable {
    /// The glare band: its peak opacity, its half width (fraction of the diagonal) and colour.
    var glare: Double = 0
    var glareWidth: CGFloat = 0.22
    var glareColor = Color.white
    /// The foil tint's colours (repeated across the card) and opacity; empty for none.
    var foil: [Color] = []
    var foilOpacity: Double = 0
    /// Small four-point glints twinkling at fixed spots.
    var glints = 0
    var glintColor = Color.white

    /// Where the light shows: the detail view at full strength, peeking neighbours a little
    /// lower, album thumbnails lower still.
    enum Context {
        case detail, neighbour, thumbnail

        var intensity: Double {
            switch self {
            case .detail: 1
            case .neighbour: 0.8
            case .thumbnail: 0.7
            }
        }
    }

    /// The glare never goes brighter than this, so faces under it stay readable.
    static let maxGlare = 0.3

    static let gold: [Color] = [Color(hex: 0xFBBF24), Color(hex: 0xFFF3C4), Color(hex: 0xF59E0B)]
    static let violet: [Color] = [Color(hex: 0xC026D3), Color(hex: 0x818CF8), Color(hex: 0xE879F9)]
    static let aurora: [Color] = [Color(hex: 0x22D3EE), Color(hex: 0x8B5CF6), Color(hex: 0xF472B6)]
    static let prism: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple]

    static func style(_ grade: CardGrade) -> CardShineStyle {
        switch grade {
        case .common:
            CardShineStyle()
        case .uncommon:
            CardShineStyle(glare: 0.12, glareWidth: 0.3)
        case .rare:
            CardShineStyle(glare: 0.2, glareColor: Color(hex: 0xE6F0FF))
        case .epic:
            CardShineStyle(glare: 0.22, foil: violet, foilOpacity: 0.1)
        case .legendary:
            CardShineStyle(
                glare: 0.25, glareColor: Color(hex: 0xFFF3D6), foil: gold, foilOpacity: 0.12,
                glints: 3, glintColor: Color(hex: 0xFFF1B8)
            )
        case .mythic:
            CardShineStyle(glare: 0.26, foil: aurora, foilOpacity: 0.12, glints: 4, glintColor: Color(hex: 0xCFFAFE))
        case .secret:
            CardShineStyle(glare: 0.28, foil: prism, foilOpacity: 0.12, glints: 5)
        }
    }

    /// The pack's own shine effects drawn live (holo, foil, sparkles, star dust): a little
    /// stronger on screen than in prints, ×1.25 for Rare and Epic, ×1.3 for Legendary and up.
    static func packOpacity(_ opacity: Double, effect id: String, grade: CardGrade) -> Double {
        guard ["holo_rainbow", "foil_noise", "sparkle_burst", "star_dust"].contains(id) else { return opacity }
        let boost = switch grade {
        case .common, .uncommon: 1.0
        case .rare, .epic: 1.25
        case .legendary, .mythic, .secret: 1.3
        }
        return min(opacity * boost, max(opacity, 0.85))
    }

    /// The glare band's centre along the card's diagonal (0 top-leading … 1 bottom-trailing):
    /// follows the tilt, with a slow drift so it still breathes when the phone is still.
    static func glarePosition(tilt: CGPoint, time: Double?) -> CGFloat {
        let drift = time.map { 0.06 * sin($0 / 2.6) } ?? 0
        return 0.5 + 0.42 * (tilt.x + tilt.y) / 2 + drift
    }

    /// The band's gradient stops, clamped inside 0…1 and in order.
    static func bandStops(center: CGFloat, width: CGFloat, color: Color, peak: Double) -> [Gradient.Stop] {
        let lower = min(max(center - width, 0), 1)
        let mid = min(max(center, lower), 1)
        let upper = min(max(center + width, mid), 1)
        return [
            .init(color: color.opacity(0), location: lower),
            .init(color: color.opacity(peak * 0.45), location: min(max(center - width * 0.35, lower), mid)),
            .init(color: color.opacity(peak), location: mid),
            .init(color: color.opacity(peak * 0.45), location: min(max(center + width * 0.35, mid), upper)),
            .init(color: color.opacity(0), location: upper),
        ]
    }

    /// Where glint `index` sits, as fractions of the card, well inside its edges (and its corner
    /// radius) so a glint at full size never reaches past them.
    static func glintSpot(_ index: Int) -> CGPoint {
        let seed = Double(index) + 7
        return CGPoint(x: 0.15 + 0.7 * CardMotion.noise(seed), y: 0.12 + 0.76 * CardMotion.noise(seed + 0.37))
    }

    /// A glint's largest radius, as a fraction of the card's width.
    static let glintRadius: CGFloat = 0.03
}

/// The shine over a card. `time` nil draws the still version (Reduce Motion, thumbnails, peeking
/// neighbours). Clips itself to the card's rounded rect, so nothing draws past the card.
struct CardShineLayer: View {
    let grade: CardGrade
    var tilt: CGPoint = .zero
    var time: Double?
    var context: CardShineStyle.Context = .detail

    var body: some View {
        let style = CardShineStyle.style(grade)
        let strength = context.intensity
        GeometryReader { proxy in
            ZStack {
                if !style.foil.isEmpty {
                    foil(style, strength: strength)
                }
                if style.glare > 0 {
                    glare(style, strength: strength)
                }
                if style.glints > 0 {
                    CardGlints(style: style, time: time, strength: strength)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(
                cornerRadius: CardSpec.cornerRadius(width: proxy.size.width),
                style: .continuous
            ))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The foil tint: the colours repeated along the diagonal, shifted by the tilt, overlaid.
    private func foil(_ style: CardShineStyle, strength: Double) -> some View {
        let shift = (tilt.x - tilt.y) * 0.5 + (time.map { 0.08 * sin($0 / 3.4) } ?? 0)
        let colors = style.foil + style.foil + style.foil
        return LinearGradient(
            colors: colors,
            startPoint: UnitPoint(x: -1 + shift, y: -1 + shift),
            endPoint: UnitPoint(x: 2 + shift, y: 2 + shift)
        )
        .opacity(style.foilOpacity * strength)
        .blendMode(.overlay)
    }

    /// The glare: a soft band across the diagonal that slides with the tilt.
    private func glare(_ style: CardShineStyle, strength: Double) -> some View {
        LinearGradient(
            stops: CardShineStyle.bandStops(
                center: CardShineStyle.glarePosition(tilt: tilt, time: time),
                width: style.glareWidth,
                color: style.glareColor,
                peak: min(style.glare * strength, CardShineStyle.maxGlare)
            ),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .blendMode(.screen)
    }
}

/// A few small four-point glints that twinkle in and out at fixed spots.
private struct CardGlints: View {
    let style: CardShineStyle
    let time: Double?
    let strength: Double

    var body: some View {
        Canvas { context, size in
            for index in 0 ..< style.glints {
                let spot = CardShineStyle.glintSpot(index)
                let seed = Double(index) + 7
                let period = 1.8 + 1.6 * CardMotion.noise(seed + 3)
                let wave = time.map { max(0, sin(2 * .pi * ($0 / period + CardMotion.noise(seed + 5)))) }
                    ?? (index == 0 ? 0.8 : 0)
                guard wave > 0.05 else { continue }
                let radius = size.width * CardShineStyle.glintRadius * (0.6 + 0.4 * CardMotion.noise(seed + 9)) * wave
                context.fill(
                    Self.glint(at: CGPoint(x: spot.x * size.width, y: spot.y * size.height), radius: radius),
                    with: .color(style.glintColor.opacity(0.7 * wave * strength))
                )
            }
        }
        .clipped()
    }

    /// A four-point star.
    static func glint(at point: CGPoint, radius: CGFloat) -> Path {
        let waist = radius * 0.18
        var path = Path()
        path.move(to: CGPoint(x: point.x, y: point.y - radius))
        path.addQuadCurve(
            to: CGPoint(x: point.x + radius, y: point.y),
            control: CGPoint(x: point.x + waist, y: point.y - waist)
        )
        path.addQuadCurve(
            to: CGPoint(x: point.x, y: point.y + radius),
            control: CGPoint(x: point.x + waist, y: point.y + waist)
        )
        path.addQuadCurve(
            to: CGPoint(x: point.x - radius, y: point.y),
            control: CGPoint(x: point.x - waist, y: point.y + waist)
        )
        path.addQuadCurve(
            to: CGPoint(x: point.x, y: point.y - radius),
            control: CGPoint(x: point.x - waist, y: point.y - waist)
        )
        path.closeSubpath()
        return path
    }
}
