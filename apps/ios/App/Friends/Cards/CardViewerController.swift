import CoreMotion
import Observation
import SceneKit
import simd
import UIKit

/// Runs the 3D viewer's card: owns the `SCNView`, turns UIKit gestures into `CardSpin` and
/// `CardZoom` changes, steps their physics on a display link (paused while nothing moves), adds
/// the device's tilt as parallax when the card isn't touched, and plays the haptic ticks.
/// A drag that starts on the card turns it; one that starts beside it pulls the viewer down to
/// close (reported through `onDismissDrag`).
@MainActor
@Observable
final class CardViewerController: NSObject, UIGestureRecognizerDelegate {
    private(set) var facing: CardSide

    /// The viewer's downward pull (points) while dragging beside the card, and its end with the
    /// fling's velocity; the SwiftUI view decides whether that closes it.
    @ObservationIgnored var onDismissDrag: ((CGFloat) -> Void)?
    @ObservationIgnored var onDismissEnd: ((CGFloat, CGFloat) -> Void)?

    @ObservationIgnored private var spin: CardSpin
    @ObservationIgnored private var zoom = CardZoom()
    @ObservationIgnored private var built: CardViewerScene.Built?
    @ObservationIgnored private weak var view: SCNView?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTime: CFTimeInterval?
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var reference: (roll: Double, pitch: Double)?
    @ObservationIgnored private var tilt = CGPoint.zero
    @ObservationIgnored private var smoothTilt = CGPoint.zero
    @ObservationIgnored private var parallaxAmount: Float = 1
    @ObservationIgnored private var dismissing = false
    @ObservationIgnored private var lastTranslation = CGSize.zero
    @ObservationIgnored private var reduceMotion = false

    init(side: CardSide, pose: CardSpin? = nil) {
        spin = pose ?? CardSpin(side: side)
        facing = spin.facing
    }

    // MARK: Set up and tear down

    func makeView(front: UIImage, back: UIImage, grade: CardGrade) -> SCNView {
        let view = CardViewerSCNView(frame: .zero)
        view.onLayout = { [weak self] size in self?.layout(size) }
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = false
        view.isAccessibilityElement = false
        let built = CardViewerScene.make(front: front, back: back, grade: grade)
        view.scene = built.scene
        view.pointOfView = built.camera
        self.built = built
        self.view = view

        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        pinch.delegate = self
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        [pan, pinch, doubleTap].forEach(view.addGestureRecognizer)
        apply()
        return view
    }

    /// Fits the camera to the view's shape.
    func layout(_ size: CGSize) {
        guard size.width > 0, size.height > 0, let camera = built?.camera else { return }
        camera.position = SCNVector3(0, 0, CardViewerLayout.cameraDistance(aspect: size.width / size.height))
    }

    func setReduceMotion(_ on: Bool) {
        reduceMotion = on
        spin.reduceMotion = on
        if on {
            motion.stopDeviceMotionUpdates()
            tilt = .zero
            reference = nil
        } else {
            startMotion()
        }
        wake()
    }

    func start() {
        if !reduceMotion {
            startMotion()
        }
        wake()
    }

    /// Stops the link and the motion updates and lets the scene go.
    func tearDown() {
        link?.invalidate()
        link = nil
        motion.stopDeviceMotionUpdates()
        view?.scene = nil
        built = nil
    }

    // MARK: Actions

    func flip() {
        spin.flip()
        wake()
    }

    /// The card as it looks now, over the viewer's background.
    func snapshot(background: UIColor) -> UIImage? {
        guard let view, view.bounds.width > 0 else { return nil }
        let shot = view.snapshot()
        let format = UIGraphicsImageRendererFormat()
        format.scale = shot.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: shot.size, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: shot.size))
            shot.draw(at: .zero)
        }
    }

    // MARK: Gestures

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        guard let view else { return }
        let translation = gesture.translation(in: view)
        switch gesture.state {
        case .began:
            dismissing = !isOnCard(gesture.location(in: view))
            lastTranslation = .zero
            if !dismissing {
                spin.beginDrag()
            }
        case .changed:
            if dismissing {
                onDismissDrag?(max(translation.y, 0))
            } else {
                let delta = CGSize(
                    width: translation.x - lastTranslation.width,
                    height: translation.y - lastTranslation.height
                )
                lastTranslation = CGSize(width: translation.x, height: translation.y)
                play(spin.drag(by: delta, radiansPerPoint: radiansPerPoint))
            }
        case .ended, .cancelled, .failed:
            let velocity = gesture.velocity(in: view)
            if dismissing {
                onDismissEnd?(max(translation.y, 0), gesture.state == .ended ? velocity.y : 0)
                dismissing = false
            } else {
                let fling = gesture.state == .ended ? CGSize(width: velocity.x, height: velocity.y) : .zero
                spin.release(velocity: fling, radiansPerPoint: radiansPerPoint, now: CACurrentMediaTime())
            }
        default:
            break
        }
        wake()
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            zoom.pinch(gesture.scale)
        default:
            zoom.endPinch()
        }
        wake()
    }

    @objc private func doubleTap(_: UITapGestureRecognizer) {
        flip()
    }

    nonisolated func gestureRecognizer(
        _: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
    ) -> Bool {
        true
    }

    private var radiansPerPoint: Float {
        guard let view else { return 0 }
        return CardSpin.radiansPerPoint(cardWidth: CardViewerLayout.cardPoints(in: view.bounds.size) * zoom.scale)
    }

    /// Whether `point` is on the card, or within a finger's width of it.
    private func isOnCard(_ point: CGPoint) -> Bool {
        guard let view else { return false }
        let size = view.bounds.size
        let width = CardViewerLayout.cardPoints(in: size) * zoom.scale
        let rect = CGRect(
            x: size.width / 2 - width / 2,
            y: size.height / 2 - width * 0.7,
            width: width,
            height: width * 1.4
        )
        return rect.insetBy(dx: -24, dy: -24).contains(point)
    }

    // MARK: Frames

    /// Starts the display link if it isn't running.
    private func wake() {
        apply()
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        view?.rendersContinuously = true
        lastTime = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTime.map { now - $0 } ?? 1.0 / 60
        lastTime = now
        play(spin.step(dt: dt, now: CACurrentMediaTime()))
        zoom.step(dt: dt)
        let touching = spin.phase == .dragging
        let goal: Float = touching || reduceMotion ? 0 : 1
        parallaxAmount += (goal - parallaxAmount) * Float(min(dt * 6, 1))
        let blend = CGFloat(min(dt * 8, 1))
        smoothTilt.x += (tilt.x - smoothTilt.x) * blend
        smoothTilt.y += (tilt.y - smoothTilt.y) * blend
        apply()
        let parallaxLive = motion.isDeviceMotionActive && !reduceMotion
        if !spin.isMoving, !zoom.isMoving, !touching, !parallaxLive {
            link.invalidate()
            self.link = nil
            view?.rendersContinuously = false
        }
    }

    private func apply() {
        guard let built else { return }
        let parallax = CardViewerLayout.parallax(tilt: smoothTilt, amount: parallaxAmount)
        built.card.simdOrientation = parallax * spin.orientation
        let scale = Float(zoom.scale)
        built.holder.simdScale = SIMD3(repeating: scale)
        if facing != spin.facing {
            facing = spin.facing
        }
    }

    private func play(_ events: [CardSpin.Event]) {
        for event in events {
            switch event {
            case .crossedEdge: Haptics.play(.toggle)
            case .snapped: Haptics.play(.selection)
            }
        }
    }

    // MARK: Device motion

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated { self?.update(data.attitude) }
        }
    }

    private func update(_ attitude: CMAttitude) {
        let reference = reference ?? (attitude.roll, attitude.pitch)
        self.reference = reference
        tilt = CardTilt.tilt(roll: attitude.roll - reference.roll, pitch: attitude.pitch - reference.pitch)
        wake()
    }
}

/// An `SCNView` that reports its size, so the camera can frame the card for it.
final class CardViewerSCNView: SCNView {
    var onLayout: ((CGSize) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(bounds.size)
    }
}
