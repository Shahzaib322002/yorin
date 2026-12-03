import SwiftUI

/// The cold-launch intro (docs/brand-launch-animation.md), the same motion as the desktop and Android apps:
/// the Crescent O's crescent sweeps around a faint ring, the star lights with a soft bloom, then the logo
/// eases out over the first screen. The launch screen (UILaunchScreen: LaunchBackground and LaunchMark)
/// is this view's first frame, so the hand-off is seamless. The app is built and running underneath the
/// whole time; the intro only covers it for 640 ms plus the 340 ms exit. Once per process, so returning
/// from the background never replays it. Reduce Motion shows the finished logo and only fades.
struct LaunchIntro: ViewModifier {
    @State private var showing = LaunchIntroGate.claim()

    func body(content: Content) -> some View {
        content.overlay {
            if showing {
                LaunchIntroView { showing = false }
            }
        }
    }
}

extension View {
    func launchIntro() -> some View {
        modifier(LaunchIntro())
    }
}

@MainActor
private enum LaunchIntroGate {
    static var played = false

    /// True the first time only: a second window (iPad) or a rebuilt root doesn't replay the intro.
    static func claim() -> Bool {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uitest-reset") {
                return false
            }
        #endif
        defer { played = true }
        return !played
    }
}

private struct LaunchIntroView: View {
    let onFinish: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = IntroClock()
    @State private var done = false

    private var total: Double {
        reduceMotion ? IntroFrame.reducedExitAt + IntroFrame.reducedExit : IntroFrame.exitAt + IntroFrame.exit
    }

    var body: some View {
        let light = colorScheme == .light
        TimelineView(.animation(paused: done)) { timeline in
            let frame = frame(at: timeline.date)
            ZStack {
                (light ? YorinColors.light : YorinColors.night)
                    .opacity(frame.background)
                Canvas { context, size in
                    IntroDrawing.draw(frame, light: light, in: &context, size: size)
                }
                .frame(width: IntroFrame.size, height: IntroFrame.size)
            }
            .ignoresSafeArea()
            .allowsHitTesting(frame.background > 0.5)
        }
        .accessibilityHidden(true)
        .task {
            // A safety net: never leave the intro up if frames stop arriving.
            try? await Task.sleep(for: .seconds(5))
            finish()
        }
    }

    /// Timed from the first frame drawn, so a busy first launch can't use the intro up unseen.
    private func frame(at date: Date) -> IntroFrame {
        let time = clock.elapsed(at: date)
        if time >= total {
            finish()
        }
        return reduceMotion ? IntroFrame.reduced(at: time) : IntroFrame.full(at: time)
    }

    private func finish() {
        guard !clock.finished else { return }
        clock.finished = true
        Task { @MainActor in
            done = true
            onFinish()
        }
    }
}

/// The intro's own time: it advances by at most 50 ms per frame, so while the first screen is still being
/// built (the main thread busy for a second on a cold launch) the intro waits instead of skipping ahead.
/// A plain reference: updating it never redraws the view.
@MainActor
private final class IntroClock {
    private var last: Date?
    private var time = 0.0
    var finished = false

    func elapsed(at date: Date) -> Double {
        if let last {
            time += min(max(date.timeIntervalSince(last), 0), 0.05)
        }
        last = date
        return time
    }
}

/// Every animated value at one moment, from the same timings and curves as the desktop CSS.
private struct IntroFrame {
    static let size: CGFloat = 168
    /// The exit starts here: the app is already up behind the intro.
    static let exitAt = 0.64
    static let exit = 0.34
    static let reducedExitAt = 0.2
    static let reducedExit = 0.18

    var turn = 0.0
    var markScale = 1.0
    var sweep = 1.0
    var glow = 0.6
    var glowScale = 1.04
    var star = 1.0
    var starScale = 1.0
    var starTurn = 0.0
    var flare = 0.0
    var flareScale = 1.6
    var logo = 1.0
    var logoScale = 1.0
    var background = 1.0

    static func full(at time: Double) -> IntroFrame {
        var frame = IntroFrame()
        let turn = Curve.bezier(0.2, 0.8, 0.2, 1).value(progress(time, 0, 0.7))
        frame.turn = -28 * (1 - turn)
        frame.markScale = 0.94 + 0.06 * turn
        frame.sweep = Curve.bezier(0.55, 0, 0.25, 1).value(progress(time, 0.06, 0.52))

        let glow = progress(time, 0.36, 0.48)
        frame.glow = keyframes(glow, [(0, 0), (0.55, 1), (1, 0.6)], .easeOut)
        frame.glowScale = keyframes(glow, [(0, 0.75), (0.55, 1), (1, 1.04)], .easeOut)

        let star = progress(time, 0.44, 0.38)
        let pop = Curve.bezier(0.3, 0.9, 0.3, 1.2)
        frame.star = keyframes(star, [(0, 0), (0.6, 1), (1, 1)], pop)
        frame.starScale = keyframes(star, [(0, 0), (0.6, 1.2), (1, 1)], pop)
        frame.starTurn = keyframes(star, [(0, -90), (0.6, -8), (1, 0)], pop)

        let flare = progress(time, 0.48, 0.42)
        frame.flare = keyframes(flare, [(0, 0), (0.35, 1), (1, 0)], .easeOut)
        frame.flareScale = 0.4 + 1.2 * Curve.easeOut.value(flare)

        let out = Curve.bezier(0.4, 0, 0.7, 0.2).value(progress(time, exitAt, 0.26))
        frame.logo = 1 - out
        frame.logoScale = 1 + 0.14 * out
        frame.background = 1 - Curve.bezier(0.2, 0, 0.2, 1).value(progress(time, exitAt + 0.04, 0.3))
        return frame
    }

    static func reduced(at time: Double) -> IntroFrame {
        var frame = IntroFrame()
        let out = Curve.easeOut.value(progress(time, reducedExitAt, reducedExit))
        frame.logo = 1 - out
        frame.background = 1 - out
        return frame
    }

    private static func progress(_ time: Double, _ delay: Double, _ duration: Double) -> Double {
        min(max((time - delay) / duration, 0), 1)
    }

    /// CSS keyframes: the timing curve applies to each segment.
    private static func keyframes(_ progress: Double, _ stops: [(Double, Double)], _ curve: Curve) -> Double {
        for (lower, upper) in zip(stops, stops.dropFirst()) where progress <= upper.0 {
            let local = (progress - lower.0) / (upper.0 - lower.0)
            return lower.1 + (upper.1 - lower.1) * curve.value(local)
        }
        return stops.last?.1 ?? 0
    }
}

/// A CSS cubic-bezier timing function.
private struct Curve {
    let x1, y1, x2, y2: Double

    static let easeOut = Curve(x1: 0, y1: 0, x2: 0.58, y2: 1)

    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Curve {
        Curve(x1: x1, y1: y1, x2: x2, y2: y2)
    }

    func value(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        // Solve x(t) = x by bisection (monotonic for 0 <= x1, x2 <= 1), then return y(t).
        var low = 0.0
        var high = 1.0
        var param = x
        for _ in 0 ..< 24 {
            if Self.component(param, x1, x2) < x {
                low = param
            } else {
                high = param
            }
            param = (low + high) / 2
        }
        return Self.component(param, y1, y2)
    }

    private static func component(_ param: Double, _ p1: Double, _ p2: Double) -> Double {
        let rest = 1 - param
        return 3 * rest * rest * param * p1 + 3 * rest * param * param * p2 + param * param * param
    }
}

/// Draws the mark in the brand's 100-unit box (CrescentO.svelte, the launcher foreground).
private enum IntroDrawing {
    static let center = CGPoint(x: 48.2, y: 51.8)
    static let starCenter = CGPoint(x: 75.42, y: 24.58)

    static let ring: Path = {
        var path = Path()
        path.addEllipse(in: CGRect(x: 19.2, y: 22.8, width: 58, height: 58))
        path.addEllipse(in: CGRect(x: 32, y: 26.4, width: 41.6, height: 41.6))
        return path
    }()

    static let star: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 75.42, y: 16.38))
        path.addCurve(
            to: CGPoint(x: 83.62, y: 24.58),
            control1: CGPoint(x: 76.74, y: 23.26),
            control2: CGPoint(x: 76.74, y: 23.26)
        )
        path.addCurve(
            to: CGPoint(x: 75.42, y: 32.78),
            control1: CGPoint(x: 76.74, y: 25.89),
            control2: CGPoint(x: 76.74, y: 25.89)
        )
        path.addCurve(
            to: CGPoint(x: 67.22, y: 24.58),
            control1: CGPoint(x: 74.11, y: 25.89),
            control2: CGPoint(x: 74.11, y: 25.89)
        )
        path.addCurve(
            to: CGPoint(x: 75.42, y: 16.38),
            control1: CGPoint(x: 74.11, y: 23.26),
            control2: CGPoint(x: 74.11, y: 23.26)
        )
        path.closeSubpath()
        return path
    }()

    /// The circle the sweep follows, starting at the ring's thin top-right tip and running clockwise.
    static let sweepCircle: Path = {
        let path = Path(ellipseIn: CGRect(x: center.x - 21.5, y: center.y - 21.5, width: 43, height: 43))
        return path.applying(around(center, CGAffineTransform(rotationAngle: -.pi / 4)))
    }()

    static func draw(_ frame: IntroFrame, light: Bool, in context: inout GraphicsContext, size: CGSize) {
        context.scaleBy(x: size.width / 100, y: size.height / 100)
        context.opacity = frame.logo
        context.concatenate(around(center, CGAffineTransform(scaleX: frame.logoScale, y: frame.logoScale)))
        drawGlow(frame, color: light ? Color(hex: 0x3436A0) : YorinColors.moon, in: &context)
        drawRing(frame, color: light ? YorinColors.primary : YorinColors.moon, ghost: light ? 0.1 : 0.14, in: &context)
        drawStar(frame, color: light ? Color(hex: 0xF2A54E) : YorinColors.accent, in: &context)
    }

    /// The bloom: a soft halo just outside the ring.
    private static func drawGlow(_ frame: IntroFrame, color glowColor: Color, in context: inout GraphicsContext) {
        context.drawLayer { layer in
            layer.opacity = frame.glow
            layer.concatenate(around(center, CGAffineTransform(scaleX: frame.glowScale, y: frame.glowScale)))
            let gradient = Gradient(stops: [
                .init(color: glowColor.opacity(0), location: 0.4),
                .init(color: glowColor.opacity(0.2), location: 0.62),
                .init(color: glowColor.opacity(0.06), location: 0.8),
                .init(color: glowColor.opacity(0), location: 1),
            ])
            let bounds = CGRect(x: center.x - 46, y: center.y - 46, width: 92, height: 92)
            layer.fill(
                Path(ellipseIn: bounds),
                with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: 46)
            )
        }
    }

    /// The ring: its faint track, then the crescent revealed by the sweep.
    private static func drawRing(
        _ frame: IntroFrame,
        color moon: Color,
        ghost: Double,
        in context: inout GraphicsContext
    ) {
        context.drawLayer { layer in
            let turn = CGAffineTransform(rotationAngle: frame.turn * .pi / 180)
                .scaledBy(x: frame.markScale, y: frame.markScale)
            layer.concatenate(around(center, turn))
            layer.fill(ring, with: .color(moon.opacity(ghost)), style: FillStyle(eoFill: true))
            guard frame.sweep > 0 else { return }
            let reveal = sweepCircle.trimmedPath(from: 0, to: frame.sweep)
                .strokedPath(StrokeStyle(lineWidth: 17))
            layer.clip(to: reveal)
            layer.fill(ring, with: .color(moon), style: FillStyle(eoFill: true))
        }
    }

    /// The star's flare and the star.
    private static func drawStar(_ frame: IntroFrame, color starColor: Color, in context: inout GraphicsContext) {
        if frame.flare > 0 {
            context.drawLayer { layer in
                layer.opacity = frame.flare
                layer.concatenate(around(starCenter, CGAffineTransform(scaleX: frame.flareScale, y: frame.flareScale)))
                let gradient = Gradient(colors: [starColor.opacity(0.55), starColor.opacity(0)])
                let bounds = CGRect(x: starCenter.x - 16, y: starCenter.y - 16, width: 32, height: 32)
                layer.fill(
                    Path(ellipseIn: bounds),
                    with: .radialGradient(gradient, center: starCenter, startRadius: 0, endRadius: 16)
                )
            }
        }
        context.drawLayer { layer in
            layer.opacity = frame.star
            let pop = CGAffineTransform(rotationAngle: frame.starTurn * .pi / 180)
                .scaledBy(x: frame.starScale, y: frame.starScale)
            layer.concatenate(around(starCenter, pop))
            layer.fill(star, with: .color(starColor))
        }
    }

    /// `transform` applied about `point` instead of the origin.
    static func around(_ point: CGPoint, _ transform: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(translationX: -point.x, y: -point.y)
            .concatenating(transform)
            .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
    }
}
