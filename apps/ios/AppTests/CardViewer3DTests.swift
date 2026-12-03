import CoreGraphics
import simd
import Testing
@testable import Tachiyomi

/// The 3D card viewer's pure logic: the spin's drag, inertia, settle and flip, the zoom's
/// limits, the camera and texture sizes, the slab's geometry and the per-grade finish.
struct CardViewer3DTests {
    private func angle(_ lhs: simd_quatf, _ rhs: simd_quatf) -> Float {
        simd_length(CardSpin.error(from: lhs, to: rhs))
    }

    /// Steps `spin` at 60 fps for `seconds`, collecting its events.
    private func run(_ spin: inout CardSpin, seconds: Double, from start: Double = 0) -> [CardSpin.Event] {
        var events: [CardSpin.Event] = []
        var now = start
        for _ in 0 ..< Int(seconds * 60) {
            now += 1.0 / 60
            events += spin.step(dt: 1.0 / 60, now: now)
        }
        return events
    }

    @Test func dragTurnsTheCardTheWayTheFingerMoves() {
        var spin = CardSpin()
        let perPoint = CardSpin.radiansPerPoint(cardWidth: 300)
        #expect(abs(perPoint - .pi / 300) < 1e-6)
        _ = spin.drag(by: CGSize(width: 75, height: 0), radiansPerPoint: perPoint)
        // A quarter of the card's width to the right: 45°, the face's normal swinging right.
        let normal = spin.orientation.act([0, 0, 1])
        #expect(normal.x > 0.7 && abs(normal.y) < 1e-4)
        #expect(abs(angle(spin.orientation, CardSpin.rest(.front)) - .pi / 4) < 1e-3)
        _ = spin.drag(by: CGSize(width: -75, height: 60), radiansPerPoint: perPoint)
        // Down tips the face down.
        #expect(spin.orientation.act([0, 0, 1]).y < 0)
        #expect(spin.phase == .dragging)
    }

    @Test func draggingPastEdgeOnTicksOnce() {
        var spin = CardSpin()
        let perPoint = CardSpin.radiansPerPoint(cardWidth: 200)
        var events: [CardSpin.Event] = []
        for _ in 0 ..< 20 {
            events += spin.drag(by: CGSize(width: 10, height: 0), radiansPerPoint: perPoint)
        }
        // 200 pt is half a turn: through 90° once, ending on the back.
        #expect(events == [.crossedEdge(.back)])
        #expect(spin.facing == .back)
    }

    @Test func aFlingCoastsSlowsAndStops() {
        var spin = CardSpin()
        spin.beginDrag()
        let perPoint = CardSpin.radiansPerPoint(cardWidth: 300)
        spin.release(velocity: CGSize(width: 900, height: 0), radiansPerPoint: perPoint, now: 0)
        #expect(spin.phase == .coasting)
        let first = spin.velocity
        _ = spin.step(dt: 1.0 / 60, now: 1.0 / 60)
        #expect(simd_length(spin.velocity) < simd_length(first))
        #expect(spin.velocity.y > 0 && spin.velocity.x == 0)
        _ = run(&spin, seconds: 3, from: 1.0 / 60)
        #expect(spin.velocity == .zero)
        #expect(spin.phase != .coasting && spin.phase != .dragging)
    }

    @Test func flingsAreCappedAndSlowReleasesDoNotCoast() {
        let fast = CardSpin.clamped([100, 0, 0])
        #expect(abs(simd_length(fast) - CardSpin.maxSpeed) < 1e-4)
        #expect(CardSpin.clamped([1, 2, 0]) == [1, 2, 0])
        var spin = CardSpin()
        spin.release(velocity: CGSize(width: 1, height: 1), radiansPerPoint: 0.01, now: 5)
        #expect(spin.phase == .waiting(since: 5))
    }

    @Test func leftAloneItSettlesBackUprightOnTheFaceItShows() {
        var spin = CardSpin()
        _ = spin.drag(by: CGSize(width: 40, height: -30), radiansPerPoint: 0.01)
        spin.release(velocity: .zero, radiansPerPoint: 0.01, now: 0)
        // Held for the settle delay.
        _ = run(&spin, seconds: CardSpin.defaultSettleDelay - 0.2)
        #expect(angle(spin.orientation, CardSpin.rest(.front)) > 0.3)
        let events = run(&spin, seconds: 4, from: CardSpin.defaultSettleDelay - 0.2)
        #expect(spin.phase == .resting)
        #expect(angle(spin.orientation, CardSpin.rest(.front)) < 1e-3)
        #expect(events.contains(.snapped))
        #expect(!spin.isMoving)
    }

    @Test func aCardShowingItsBackSettlesOnTheBackUpright() {
        // Turned over the top: the back shows upside down, and settles the right way up.
        var spin = CardSpin()
        _ = spin.drag(by: CGSize(width: 10, height: 290), radiansPerPoint: .pi / 300)
        #expect(spin.facing == .back)
        spin.release(velocity: .zero, radiansPerPoint: 0.01, now: 0)
        _ = run(&spin, seconds: 6)
        #expect(spin.facing == .back)
        #expect(angle(spin.orientation, CardSpin.rest(.back)) < 1e-3)
    }

    @Test func aHeldPoseStaysWhereItWasLeft() {
        var spin = CardSpin(yaw: 0.6, pitch: -0.3)
        #expect(spin.settleDelay == nil)
        spin.release(velocity: .zero, radiansPerPoint: 0.01, now: 0)
        let before = spin.orientation
        _ = run(&spin, seconds: 5)
        #expect(spin.orientation == before)
        #expect(!spin.isMoving)
    }

    @Test func doubleTapFlipsHalfOverWithATickAtEdgeOnAndAtRest() {
        var spin = CardSpin()
        spin.flip()
        #expect(spin.phase == .settling && spin.target == .back)
        let events = run(&spin, seconds: 3)
        #expect(spin.facing == .back && spin.phase == .resting)
        #expect(angle(spin.orientation, CardSpin.rest(.back)) < 1e-3)
        #expect(events.first == .crossedEdge(.back))
        #expect(events.last == .snapped)
        // Flips turn the same way (to the right) from rest.
        var fresh = CardSpin()
        fresh.flip()
        _ = fresh.step(dt: 1.0 / 60, now: 0)
        #expect(fresh.velocity.y > 0)
        // And back again.
        spin.flip()
        _ = run(&spin, seconds: 3)
        #expect(spin.facing == .front)
    }

    @Test func aSecondFlipMidwayTurnsBack() {
        var spin = CardSpin()
        spin.flip()
        _ = run(&spin, seconds: 0.1)
        spin.flip()
        #expect(spin.target == .front)
        _ = run(&spin, seconds: 3)
        #expect(angle(spin.orientation, CardSpin.rest(.front)) < 1e-3)
    }

    @Test func reduceMotionFlipsWithoutOvershoot() {
        var spin = CardSpin()
        spin.reduceMotion = true
        spin.flip()
        #expect(spin.spring == .calm)
        var worst: Float = 0
        var now = 0.0
        for _ in 0 ..< 240 {
            now += 1.0 / 60
            _ = spin.step(dt: 1.0 / 60, now: now)
            // Past the back's rest pose, the card would turn its front a little back toward you.
            worst = max(worst, -spin.orientation.act([0, 0, 1]).x)
        }
        #expect(worst < 0.02)
    }

    @Test func longFramesAreCut() {
        var spin = CardSpin()
        spin.release(velocity: CGSize(width: 600, height: 0), radiansPerPoint: 0.01, now: 0)
        var other = spin
        _ = spin.step(dt: 2, now: 2)
        _ = other.step(dt: CardSpin.maxStep, now: 2)
        #expect(spin == other)
    }

    @Test func errorIsTheShortWayRound() {
        let quarter = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        let error = CardSpin.error(from: CardSpin.rest(.front), to: quarter)
        #expect(abs(error.x - .pi / 2) < 1e-4)
        let almostFull = simd_quatf(angle: 1.9 * .pi, axis: [0, 1, 0])
        #expect(abs(simd_length(CardSpin.error(from: CardSpin.rest(.front), to: almostFull)) - 0.1 * .pi) < 1e-3)
        #expect(CardSpin.error(from: quarter, to: quarter) == .zero)
    }

    @Test func zoomRubberBandsThenEasesInsideItsLimits() {
        var zoom = CardZoom()
        zoom.pinch(4)
        #expect(zoom.scale > CardZoom.range.upperBound && zoom.scale < 4)
        #expect(abs(zoom.scale - CardZoom.rubberBand(4)) < 1e-6)
        zoom.endPinch()
        #expect(zoom.isMoving)
        for _ in 0 ..< 120 {
            zoom.step(dt: 1.0 / 60)
        }
        #expect(zoom.scale == CardZoom.range.upperBound)
        #expect(!zoom.isMoving)
        // A new pinch starts from where the last one left it.
        zoom.pinch(0.5)
        #expect(abs(zoom.scale - CardZoom.range.upperBound * 0.5) < 1e-6)
        #expect(CardZoom.clamp(0.1) == CardZoom.range.lowerBound)
        #expect(CardZoom.rubberBand(1.2) == 1.2)
        #expect(CardZoom.rubberBand(0.25) < CardZoom.range.lowerBound)
    }

    @Test func cameraFitsTheCardOnEveryShape() {
        for aspect in [CGFloat(9.0 / 19.5), 0.75, 1, 1.6] {
            let size = CGSize(width: 400 * aspect, height: 400)
            let width = CardViewerLayout.cardPoints(in: size)
            #expect(width <= size.width * CGFloat(CardViewerLayout.fillWidth) + 0.5)
            #expect(width * 1.4 <= size.height * CGFloat(CardViewerLayout.fillHeight) + 0.5)
        }
        #expect(CardViewerLayout.cameraDistance(aspect: 0.46) > CardViewerLayout.cameraDistance(aspect: 1))
        #expect(CardViewerLayout.cardPoints(in: .zero) == 0)
    }

    @Test func texturesAreSizedForTheScreenWithinLimits() {
        // An iPhone 14 Pro: ~300 pt card at 3× wants more than the cap.
        #expect(CardViewerLayout.textureWidth(cardPoints: 300, displayScale: 3, maxZoom: 2.2) == 1200)
        #expect(CardViewerLayout.textureWidth(cardPoints: 300, displayScale: 2, maxZoom: 1) == 600)
        #expect(CardViewerLayout.textureWidth(cardPoints: 330, displayScale: 2, maxZoom: 1.5) == 1000)
        #expect(CardViewerLayout.textureWidth(cardPoints: 50, displayScale: 1) == 600)
        let width = CardViewerLayout.textureWidth(cardPoints: 360, displayScale: 3)
        #expect(width.truncatingRemainder(dividingBy: 100) == 0)
        #expect(CardSpec.height(forWidth: width) == 1680)
    }

    @Test func parallaxIsSmallAndFadesOut() {
        let full = CardViewerLayout.parallax(tilt: CGPoint(x: 5, y: -5), amount: 1)
        let limit = CardViewerLayout.maxParallax * sqrt(2)
        #expect(full.angle <= limit + 1e-4)
        #expect(full.angle > CardViewerLayout.maxParallax)
        #expect(CardViewerLayout.parallax(tilt: CGPoint(x: 1, y: 1), amount: 0).angle < 1e-6)
    }

    @Test func slabIsAThinFiveBySevenRoundedCard() {
        #expect(abs(CardViewerLayout.cardHeight / CardViewerLayout.cardWidth - 1.4) < 1e-6)
        #expect(abs(CardViewerLayout.cornerRadius - 0.024) < 1e-6)
        #expect(abs(CardViewerLayout.thickness * 63 - 0.3) < 1e-5)
        let slab = CardSlab.make()
        let outline = CardSlab.outline(width: 1, height: 1.4, radius: 0.024)
        #expect(outline.count == 4 * (CardSlab.cornerSegments + 1))
        for point in outline {
            #expect(abs(point.x) <= 0.5 + 1e-5 && abs(point.y) <= 0.7 + 1e-5)
            // Corners are cut round: nothing reaches the rect's own corners.
            #expect(abs(point.x) + abs(point.y) < 1.2 - 0.005)
        }
        for vertex in slab.front.vertices + slab.back.vertices {
            #expect((0 ... 1).contains(vertex.uv.x) && (0 ... 1).contains(vertex.uv.y))
        }
        // The front's top-left reads from the image's top-left; the back is mirrored.
        let topLeft = slab.front.vertices.min { $0.position.x - $0.position.y < $1.position.x - $1.position.y }
        #expect((topLeft?.uv.x ?? 1) < 0.05 && (topLeft?.uv.y ?? 1) < 0.05)
        let backTopLeft = slab.back.vertices.min { $0.position.x - $0.position.y < $1.position.x - $1.position.y }
        #expect((backTopLeft?.uv.x ?? 0) > 0.95)
        #expect(slab.front.vertices.allSatisfy { $0.normal == [0, 0, 1] })
        #expect(slab.back.vertices.allSatisfy { $0.normal == [0, 0, -1] })
        #expect(slab.edge.indices.count == outline.count * 6)
        #expect(slab.front.indices.allSatisfy { Int($0) < slab.front.vertices.count })
    }

    @Test func frontFacesOutwardOnBothSides() {
        let slab = CardSlab.make()
        func normal(_ part: CardSlab.Part) -> SIMD3<Float> {
            let points = part.indices.prefix(3).map { part.vertices[Int($0)].position }
            return simd_cross(points[1] - points[0], points[2] - points[0])
        }
        #expect(normal(slab.front).z > 0)
        #expect(normal(slab.back).z < 0)
        let edge = normal(slab.edge)
        let first = slab.edge.vertices[0]
        #expect(simd_dot(edge, first.normal) > 0)
    }

    @Test func finishFollowsTheFlatShineAndStaysSubtle() {
        let common = CardFinish.of(.common)
        #expect(common.glare == 0 && common.foil == 0 && common.sparkle == 0)
        #expect(CardFinish.of(.rare).foil == 0)
        #expect(CardFinish.of(.epic).foil > 0 && CardFinish.of(.epic).sparkle == 0)
        #expect(CardFinish.of(.legendary).sparkle > 0)
        #expect(CardFinish.of(.secret).prism && !CardFinish.of(.mythic).prism)
        var previous = CardFinish.of(.common)
        for grade in CardGrade.allCases {
            let finish = CardFinish.of(grade)
            #expect(finish.glare <= Float(CardShineStyle.maxGlare))
            #expect(finish.foil <= CardFinish.maxFoil && finish.sparkle <= CardFinish.maxSparkle)
            #expect(finish.glare >= previous.glare && finish.clearCoat >= previous.clearCoat)
            #expect(finish.roughness > 0.2 && finish.roughness <= 0.55)
            #expect(finish.foilColors.count <= 3)
            previous = finish
        }
        let back = CardFinish.of(.secret).backOnly
        #expect(back.foil == 0 && back.sparkle == 0)
    }

    @Test func linearColoursDecodeSRGB() {
        let white = CardFinish.linear(.white)
        #expect(abs(white.x - 1) < 1e-3 && abs(white.z - 1) < 1e-3)
        let grey = CardFinish.linear(.init(red: 0.5, green: 0.5, blue: 0.5))
        #expect(abs(grey.x - 0.214) < 0.01)
    }
}
