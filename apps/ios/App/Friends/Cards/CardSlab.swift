import CoreGraphics
import simd
import SwiftUI

/// The 3D card's shape as plain vertex data: a thin rounded slab, the front facing +z, its
/// outline the card's 5:7 rounded rect. Three parts, one per material: front, back and edge.
/// The front's texture coordinates run left to right and top to bottom like the image; the back's
/// run mirrored in x, so the back image reads the right way round once the card is turned over.
struct CardSlab: Equatable, Sendable {
    struct Vertex: Equatable, Sendable {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
        var uv: SIMD2<Float>
    }

    struct Part: Equatable, Sendable {
        var vertices: [Vertex]
        /// Triangles, counter-clockwise seen from outside.
        var indices: [UInt16]
    }

    var front: Part
    var back: Part
    var edge: Part

    /// Segments per rounded corner.
    static let cornerSegments = 8

    /// The rounded rect's outline, counter-clockwise from the top-right corner's top end.
    static func outline(width: Float, height: Float, radius: Float, segments: Int = cornerSegments) -> [SIMD2<Float>] {
        let radius = min(max(radius, 0), min(width, height) / 2)
        let halfWidth = width / 2 - radius
        let halfHeight = height / 2 - radius
        let centres: [SIMD2<Float>] = [
            [halfWidth, halfHeight], [-halfWidth, halfHeight], [-halfWidth, -halfHeight], [halfWidth, -halfHeight],
        ]
        var points: [SIMD2<Float>] = []
        for (corner, centre) in centres.enumerated() {
            let start = Float(corner) * .pi / 2
            for step in 0 ... segments {
                let angle = start + Float(step) / Float(segments) * .pi / 2
                points.append(centre + radius * SIMD2(cos(angle), sin(angle)))
            }
        }
        return points
    }

    /// The slab `thickness` thick around z = 0.
    static func make(
        width: Float = CardViewerLayout.cardWidth,
        height: Float = CardViewerLayout.cardHeight,
        radius: Float = CardViewerLayout.cornerRadius * CardViewerLayout.cardWidth,
        thickness: Float = CardViewerLayout.thickness
    ) -> CardSlab {
        let outline = outline(width: width, height: height, radius: radius)
        let half = thickness / 2
        func uv(_ point: SIMD2<Float>, mirrored: Bool) -> SIMD2<Float> {
            let across = point.x / width + 0.5
            return SIMD2(mirrored ? 1 - across : across, 0.5 - point.y / height)
        }
        func face(depth: Float, normal: Float, mirrored: Bool) -> Part {
            var vertices = [Vertex(position: [0, 0, depth], normal: [0, 0, normal], uv: uv(.zero, mirrored: mirrored))]
            vertices += outline.map { point in
                Vertex(position: SIMD3(point, depth), normal: [0, 0, normal], uv: uv(point, mirrored: mirrored))
            }
            var indices: [UInt16] = []
            for index in 0 ..< outline.count {
                let current = UInt16(index + 1)
                let next = UInt16((index + 1) % outline.count + 1)
                // The outline runs counter-clockwise seen from +z: keep it for the front, turn it
                // round for the back, so both face outward.
                indices += normal > 0 ? [0, current, next] : [0, next, current]
            }
            return Part(vertices: vertices, indices: indices)
        }
        var edgeVertices: [Vertex] = []
        var edgeIndices: [UInt16] = []
        for (index, point) in outline.enumerated() {
            let previous = outline[(index + outline.count - 1) % outline.count]
            let next = outline[(index + 1) % outline.count]
            let tangent = simd_normalize(next - previous)
            let normal = SIMD3<Float>(tangent.y, -tangent.x, 0)
            let along = Float(index) / Float(outline.count)
            edgeVertices.append(Vertex(position: SIMD3(point, half), normal: normal, uv: [along, 0]))
            edgeVertices.append(Vertex(position: SIMD3(point, -half), normal: normal, uv: [along, 1]))
            let top = UInt16(index * 2)
            let bottom = top + 1
            let nextTop = UInt16((index + 1) % outline.count * 2)
            let nextBottom = nextTop + 1
            edgeIndices += [top, bottom, nextBottom, top, nextBottom, nextTop]
        }
        return CardSlab(
            front: face(depth: half, normal: 1, mirrored: false),
            back: face(depth: -half, normal: -1, mirrored: true),
            edge: Part(vertices: edgeVertices, indices: edgeIndices)
        )
    }
}

/// How the 3D card's surface answers the light, per grade, from the same levels as the flat
/// view's `CardShineStyle`: a soft glare from Uncommon, a foil sheen from Epic and a scatter of
/// sparkles from Legendary, all angle-dependent and kept faint so the art stays readable.
struct CardFinish: Equatable, Sendable {
    /// The glare's peak (added light, 0…`CardShineStyle.maxGlare`).
    var glare: Float
    var glareTint: SIMD3<Float>
    /// The foil's strength (an overlay blend, 0…0.35) and its colours (linear RGB).
    var foil: Float
    var foilColors: [SIMD3<Float>]
    /// A rainbow instead of `foilColors` (SR).
    var prism: Bool
    /// The sparkles' peak (0…0.5).
    var sparkle: Float
    var sparkleTint: SIMD3<Float>
    /// The print's own surface: rougher for low ranks, a little glossier going up.
    var roughness: Float
    var clearCoat: Float

    static let maxFoil: Float = 0.35
    static let maxSparkle: Float = 0.5

    static func of(_ grade: CardGrade) -> CardFinish {
        let style = CardShineStyle.style(grade)
        let tier = Float(grade.tier)
        let colors = style.foil.map(linear)
        return CardFinish(
            glare: Float(min(style.glare, CardShineStyle.maxGlare)),
            glareTint: linear(style.glareColor),
            foil: min(Float(style.foilOpacity) * 2.5, maxFoil),
            foilColors: colors.count >= 3 ? Array(colors.prefix(3)) : colors,
            prism: style.foil.count > 3,
            sparkle: min(Float(style.glints) / 5 * maxSparkle, maxSparkle),
            sparkleTint: linear(style.glintColor),
            roughness: 0.55 - tier * 0.035,
            clearCoat: 0.12 + tier * 0.035
        )
    }

    /// A SwiftUI colour as linear RGB, the way SceneKit lights it.
    static func linear(_ color: Color) -> SIMD3<Float> {
        var red: CGFloat = 1
        var green: CGFloat = 1
        var blue: CGFloat = 1
        var alpha: CGFloat = 1
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func decode(_ value: CGFloat) -> Float {
            let value = Float(min(max(value, 0), 1))
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return SIMD3(decode(red), decode(green), decode(blue))
    }
}
