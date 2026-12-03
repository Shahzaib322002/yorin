import SwiftUI
import UIKit

/// A zoomable reader view that double taps reach through `ReaderZoom.view(at:)`.
@MainActor
protocol ReaderZoomable: UIView {
    /// J2K's double tap: zoom in around `point` (window coordinates), or back out when zoomed.
    func toggleZoom(atWindowPoint point: CGPoint)
    var isZoomed: Bool { get }
}

@MainActor
enum ReaderZoom {
    /// The zoomable view under a point of the window, found the way UIKit delivers touches.
    static func view(at point: CGPoint) -> ReaderZoomable? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        var view = window?.hitTest(point, with: nil)
        while let current = view {
            if let zoomable = current as? ReaderZoomable {
                return zoomable
            }
            view = current.superview
        }
        return nil
    }

    /// Runs a zoom change over `duration` (none for J2K's "no animation").
    static func animate(_ duration: TimeInterval, _ change: @escaping () -> Void) {
        guard duration > 0 else {
            change()
            return
        }
        UIView.animate(
            withDuration: duration * 0.6,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
            animations: change
        )
    }
}

// MARK: Paged

/// One page of the paged viewer, as J2K's `SubsamplingScaleImageView`: laid out for the scale
/// type, opened at the zoom start position, pinch zoomed up to five times and double tapped to
/// twice. Inside the page controller, a swipe pans the zoomed page until its edge and turns the
/// page past it, UIKit's nested scrolling doing what J2K's pager does by hand. Two images make
/// a double page spread, laid side by side at the same height and zoomed as one.
final class PageZoomView: UIScrollView, UIScrollViewDelegate, ReaderZoomable {
    /// Holds the page images; it is what zooms.
    private let imageView = UIView()
    private(set) var imageViews: [UIImageView] = []
    /// Drawing the filtered images, off the main thread.
    private var filtering: Task<Void, Never>?
    private var configuredSize: CGSize = .zero
    private var needsConfigure = true

    /// Left to right on screen.
    var images: [UIImage] = [] {
        didSet {
            if !images.elementsEqual(oldValue, by: ===) {
                needsConfigure = true
                setNeedsLayout()
                panelInputsChanged()
            }
        }
    }

    /// Panel by panel reading (`PanelReading.swift`); nil reads the page whole.
    var panelReading: PanelReadingOptions? {
        didSet {
            if panelReading != oldValue {
                panelInputsChanged()
            }
        }
    }

    var panels = PanelPlayback()

    var display = ReaderDisplay() {
        didSet {
            if display != oldValue {
                needsConfigure = true
                setNeedsLayout()
            }
        }
    }

    var doubleTapDuration: TimeInterval = 0.5

    /// J2K's grayscale, inverted colours and colour filter, drawn into the images shown.
    var filters = ReaderFilterConfig() {
        didSet {
            if filters != oldValue {
                applyFilters()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = ZoomMath.pageMaxScale
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if needsConfigure || bounds.size != configuredSize {
            configure()
            panels.index = nil
        }
        detectPanelsIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A page turned away from mid-way through its panels opens whole when it comes back.
        if window == nil {
            leavePanels()
        }
    }

    /// Lays the page out at its base size and start position, unzoomed.
    private func configure() {
        guard bounds.width > 0, bounds.height > 0, !images.isEmpty else { return }
        needsConfigure = false
        configuredSize = bounds.size
        zoomScale = 1
        imageView.transform = .identity
        let sizes = images.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) }
        let base = ZoomMath.baseSize(
            pixels: ZoomMath.spreadSize(sizes),
            viewport: bounds.size,
            scaleType: display.scaleType,
            displayScale: traitCollection.displayScale
        )
        imageView.frame = CGRect(origin: .zero, size: base)
        layOutImages(sizes: sizes, in: base)
        applyFilters()
        contentSize = base
        centerContent()
        contentOffset = ZoomMath.startOffset(content: base, viewport: bounds.size, start: display.zoomStart)
    }

    /// One image view per page, side by side across `base`.
    private func layOutImages(sizes: [CGSize], in base: CGSize) {
        while imageViews.count < images.count {
            let view = UIImageView()
            view.contentMode = .scaleToFill
            view.accessibilityIgnoresInvertColors = true
            imageView.addSubview(view)
            imageViews.append(view)
        }
        while imageViews.count > images.count {
            imageViews.removeLast().removeFromSuperview()
        }
        let spread = ZoomMath.spreadSize(sizes)
        var x: CGFloat = 0
        for (index, view) in imageViews.enumerated() {
            view.image = images[index]
            let size = sizes[index]
            let share = spread.width > 0 && size.height > 0 ? size.width * spread.height / size.height / spread
                .width : 0
            // The last page takes what is left, so rounding never leaves a seam.
            let width = index == images.count - 1 ? base.width - x : (base.width * share).rounded()
            view.frame = CGRect(x: x, y: 0, width: width, height: base.height)
            x += width
        }
    }

    /// Shows the images with the filters; while they are drawn the page stays hidden, so it never
    /// flashes unfiltered (a bright page when reading inverted at night).
    private func applyFilters() {
        filtering?.cancel()
        let originals = images
        let filters = filters
        guard filters.changesPages else {
            for (view, image) in zip(imageViews, originals) {
                view.image = image
            }
            imageView.alpha = 1
            return
        }
        imageView.alpha = 0
        filtering = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                originals.map { PageFilterRenderer.render($0, filters: filters) }
            }.value
            guard let self, !Task.isCancelled, filters == self.filters,
                  images.elementsEqual(originals, by: ===) else { return }
            for (view, image) in zip(imageViews, rendered) {
                view.image = image
            }
            imageView.alpha = 1
        }
    }

    private func centerContent() {
        let insets = ZoomMath.centeringInsets(content: contentSize, viewport: bounds.size)
        contentInset = UIEdgeInsets(
            top: insets.vertical,
            left: insets.horizontal,
            bottom: insets.vertical,
            right: insets.horizontal
        )
    }

    func viewForZooming(in _: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_: UIScrollView) {
        centerContent()
    }

    var isZoomed: Bool {
        zoomScale > minimumZoomScale + 0.01
    }

    func toggleZoom(atWindowPoint point: CGPoint) {
        guard !images.isEmpty else { return }
        // A double tap leaves the panel sequence; the next tap starts it again.
        panels.index = nil
        if isZoomed {
            ReaderZoom.animate(doubleTapDuration) { self.setZoomScale(self.minimumZoomScale, animated: false) }
        } else {
            let center = imageView.convert(point, from: nil)
            let rect = ZoomMath.zoomRect(around: center, viewport: bounds.size, scale: ZoomMath.doubleTapScale)
            ReaderZoom.animate(doubleTapDuration) { self.zoom(to: rect, animated: false) }
        }
    }

    private var horizontalRange: ClosedRange<CGFloat> {
        let lower = -contentInset.left
        return lower ... max(lower, contentSize.width - bounds.width + contentInset.right)
    }

    /// Whether the page can pan towards its right (or left) edge: J2K's `canPanRight`.
    func canPan(right: Bool) -> Bool {
        let range = horizontalRange
        return right ? contentOffset.x < range.upperBound - 0.5 : contentOffset.x > range.lowerBound + 0.5
    }

    /// Pans a screen's width towards the right (or left), J2K's `panRight`.
    func pan(right: Bool) {
        let x = ZoomMath.panOffset(
            current: contentOffset.x,
            viewport: bounds.width,
            range: horizontalRange,
            forward: right
        )
        setContentOffset(CGPoint(x: x, y: contentOffset.y), animated: true)
    }

    /// The page shown in the middle of the screen, for "navigate to pan".
    static func current() -> PageZoomView? {
        guard let bounds = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first?.bounds else { return nil }
        return ReaderZoom.view(at: CGPoint(x: bounds.midX, y: bounds.midY)) as? PageZoomView
    }
}

/// A page image in the paged viewer.
struct ZoomablePage: UIViewRepresentable {
    /// One page, or a double page spread left to right.
    let images: [UIImage]
    let display: ReaderDisplay
    let filters: ReaderFilterConfig
    let doubleTapDuration: TimeInterval
    var panelReading: PanelReadingOptions?

    func makeUIView(context _: Context) -> PageZoomView {
        PageZoomView(frame: .zero)
    }

    func updateUIView(_ view: PageZoomView, context _: Context) {
        view.display = display
        view.images = images
        view.panelReading = panelReading
        view.filters = filters
        view.doubleTapDuration = doubleTapDuration
    }
}

// MARK: Long strip

/// J2K's `WebtoonFrame`: the whole long strip zooms between one and three times. Pinches and double
/// taps zoom the strip as a picture of the screen; vertical drags still scroll the strip inside it
/// (its own scroll view, so fling limits and tap scrolling keep working) while sideways drags pan
/// the zoomed screen. A drag past the strip's start or end moves the zoomed screen instead, so its
/// edges can be reached.
final class StripZoomView: UIScrollView, UIScrollViewDelegate, ReaderZoomable {
    /// The strip's own scroll view.
    let inner: UIScrollView
    /// Holds the strip; it is what zooms, a picture of the screen.
    private let content = UIView()
    private var laidOutSize: CGSize = .zero
    var doubleTapDuration: TimeInterval = 0.5
    var onZoom: ((CGFloat) -> Void)?

    init(strip: UIScrollView) {
        inner = strip
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = ZoomMath.stripMaxScale
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        backgroundColor = .clear
        content.backgroundColor = .clear
        strip.frame = content.bounds
        strip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.addSubview(strip)
        addSubview(content)
        strip.panGestureRecognizer.addTarget(self, action: #selector(innerPanned))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize, bounds.width > 0 else { return }
        laidOutSize = bounds.size
        // A new screen size (rotation): start again unzoomed.
        zoomScale = 1
        content.transform = .identity
        content.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
        contentOffset = .zero
    }

    /// Follows drags of the strip's own scroll view, to hand overscroll at its ends to the zoom.
    @objc private func innerPanned() {
        guard isZoomed else { return }
        let insets = inner.adjustedContentInset
        let lower = -insets.top
        let upper = max(lower, inner.contentSize.height - inner.bounds.height + insets.bottom)
        let moved = ZoomMath.handoff(
            inner: inner.contentOffset.y,
            innerRange: lower ... upper,
            outer: contentOffset.y,
            outerMax: max(0, contentSize.height - bounds.height),
            scale: zoomScale
        )
        guard moved.outer != contentOffset.y else { return }
        contentOffset.y = moved.outer
        inner.contentOffset.y = moved.inner
    }

    func viewForZooming(in _: UIScrollView) -> UIView? {
        content
    }

    func scrollViewDidZoom(_: UIScrollView) {
        onZoom?(zoomScale)
    }

    var isZoomed: Bool {
        zoomScale > minimumZoomScale + 0.01
    }

    func toggleZoom(atWindowPoint point: CGPoint) {
        if isZoomed {
            ReaderZoom.animate(doubleTapDuration) { self.setZoomScale(1, animated: false) }
        } else {
            let center = content.convert(point, from: nil)
            let rect = ZoomMath.zoomRect(around: center, viewport: bounds.size, scale: ZoomMath.doubleTapScale)
            ReaderZoom.animate(doubleTapDuration) { self.zoom(to: rect, animated: false) }
        }
    }
}
