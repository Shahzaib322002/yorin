import Observation
import QuartzCore
import UIKit

/// Auto-scroll's speeds: levels for the long strip, seconds between pages for the paged viewer.
enum AutoScrollSpeed {
    static let levels = 1 ... 10
    static let defaultLevel = 4
    static let intervals = 2 ... 30
    static let defaultInterval = 8
    /// The slowest level's speed, in points a second on screen.
    static let slowest: CGFloat = 20
    /// Each level is this much faster than the one before.
    static let factor: CGFloat = 1.35

    static func clampedLevel(_ level: Int) -> Int {
        min(max(level, levels.lowerBound), levels.upperBound)
    }

    static func clampedInterval(_ seconds: Int) -> Int {
        min(max(seconds, intervals.lowerBound), intervals.upperBound)
    }

    /// The long strip's speed on screen for a level: from 20 to about 300 points a second.
    static func pointsPerSecond(level: Int) -> CGFloat {
        slowest * pow(factor, CGFloat(clampedLevel(level) - 1))
    }

    /// How far the strip's own content moves in `duration`: zoomed in, the content moves less so
    /// the page still passes the screen at the same speed.
    static func distance(level: Int, duration: TimeInterval, zoom: CGFloat) -> CGFloat {
        guard duration > 0 else { return 0 }
        return pointsPerSecond(level: level) * CGFloat(duration) / max(zoom, 1)
    }

    /// Splits `pending` into what can be scrolled now, whole device pixels, and what carries over,
    /// so slow speeds still move rather than rounding away every frame.
    static func step(pending: CGFloat, displayScale: CGFloat) -> (step: CGFloat, rest: CGFloat) {
        let scale = max(displayScale, 1)
        let step = (pending * scale).rounded(.down) / scale
        return (step, pending - step)
    }

    /// Readable speed for the controls.
    static func title(level: Int) -> String {
        "\(Int(pointsPerSecond(level: level).rounded())) pt/s"
    }
}

/// Auto-scroll: the long strip moves on its own, driven by the display's refresh, or the paged
/// viewer turns its pages every few seconds. It stops when the reader is touched or covered (the
/// menu, settings, another chapter opened, the app leaving), and goes on when its control is
/// tapped again. In the long strip it carries on into the next chapter, waiting at the end while
/// that chapter loads.
@MainActor
@Observable
final class ReaderAutoScroll {
    private(set) var isRunning = false

    /// The long strip, when the reader shows it.
    @ObservationIgnored var strip: StripScroller?
    /// Turns the paged viewer to its next page; false when there is none.
    @ObservationIgnored var turnPage: () -> Bool = { false }
    /// The series being read, whose own speed (if it has one) the long strip scrolls at.
    @ObservationIgnored var mangaID: Int64?
    /// Whether more of the strip may still come (the next chapter loading) once at its end.
    @ObservationIgnored var moreToCome: () -> Bool = { false }

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval?
    @ObservationIgnored private var pending: CGFloat = 0
    @ObservationIgnored private var pageTimer: Task<Void, Never>?
    @ObservationIgnored private weak var touchedView: UIScrollView?
    @ObservationIgnored private let touches = TouchDownRecognizer()

    init() {
        touches.onTouch = { [weak self] in self?.pause() }
    }

    func toggle(webtoon: Bool) {
        if isRunning {
            pause()
        } else {
            start(webtoon: webtoon)
        }
    }

    func start(webtoon: Bool) {
        pause()
        isRunning = true
        Haptics.play(.toggle)
        if webtoon {
            startScrolling()
        } else {
            schedulePageTurn()
        }
    }

    func pause() {
        guard isRunning else { return }
        isRunning = false
        link?.invalidate()
        link = nil
        lastTimestamp = nil
        pending = 0
        pageTimer?.cancel()
        pageTimer = nil
    }

    /// A page was shown (turned by hand or by the timer): the next turn waits a full interval.
    func pageShown() {
        guard isRunning, link == nil else { return }
        schedulePageTurn()
    }

    // MARK: Long strip

    private func startScrolling() {
        guard let scrollView = strip?.scrollView else {
            pause()
            return
        }
        if touchedView !== scrollView {
            touchedView?.removeGestureRecognizer(touches)
            scrollView.addGestureRecognizer(touches)
            touchedView = scrollView
        }
        let link = CADisplayLink(target: DisplayLinkTarget { [weak self] in self?.tick($0) }, selector: #selector(
            DisplayLinkTarget.tick(_:)
        ))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func tick(_ link: CADisplayLink) {
        guard let scrollView = strip?.scrollView, scrollView.window != nil else {
            pause()
            return
        }
        defer { lastTimestamp = link.timestamp }
        // A drag, fling or zoom under way is the reader's hand: stop.
        if scrollView.isDragging || scrollView.isDecelerating {
            pause()
            return
        }
        guard let last = lastTimestamp else { return }
        // Long gaps (a hitch, the app coming back) don't jump the strip.
        let duration = min(link.timestamp - last, 0.1)
        pending += AutoScrollSpeed.distance(
            level: ReaderSettings.shared.autoScrollSpeed(for: mangaID),
            duration: duration,
            zoom: strip?.zoomScale ?? 1
        )
        let split = AutoScrollSpeed.step(pending: pending, displayScale: scrollView.traitCollection.displayScale)
        guard split.step > 0 else { return }
        pending = split.rest
        let insets = scrollView.adjustedContentInset
        let end = max(-insets.top, scrollView.contentSize.height - scrollView.bounds.height + insets.bottom)
        let offset = scrollView.contentOffset.y
        guard offset < end - 0.5 else {
            // At the end: wait for the next chapter, or stop when there is none.
            pending = 0
            if !moreToCome() {
                pause()
            }
            return
        }
        // Set directly, as the strip's own scrolling does, so its reports and loading follow.
        scrollView.contentOffset.y = min(offset + split.step, end)
    }

    // MARK: Paged

    private func schedulePageTurn() {
        pageTimer?.cancel()
        let interval = ReaderSettings.shared.autoPageInterval
        pageTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self, isRunning else { return }
            if turnPage() {
                schedulePageTurn()
            } else {
                pause()
            }
        }
    }
}

/// CADisplayLink holds its target strongly; this one only calls back.
private final class DisplayLinkTarget: NSObject {
    let action: @MainActor (CADisplayLink) -> Void

    init(_ action: @escaping @MainActor (CADisplayLink) -> Void) {
        self.action = action
    }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        action(link)
    }
}

/// Says when a finger lands on the strip, without taking part in any gesture.
private final class TouchDownRecognizer: UIGestureRecognizer {
    var onTouch: () -> Void = {}

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        onTouch()
        state = .failed
    }

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }
}
