import CoreGraphics
import Foundation
import simd

/// Which face of the card looks at the viewer.
enum CardSide: Equatable, Sendable {
    case front, back

    var other: CardSide {
        self == .front ? .back : .front
    }
}

/// The 3D viewer's card pose and its physics, as plain math (no SceneKit): a drag turns the card
/// around the screen's axes, a release coasts on with friction, and after a short rest the card
/// springs back upright to the face it shows. A double tap flips it with a livelier spring.
/// Angles are radians, velocities radians per second around world (screen) axes: x to the
/// right, y up, z toward the viewer.
struct CardSpin: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Still at a rest pose (or held where it was left).
        case resting
        /// Under the finger.
        case dragging
        /// Let go with speed: turning on, slowing down.
        case coasting
        /// Stopped off its rest pose since `since`, waiting to settle.
        case waiting(since: Double)
        /// Springing toward `target`'s rest pose.
        case settling
    }

    /// What a step did that deserves a haptic tick.
    enum Event: Equatable, Sendable {
        /// The card passed edge-on (90°): now `side` faces the viewer.
        case crossedEdge(CardSide)
        /// A settle or a flip came to rest.
        case snapped
    }

    /// A damped spring on the angle to the rest pose, set by its response (seconds per
    /// oscillation) and damping ratio, like SwiftUI's `.spring(response:dampingFraction:)`.
    struct Spring: Equatable, Sendable {
        var stiffness: Float
        var damping: Float

        static func response(_ response: Float, dampingRatio: Float) -> Spring {
            let omega = 2 * Float.pi / max(response, 0.05)
            return Spring(stiffness: omega * omega, damping: 2 * dampingRatio * omega)
        }

        /// Back upright after a rest: slow and soft, barely overshooting.
        static let settle = response(0.9, dampingRatio: 0.85)
        /// A double-tap flip: quicker, with a little bounce at the end.
        static let flip = response(0.55, dampingRatio: 0.7)
        /// Reduce Motion: no overshoot.
        static let calm = response(0.6, dampingRatio: 1)
    }

    /// Friction while coasting (1/s): the speed falls to e⁻¹ in about 0.4 s.
    static let friction: Float = 2.6
    /// The fastest a fling may spin (two turns a second).
    static let maxSpeed: Float = 4 * .pi
    /// Below this a coast stops.
    static let stopSpeed: Float = 0.12
    /// Steps longer than this (a dropped frame, coming back from the background) are cut, so the
    /// physics never jumps.
    static let maxStep: Double = 1.0 / 20
    /// How long the card stays where it was left before settling back.
    static let defaultSettleDelay: Double = 1.6
    /// A settle or flip this large (or larger) ends with a tick.
    static let snapTickAngle: Float = 0.2

    private(set) var orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    private(set) var velocity: SIMD3<Float> = .zero
    private(set) var phase: Phase = .resting
    /// The face the current settle (or flip) turns to.
    private(set) var target: CardSide = .front
    /// The face toward the viewer now.
    private(set) var facing: CardSide = .front
    private(set) var spring = Spring.settle
    /// Seconds left still before settling back; nil keeps the card where it was left.
    var settleDelay: Double? = defaultSettleDelay
    /// Reduce Motion: settles and flips without overshoot.
    var reduceMotion = false
    private var settleFrom: Float = 0

    init(side: CardSide = .front) {
        orientation = Self.rest(side)
        target = side
        facing = side
    }

    /// A pose turned `yaw` around the vertical axis then `pitch` around the horizontal one
    /// (radians), held there (DEBUG screenshots and tests).
    init(yaw: Float, pitch: Float) {
        self.init()
        orientation = simd_normalize(Self.rotation(x: pitch, y: 0) * Self.rotation(x: 0, y: yaw))
        facing = Self.side(of: orientation)
        target = facing
        settleDelay = nil
    }

    // MARK: Geometry

    /// The upright pose showing `side`: the front as is, the back turned half over sideways.
    static func rest(_ side: CardSide) -> simd_quatf {
        side == .front
            ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            : simd_quatf(angle: .pi, axis: [0, 1, 0])
    }

    /// The face toward the viewer in `orientation`: the front's normal pointing at the camera.
    static func side(of orientation: simd_quatf) -> CardSide {
        orientation.act([0, 0, 1]).z >= 0 ? .front : .back
    }

    /// A turn of `x` radians around the screen's horizontal axis and `y` around its vertical one.
    static func rotation(x: Float, y: Float) -> simd_quatf {
        simd_quatf(angle: y, axis: [0, 1, 0]) * simd_quatf(angle: x, axis: [1, 0, 0])
    }

    /// Radians per point of drag: a drag across the whole card turns it half over.
    static func radiansPerPoint(cardWidth: CGFloat) -> Float {
        cardWidth > 0 ? Float(CGFloat.pi / cardWidth) : 0
    }

    /// The rotation (axis × angle, the short way round, at most π) taking `from` to `to`. Exactly
    /// half a turn apart, it goes round the vertical axis to the right, so a flip always turns
    /// the same way.
    static func error(from: simd_quatf, to: simd_quatf) -> SIMD3<Float> {
        var delta = to * from.inverse
        let tie = abs(delta.real) < 1e-4
        if tie ? delta.imag.y < 0 : delta.real < 0 {
            delta = simd_quatf(vector: -delta.vector)
        }
        let sine = simd_length(delta.imag)
        guard sine > 1e-7 else { return .zero }
        let angle = 2 * atan2(sine, delta.real)
        return delta.imag / sine * angle
    }

    /// `orientation` turned by `velocity` for `dt` seconds.
    static func integrate(_ orientation: simd_quatf, velocity: SIMD3<Float>, dt: Float) -> simd_quatf {
        let speed = simd_length(velocity)
        guard speed * dt > 1e-7 else { return orientation }
        return simd_normalize(simd_quatf(angle: speed * dt, axis: velocity / speed) * orientation)
    }

    /// A velocity no faster than `maxSpeed`.
    static func clamped(_ velocity: SIMD3<Float>) -> SIMD3<Float> {
        let speed = simd_length(velocity)
        return speed > maxSpeed ? velocity / speed * maxSpeed : velocity
    }

    /// A screen drag (points) as a turn: right turns around y, down around x.
    static func turn(_ translation: CGSize, radiansPerPoint: Float) -> SIMD3<Float> {
        SIMD3(Float(translation.height) * radiansPerPoint, Float(translation.width) * radiansPerPoint, 0)
    }

    // MARK: Gestures

    mutating func beginDrag() {
        phase = .dragging
        velocity = .zero
    }

    /// Turns the card by a drag's movement since the last call.
    mutating func drag(by delta: CGSize, radiansPerPoint: Float) -> [Event] {
        if phase != .dragging {
            beginDrag()
        }
        let turn = Self.turn(delta, radiansPerPoint: radiansPerPoint)
        orientation = Self.integrate(orientation, velocity: turn, dt: 1)
        return updateFacing()
    }

    /// Lets go with the finger's velocity (points per second): coasts on if it was moving.
    mutating func release(velocity points: CGSize, radiansPerPoint: Float, now: Double) {
        velocity = Self.clamped(Self.turn(points, radiansPerPoint: radiansPerPoint))
        phase = simd_length(velocity) > Self.stopSpeed ? .coasting : .waiting(since: now)
    }

    /// Flips to the other face with a spring, from wherever the card is (mid-flip: back again).
    mutating func flip() {
        let from = phase == .settling ? target : facing
        startSettle(to: from.other, spring: reduceMotion ? .calm : .flip)
    }

    // MARK: Time

    /// Moves the physics on by `dt` seconds; `now` is the clock the waiting rest is measured on.
    mutating func step(dt: Double, now: Double) -> [Event] {
        let dt = Float(min(max(dt, 0), Self.maxStep))
        var events: [Event] = []
        switch phase {
        case .resting, .dragging:
            return []
        case .coasting:
            velocity *= exp(-Self.friction * dt)
            orientation = Self.integrate(orientation, velocity: velocity, dt: dt)
            if simd_length(velocity) < Self.stopSpeed {
                velocity = .zero
                phase = .waiting(since: now)
            }
        case let .waiting(since):
            if let settleDelay, now - since >= settleDelay {
                startSettle(to: Self.side(of: orientation), spring: reduceMotion ? .calm : .settle)
            }
        case .settling:
            let error = Self.error(from: orientation, to: Self.rest(target))
            velocity += (spring.stiffness * error - spring.damping * velocity) * dt
            orientation = Self.integrate(orientation, velocity: velocity, dt: dt)
            if simd_length(error) < 0.003, simd_length(velocity) < 0.03 {
                orientation = Self.rest(target)
                velocity = .zero
                phase = .resting
                if settleFrom >= Self.snapTickAngle {
                    events.append(.snapped)
                }
            }
        }
        return updateFacing() + events
    }

    /// Whether the card still moves on its own (the display link can pause otherwise).
    var isMoving: Bool {
        switch phase {
        case .coasting, .settling: true
        case .waiting: settleDelay != nil
        case .resting, .dragging: false
        }
    }

    private mutating func startSettle(to side: CardSide, spring: Spring) {
        target = side
        self.spring = spring
        settleFrom = simd_length(Self.error(from: orientation, to: Self.rest(side)))
        phase = .settling
    }

    private mutating func updateFacing() -> [Event] {
        let now = Self.side(of: orientation)
        guard now != facing else { return [] }
        facing = now
        return [.crossedEdge(now)]
    }
}

/// The viewer's pinch zoom: rubber-banded past its limits while pinching, easing back inside
/// them after.
struct CardZoom: Equatable, Sendable {
    static let range: ClosedRange<CGFloat> = 0.75 ... 2.2
    /// How much of a pinch past a limit still shows.
    static let give: CGFloat = 0.25

    private(set) var scale: CGFloat = 1
    private var base: CGFloat = 1
    private(set) var pinching = false

    /// `value` with any part past the limits cut to a quarter.
    static func rubberBand(_ value: CGFloat) -> CGFloat {
        if value > range.upperBound {
            return range.upperBound + (value - range.upperBound) * give
        }
        if value < range.lowerBound {
            return range.lowerBound - (range.lowerBound - value) * give
        }
        return value
    }

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// A pinch's magnification since it began.
    mutating func pinch(_ magnification: CGFloat) {
        if !pinching {
            base = scale
            pinching = true
        }
        scale = Self.rubberBand(base * max(magnification, 0.01))
    }

    mutating func endPinch() {
        pinching = false
    }

    /// Eases a rubber-banded scale back inside the limits.
    mutating func step(dt: Double) {
        guard !pinching else { return }
        let target = Self.clamp(scale)
        let blend = 1 - exp(-12 * min(max(dt, 0), CardSpin.maxStep))
        scale += (target - scale) * blend
        if abs(target - scale) < 0.001 {
            scale = target
        }
    }

    var isMoving: Bool {
        !pinching && scale != Self.clamp(scale)
    }
}

/// The viewer's camera, textures and device-motion parallax.
enum CardViewerLayout {
    /// The card in scene units: 1 wide, 5:7, about 0.3 mm thick on a 63 × 88 mm card.
    static let cardWidth: Float = 1
    static let cardHeight: Float = 1.4
    static let thickness: Float = 0.3 / 63
    static let cornerRadius = Float(CardSpec.previewRadius / CardSpec.width)
    /// The camera's vertical field of view.
    static let fieldOfView: Float = 30
    /// How much of the view the resting card fills at most, across and down.
    static let fillWidth: Float = 0.8
    static let fillHeight: Float = 0.66
    /// The parallax's largest turn (radians), at full device tilt.
    static let maxParallax: Float = 6 * .pi / 180

    /// How far back the camera sits so the card fits a view `aspect` (width / height) wide.
    static func cameraDistance(aspect: CGFloat) -> Float {
        let span = 2 * tan(fieldOfView / 2 * .pi / 180)
        let aspect = max(Float(aspect), 0.1)
        let forHeight = cardHeight / (fillHeight * span)
        let forWidth = cardWidth / (fillWidth * span * aspect)
        return max(forHeight, forWidth)
    }

    /// The resting card's width on screen (points) in a view `size` big.
    static func cardPoints(in size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 0 }
        let distance = cameraDistance(aspect: size.width / size.height)
        let span = 2 * distance * tan(fieldOfView / 2 * .pi / 180)
        return size.height * CGFloat(cardWidth / span)
    }

    /// The face textures' width in pixels for a card `cardPoints` wide on a `displayScale`
    /// screen: enough for a modest zoom, in steps of 100, between 600 and 1200 (1200 × 1680
    /// is ~8 MB a face; more is wasted on a phone).
    static func textureWidth(cardPoints: CGFloat, displayScale: CGFloat, maxZoom: CGFloat = 1.5) -> CGFloat {
        let needed = cardPoints * max(displayScale, 1) * min(max(maxZoom, 1), 1.5)
        let stepped = (needed / 100).rounded(.up) * 100
        return min(max(stepped, 600), 1200)
    }

    /// The small turn the device's tilt (each axis −1…1) adds while the card isn't touched,
    /// `amount` 0…1 fading it in and out.
    static func parallax(tilt: CGPoint, amount: Float) -> simd_quatf {
        let amount = min(max(amount, 0), 1) * maxParallax
        let x = Float(min(max(tilt.x, -1), 1))
        let y = Float(min(max(tilt.y, -1), 1))
        return CardSpin.rotation(x: -y * amount, y: x * amount)
    }
}
