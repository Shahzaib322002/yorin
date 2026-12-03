import CoreGraphics
import CoreMotion
import Foundation
import Observation

/// Where an animated effect is at a moment, in canvas pixels (CARD_SPEC §4 "Animated in app").
struct CardEffectPose: Equatable {
    var offset: CGSize = .zero
    var opacity: Double
    var rotation: Double = 0
    var scale: CGFloat = 1
    /// For effects that loop through the card (rise, fall): a second copy this far from the
    /// first so the loop has no gap.
    var wrap: CGFloat?
}

/// The effects' motion, shared with Android (tools/cards/ANDROID_CARDS.md): time in seconds.
enum CardMotion {
    static let riseSpeed: CGFloat = 60
    static let fallSpeed: CGFloat = 50
    static let rotateDegrees = 6.0
    static let rotatePeriod = 12.0
    static let canvasHeight: CGFloat = 2100

    /// The pose of an effect with `animation` at `seconds` and device `tilt` (each axis −1…1).
    static func pose(
        _ animation: CardManifest.Animation,
        opacity: Double,
        time seconds: Double,
        tilt: CGPoint,
        tileTravel: CGFloat = CardRenderer.holoTravel
    ) -> CardEffectPose {
        switch animation {
        case .none:
            return CardEffectPose(opacity: opacity)
        case .tilt:
            return CardEffectPose(
                offset: CGSize(width: tilt.x * tileTravel, height: tilt.y * tileTravel),
                opacity: opacity
            )
        case .twinkle:
            return CardEffectPose(opacity: opacity * (0.55 + 0.45 * sin(2 * .pi * seconds / 1.6)))
        case .drift:
            let offset = CGSize(width: 18 * sin(2 * .pi * seconds / 8), height: 10 * sin(2 * .pi * seconds / 11))
            return CardEffectPose(offset: offset, opacity: opacity)
        case .rise:
            let y = -(CGFloat(seconds) * riseSpeed).truncatingRemainder(dividingBy: canvasHeight)
            return CardEffectPose(offset: CGSize(width: 0, height: y), opacity: opacity, wrap: canvasHeight)
        case .fall:
            let y = (CGFloat(seconds) * fallSpeed).truncatingRemainder(dividingBy: canvasHeight)
            return CardEffectPose(offset: CGSize(width: 0, height: y), opacity: opacity, wrap: -canvasHeight)
        case .flicker:
            return CardEffectPose(opacity: opacity * (0.3 + 0.7 * noise(step(seconds, 0.08))))
        case .pulse:
            let wave = sin(2 * .pi * seconds / 2.4)
            return CardEffectPose(opacity: opacity * (0.6 + 0.4 * wave), scale: 1 + 0.01 * CGFloat(wave))
        case .rotate:
            return CardEffectPose(opacity: opacity, rotation: rotateDegrees * sin(2 * .pi * seconds / rotatePeriod))
        case .jitter:
            let tick = step(seconds, 0.12)
            let shift = [-6.0, 0, 6][Int(noise(tick) * 2.999)]
            return CardEffectPose(
                offset: CGSize(width: shift, height: 0),
                opacity: opacity * (0.8 + 0.2 * noise(tick + 7))
            )
        }
    }

    private static func step(_ seconds: Double, _ length: Double) -> Double {
        (seconds / length).rounded(.down)
    }

    /// A repeatable 0…1 value per integer step.
    static func noise(_ step: Double) -> Double {
        let value = sin(step * 12.9898) * 43758.5453
        return value - value.rounded(.down)
    }
}

/// The device's tilt for the holo: roll and pitch from where the phone was when the card
/// appeared, 45° to full swing, each axis −1…1. Drags override it while the finger is down.
@MainActor
@Observable
final class CardTilt {
    private(set) var value: CGPoint = .zero
    var drag: CGPoint?

    var current: CGPoint {
        drag ?? value
    }

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var reference: (roll: Double, pitch: Double)?

    func start() {
        #if DEBUG
            if startFakeTilt() {
                return
            }
        #endif
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated { self?.update(motion.attitude) }
        }
    }

    #if DEBUG
        @ObservationIgnored private var fakeTimer: Timer?

        /// DEBUG: `-cards-fake-tilt` sways the tilt at 30 Hz like a hand-held phone (the simulator
        /// has no device motion), for UI tests of the live cards.
        private func startFakeTilt() -> Bool {
            guard ProcessInfo.processInfo.arguments.contains("-cards-fake-tilt") else { return false }
            guard fakeTimer == nil else { return true }
            let started = Date()
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                let time = Date().timeIntervalSince(started)
                MainActor.assumeIsolated {
                    self?.value = CGPoint(x: sin(time * 1.3) * 0.3, y: cos(time * 0.9) * 0.2)
                }
            }
            // Common modes: like Core Motion's updates on the main queue, it keeps going while a
            // scroll view is tracking a finger.
            RunLoop.main.add(timer, forMode: .common)
            fakeTimer = timer
            return true
        }
    #endif

    func stop() {
        #if DEBUG
            fakeTimer?.invalidate()
            fakeTimer = nil
        #endif
        manager.stopDeviceMotionUpdates()
        reference = nil
        value = .zero
    }

    private func update(_ attitude: CMAttitude) {
        let reference = reference ?? (attitude.roll, attitude.pitch)
        self.reference = reference
        value = Self.tilt(roll: attitude.roll - reference.roll, pitch: attitude.pitch - reference.pitch)
    }

    nonisolated static func tilt(roll: Double, pitch: Double) -> CGPoint {
        let full = Double.pi / 4
        return CGPoint(x: min(max(roll / full, -1), 1), y: min(max(pitch / full, -1), 1))
    }

    /// A drag's tilt: the finger's travel over half the card's width or height.
    nonisolated static func tilt(drag: CGSize, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(
            x: min(max(drag.width / (size.width / 2), -1), 1),
            y: min(max(drag.height / (size.height / 2), -1), 1)
        )
    }
}
