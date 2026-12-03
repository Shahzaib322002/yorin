#if DEBUG
    import QuartzCore
    import UIKit

    /// Frame pacing of the long strip while it scrolls, for comparing changes on the simulator
    /// (where the system's hitch metrics are not available): debug builds only, with
    /// `-uitest-frame-stats`. Counts the frames shown while the strip is dragged or decelerating,
    /// the late ones (hitches) and the time lost to them, and writes a summary to
    /// `Library/Caches/strip-frame-stats.txt` in the app's container.
    @MainActor
    final class StripFrameMonitor: NSObject {
        static let argument = "-uitest-frame-stats"
        private static var shared: StripFrameMonitor?

        private weak var scroller: StripScroller?
        private var link: CADisplayLink?
        private var last: CFTimeInterval?
        private var frames = 0
        private var hitches = 0
        private var scrolling: CFTimeInterval = 0
        private var lost: CFTimeInterval = 0
        private var worst: CFTimeInterval = 0
        private var written = Date.distantPast

        static func startIfRequested(scroller: StripScroller) {
            guard ProcessInfo.processInfo.arguments.contains(argument), shared == nil else { return }
            let monitor = StripFrameMonitor()
            monitor.scroller = scroller
            let link = CADisplayLink(target: monitor, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            monitor.link = link
            shared = monitor
        }

        @objc private func tick(_ link: CADisplayLink) {
            defer { last = link.timestamp }
            guard let scrollView = scroller?.scrollView, scrollView.isDragging || scrollView.isDecelerating,
                  let last else { return }
            let interval = link.timestamp - last
            let expected = link.duration > 0 ? link.duration : 1.0 / 60
            frames += 1
            scrolling += interval
            // Late by more than half a frame: a hitch.
            if interval > expected * 1.5 {
                hitches += 1
                lost += interval - expected
            }
            worst = max(worst, interval)
            if Date().timeIntervalSince(written) > 1 {
                write()
            }
        }

        private func write() {
            written = Date()
            let ratio = scrolling > 0 ? lost / scrolling * 1000 : 0
            let summary = String(
                format: "frames %d hitches %d hitch-time %.1f ms/s worst %.1f ms scrolling %.2f s\n",
                frames, hitches, ratio, worst * 1000, scrolling
            )
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
                return
            }
            try? summary.write(
                to: caches.appendingPathComponent("strip-frame-stats.txt"),
                atomically: true,
                encoding: .utf8
            )
        }
    }
#endif
