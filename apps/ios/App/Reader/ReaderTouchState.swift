import MangaCore
import SwiftUI
import UIKit

/// What the reader's pages were doing when the finger came down, and how far a drag on them
/// goes. A tap that stops a fling must not also open the menu or turn the page, and by the
/// time SwiftUI's tap ends the scroll view has already stopped, so this is read when the
/// touch begins, before any recogniser sees it.
@MainActor
final class ReaderTouchState: NSObject, UIGestureRecognizerDelegate {
    /// The scroll view that moves the pages (the strip, or the page controller's own).
    var scrollView: () -> UIScrollView? = { nil }
    /// Set by the paged viewer; the strip uses its `StripScroller`.
    weak var pagedScrollView: UIScrollView?
    /// True when the scroll view was dragging or decelerating as the latest touch began.
    private(set) var wasScrolling = false
    /// Called once per touch, with the distance, when the pages are dragged past a point.
    var onDrag: (Double) -> Void = { _ in }

    private let recognizer = ReaderTouchRecognizer()
    private var start: CGPoint?
    private var reported = false

    override init() {
        super.init()
        recognizer.delegate = self
        recognizer.owner = self
    }

    func attach(to window: UIWindow?) {
        guard recognizer.view !== window else { return }
        recognizer.view?.removeGestureRecognizer(recognizer)
        window?.addGestureRecognizer(recognizer)
    }

    func detach() {
        recognizer.view?.removeGestureRecognizer(recognizer)
    }

    /// Asked as the touch lands, before any recogniser's touchesBegan: the scroll view still
    /// knows it was moving.
    nonisolated func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated {
            let view = scrollView()
            wasScrolling = view.map { $0.isDragging || $0.isDecelerating } ?? false
            start = touch.location(in: nil)
            reported = false
        }
        return true
    }

    fileprivate func moved(to point: CGPoint) {
        guard !reported, let start, let view = scrollView(), view.isDragging else { return }
        let distance = hypot(point.x - start.x, point.y - start.y)
        if distance > ReaderTapDecision.dragHideThreshold {
            reported = true
            onDrag(distance)
        }
    }
}

/// Watches touches on the window without taking part in any gesture.
private final class ReaderTouchRecognizer: UIGestureRecognizer {
    weak var owner: ReaderTouchState?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = touches.first else { return }
        let point = touch.location(in: nil)
        MainActor.assumeIsolated { owner?.moved(to: point) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = .failed
    }

    override func canPrevent(_: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
        false
    }
}

/// Puts a `ReaderTouchState` on the window the reader is in.
struct ReaderTouchProbe: UIViewRepresentable {
    let state: ReaderTouchState

    func makeUIView(context _: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.state = state
        return view
    }

    func updateUIView(_ view: ProbeView, context _: Context) {
        view.state = state
    }

    final class ProbeView: UIView {
        var state: ReaderTouchState?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window {
                MainActor.assumeIsolated { state?.attach(to: window) }
            } else {
                MainActor.assumeIsolated { state?.detach() }
            }
        }
    }
}
