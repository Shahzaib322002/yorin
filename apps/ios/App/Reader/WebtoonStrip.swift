import SwiftUI
import UIKit

/// Long strip (webtoon) and continuous vertical: pages stacked, full width, as J2K's
/// RecyclerView-based `WebtoonViewer`. A `UICollectionView` lays the items out at heights known up
/// front (the page's shape once seen, a fixed placeholder before), so nothing is estimated; a page
/// loading above the screen pushes the content above it rather than what is being read. The
/// current page is the one crossing the upper third of the screen. Flings are capped and stop at
/// chapter transitions whose next chapter is not in the strip yet, worked out from the layout as
/// it is at that moment. Very tall pages are cut into slices (`StripSlicing`). The whole strip
/// zooms inside `StripZoomView`.
struct WebtoonViewer: UIViewRepresentable {
    let model: ReaderModel
    /// Points between pages.
    let gap: CGFloat
    /// Percent of the width on each side.
    let sidePadding: Int
    let scroller: StripScroller
    @Binding var position: String?

    @Environment(\.palette) private var palette

    func makeCoordinator() -> WebtoonStrip {
        WebtoonStrip(model: model, scroller: scroller)
    }

    func makeUIView(context: Context) -> StripZoomView {
        let view = StripZoomView(strip: context.coordinator.collectionView)
        let scroller = scroller
        view.onZoom = { scroller.zoomScale = $0 }
        return view
    }

    func updateUIView(_ view: StripZoomView, context: Context) {
        view.doubleTapDuration = ReaderSettings.shared.doubleTapSpeed.duration
        let strip = context.coordinator
        let binding = $position
        strip.report = { binding.wrappedValue = $0 }
        strip.update(gap: gap, sidePadding: CGFloat(sidePadding) / 100, palette: palette) {
            strip.show(position)
        }
    }
}

/// One cell of the strip: a whole item, or a slice of a very tall page.
struct StripEntry {
    let item: ReaderItem
    /// The band of the page shown, with the page's height, when the page is sliced.
    let slice: StripSlice?

    var id: String {
        slice.map { "\(item.id)#\($0.index)" } ?? item.id
    }
}

struct StripSlice: Equatable {
    let index: Int
    let band: ClosedRange<CGFloat>
    let pageHeight: CGFloat
}

/// The long strip's collection view, its layout and what it reports to the reader. Positions,
/// anchors and the current page are worked out over the items (pages and transitions); the
/// collection view's cells are the items' pieces, a sliced page's slices lying end to end.
@MainActor
final class WebtoonStrip: NSObject, UICollectionViewDataSource, UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching {
    let collectionView: StripCollectionView
    private let layout = StripCollectionLayout()
    private let model: ReaderModel
    private let scroller: StripScroller
    /// Hands the reader the item now being read.
    var report: (String) -> Void = { _ in }

    /// The items as the strip knows them.
    private var items: [ReaderItem] = []
    /// The cells as the collection view knows them.
    private var entries: [StripEntry] = []
    /// The items' spans down the strip (a sliced page's slices together).
    private var spans: [ClosedRange<CGFloat>] = []
    private var gap: CGFloat = 0
    private var sidePadding: CGFloat = 0
    private var palette = AppTheme.tachiyomi.palette(dark: true)
    /// The position the reader asked for last.
    private var requested: String?
    /// The position the reader already has: the item last reported or jumped to. A position
    /// that differs is a jump (the slider, a chapter opening, resuming).
    private var known: String?
    /// A jump waiting for the strip to be laid out.
    private var pendingJump: String?
    /// A report held back while SwiftUI updates the strip; positions arriving meanwhile are stale.
    private var deferredReport: String?
    private var updating = false
    private var currentIndex: Int?

    /// Pages and slices: UIKit cells (`StripPageCell`).
    private lazy var pageRegistration = UICollectionView
        .CellRegistration<StripPageCell, StripEntry> { [unowned self] cell, _, entry in
            cell.show(entry, model: model, palette: palette, displayScale: displayScale)
        }

    /// Chapter transitions: SwiftUI cards.
    private lazy var transitionRegistration = UICollectionView
        .CellRegistration<UICollectionViewCell, StripEntry> { [unowned self] cell, _, entry in
            guard case let .transition(from, to) = entry.item else { return }
            let model = model
            let palette = palette
            cell.contentConfiguration = UIHostingConfiguration {
                StripTransitionCard(model: model, from: from, to: to)
                    // It fills its cell whatever the screen's safe area.
                    .ignoresSafeArea()
                    .environment(\.palette, palette)
                    .tint(palette.primary)
                    // Reused cells start afresh for each item.
                    .id(entry.id)
            }
            .margins(.all, 0)
        }

    private var displayScale: CGFloat {
        let scale = collectionView.traitCollection.displayScale
        return scale > 0 ? scale : 3
    }

    init(model: ReaderModel, scroller: StripScroller) {
        self.model = model
        self.scroller = scroller
        collectionView = StripCollectionView(frame: .zero, collectionViewLayout: layout)
        super.init()
        // UIKit wants the registration made before cells are asked for, not while.
        _ = pageRegistration
        _ = transitionRegistration
        collectionView.backgroundColor = .clear
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsVerticalScrollIndicator = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceVertical = true
        // The status bar is hidden while reading; a tap on it must not throw the reader to the start.
        collectionView.scrollsToTop = false
        collectionView.dataSource = self
        collectionView.prefetchDataSource = self
        collectionView.delegate = self
        collectionView.resized = { [unowned self] in relayout(keeping: anchor()) }
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.45
        press.cancelsTouchesInView = false
        collectionView.addGestureRecognizer(press)
        scroller.scrollView = collectionView
        modelChanged()
    }

    // MARK: Reader

    /// Takes the reader's settings, then `then` (showing the position) with reports held back.
    func update(gap: CGFloat, sidePadding: CGFloat, palette: Palette, then: () -> Void) {
        updating = true
        defer { updating = false }
        if palette != self.palette {
            self.palette = palette
            collectionView.reconfigureItems(at: collectionView.indexPathsForVisibleItems)
        }
        if gap != self.gap || sidePadding != self.sidePadding {
            self.gap = gap
            self.sidePadding = sidePadding
            relayout(keeping: anchor())
        }
        then()
    }

    /// Scrolls to the reader's position when it is a jump rather than what scrolling reported.
    func show(_ id: String?) {
        requested = id
        guard deferredReport == nil, let id, id != known else { return }
        pendingJump = id
        applyPendingJump()
    }

    // MARK: Model

    /// Follows the items and every page's shape, applying changes once the model has made them.
    private func observe() {
        let model = model
        withObservationTracking {
            let crop = Self.cropsBorders(model)
            for item in model.items {
                if case let .page(page) = item {
                    _ = page.displayAspectRatio(cropped: crop)
                }
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.modelChanged() }
        }
    }

    private func modelChanged() {
        syncItems()
        observe()
    }

    private static func cropsBorders(_ model: ReaderModel) -> Bool {
        ReaderSettings.shared.display(for: model.seriesFlags, mode: model.readingMode).cropBorders
    }

    /// Next chapters are appended without moving what is on screen; anything else (another
    /// chapter opened from scratch) starts the strip again at the reader's position.
    private func syncItems() {
        let ids = model.items.map(\.id)
        let old = items.map(\.id)
        if ids == old || (!old.isEmpty && ids.starts(with: old)) {
            let anchor = anchor()
            items = model.items
            relayout(keeping: anchor)
            return
        }
        items = model.items
        entries = []
        spans = []
        layout.frames = []
        currentIndex = nil
        known = nil
        // At the reader's position when it is in the new items, else at the top until the
        // reader says where to go.
        pendingJump = ids.contains { $0 == requested } ? requested : nil
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
        relayout(keeping: nil)
    }

    // MARK: Layout

    private struct Plan {
        var spans: [ClosedRange<CGFloat>] = []
        var entries: [StripEntry] = []
        var frames: [CGRect] = []
    }

    /// The items' spans, and the cells' entries and frames, for the current width and settings.
    private func plan() -> Plan {
        let width = collectionView.bounds.width
        let viewport = collectionView.bounds.height
        guard width > 0, viewport > 0 else { return Plan() }
        let inset = (width * sidePadding).rounded()
        let contentWidth = width - 2 * inset
        let crop = Self.cropsBorders(model)
        var sliceable: [Bool] = []
        let heights = items.map { item -> CGFloat in
            switch item {
            case let .page(page):
                let ratio = page.displayAspectRatio(cropped: crop)
                sliceable.append(ratio != nil)
                return StripScrolling.pageHeight(aspectRatio: ratio, width: contentWidth, placeholder: viewport)
            case .transition:
                sliceable.append(false)
                return StripTransitionCard.height
            }
        }
        let spans = StripScrolling.spans(heights: heights, gap: gap)
        let pieces = StripSlicing.pieces(spans: spans, sliceable: sliceable, viewport: viewport)
        let entries = pieces.map { piece in
            let span = spans[piece.item]
            return StripEntry(
                item: items[piece.item],
                slice: piece.sliceCount > 1
                    ? StripSlice(index: piece.slice, band: piece.band, pageHeight: span.upperBound - span.lowerBound)
                    : nil
            )
        }
        let frames = pieces.map {
            CGRect(
                x: inset,
                y: $0.span.lowerBound,
                width: contentWidth,
                height: $0.span.upperBound - $0.span.lowerBound
            )
        }
        return Plan(spans: spans, entries: entries, frames: frames)
    }

    private func anchor() -> (index: Int, distance: CGFloat)? {
        StripScrolling.anchor(
            offset: collectionView.contentOffset.y,
            viewport: collectionView.bounds.height,
            spans: spans
        )
    }

    /// Lays the items out again (items added, a page's shape became known, a setting or the
    /// screen size changed), keeping `anchor` where it is on screen. Cells that came or went (a
    /// chapter appended, a tall page sliced) are inserted and removed without animation.
    private func relayout(keeping anchor: (index: Int, distance: CGFloat)?) {
        let plan = plan()
        spans = plan.spans
        let old = entries.map(\.id)
        let new = plan.entries.map(\.id)
        // Asked before the entries change: a collection view yet to load counts the old ones.
        let shown = old != new ? collectionView.numberOfItems(inSection: 0) : old.count
        entries = plan.entries
        if old != new {
            layout.frames = plan.frames
            if shown == old.count {
                var removed: [IndexPath] = []
                var inserted: [IndexPath] = []
                for change in new.difference(from: old) {
                    switch change {
                    case let .remove(offset, _, _): removed.append(IndexPath(item: offset, section: 0))
                    case let .insert(offset, _, _): inserted.append(IndexPath(item: offset, section: 0))
                    }
                }
                UIView.performWithoutAnimation {
                    collectionView.performBatchUpdates {
                        collectionView.deleteItems(at: removed)
                        collectionView.insertItems(at: inserted)
                    }
                }
            } else {
                collectionView.reloadData()
            }
            restore(anchor)
        } else if plan.frames != layout.frames {
            layout.frames = plan.frames
            restore(anchor)
        }
        applyPendingJump()
        updateCurrent()
    }

    private func restore(_ anchor: (index: Int, distance: CGFloat)?) {
        guard pendingJump == nil, let anchor,
              let offset = StripScrolling.compensatedOffset(anchor: anchor, spans: spans),
              abs(offset - collectionView.contentOffset.y) > 0.25 else { return }
        // Set directly, so a fling or drag under way carries on from there.
        collectionView.contentOffset.y = offset
    }

    private func applyPendingJump() {
        guard let id = pendingJump, collectionView.bounds.height > 0, spans.count == items.count,
              let index = items.firstIndex(where: { $0.id == id }) else { return }
        pendingJump = nil
        known = id
        let offset = StripScrolling.jumpOffset(to: index, spans: spans, viewport: collectionView.bounds.height)
        // Not animated: this also stops a fling under way.
        collectionView.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        currentIndex = nil
        updateCurrent(reporting: false)
    }

    /// Works out the item being read, and tells the reader when it changes.
    private func updateCurrent(reporting: Bool = true) {
        let offset = collectionView.contentOffset.y
        guard let index = StripScrolling.currentIndex(
            offset: offset,
            viewport: collectionView.bounds.height,
            spans: spans
        ), items.indices.contains(index), spans.indices.contains(index) else { return }
        let span = spans[index]
        // On screen, full width (with the side padding), as screenshots measure it.
        scroller.current = (
            items[index].id,
            CGRect(
                x: 0,
                y: span.lowerBound - offset,
                width: collectionView.bounds.width,
                height: span.upperBound - span.lowerBound
            )
        )
        guard index != currentIndex else { return }
        currentIndex = index
        let id = items[index].id
        guard reporting, pendingJump == nil, id != known else { return }
        known = id
        if updating {
            deferredReport = id
            Task { @MainActor in
                self.deferredReport = nil
                self.report(id)
            }
        } else {
            report(id)
        }
    }

    // MARK: Collection view

    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        entries.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let entry = entries[indexPath.item]
        if case .transition = entry.item {
            return collectionView.dequeueConfiguredReusableCell(
                using: transitionRegistration,
                for: indexPath,
                item: entry
            )
        }
        return collectionView.dequeueConfiguredReusableCell(using: pageRegistration, for: indexPath, item: entry)
    }

    /// Pages and slices about to scroll in get their bitmaps made off the main thread
    /// (`StripPageRender`), so showing them does not wait for or copy anything.
    func collectionView(_: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths where entries.indices.contains(indexPath.item) {
            let width = (layout.layoutAttributesForItem(at: indexPath)?.frame.width ?? 0) * displayScale
            StripPageRender.prefetch(entries[indexPath.item], model: model, pixelWidth: width.rounded())
        }
    }

    func scrollViewDidScroll(_: UIScrollView) {
        updateCurrent()
    }

    /// Caps flings (see `StripScrolling.flingTarget`), with the transitions where they are now. A
    /// transition whose next chapter is already in the strip lets a fling run on into it, so
    /// reading carries straight on into the next chapter.
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        guard velocity.y != 0 else { return }
        let transitions = items.indices.compactMap { index -> ClosedRange<CGFloat>? in
            guard case let .transition(_, next) = items[index], spans.indices.contains(index) else { return nil }
            if let next, model.isLoaded(next) {
                return nil
            }
            return spans[index]
        }
        targetContentOffset.pointee.y = StripScrolling.flingTarget(
            offset: scrollView.contentOffset.y,
            proposed: targetContentOffset.pointee.y,
            viewport: scrollView.bounds.height,
            transitions: transitions
        )
    }

    /// J2K's long tap on a page (share, save, screenshots).
    @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let indexPath = collectionView.indexPathForItem(at: gesture.location(in: collectionView)),
              entries.indices.contains(indexPath.item),
              case let .page(page) = entries[indexPath.item].item else { return }
        model.pressedPage = page
    }
}

/// The strip's collection view, which says when its size changes (rotation, split view).
final class StripCollectionView: UICollectionView {
    var resized: (() -> Void)?
    private var laidOutSize: CGSize = .zero

    override func layoutSubviews() {
        if bounds.size != laidOutSize, bounds.width > 0 {
            laidOutSize = bounds.size
            resized?()
        }
        super.layoutSubviews()
    }
}

/// Places the strip's items at frames worked out in full beforehand: no estimates, so nothing
/// moves when an item is measured.
final class StripCollectionLayout: UICollectionViewLayout {
    var frames: [CGRect] = [] {
        didSet {
            spans = frames.map { $0.minY ... $0.maxY }
            invalidateLayout()
        }
    }

    private(set) var spans: [ClosedRange<CGFloat>] = []

    override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0, height: frames.last?.maxY ?? 0)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let first = StripScrolling.index(at: rect.minY, in: spans) else { return [] }
        var attributes: [UICollectionViewLayoutAttributes] = []
        var index = first
        while index < frames.count, frames[index].minY < rect.maxY {
            attributes.append(attributesForItem(index))
            index += 1
        }
        return attributes
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        frames.indices.contains(indexPath.item) ? attributesForItem(indexPath.item) : nil
    }

    override func shouldInvalidateLayout(forBoundsChange _: CGRect) -> Bool {
        false
    }

    private func attributesForItem(_ index: Int) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
        attributes.frame = frames[index]
        return attributes
    }
}

/// A loaded page's image in the long strip: the full width of its place, from the top, at the
/// image's shape (`StripScrolling.imageFrame`), enhanced (`PageEnhance`) when given a key.
struct StripPageImage: View {
    let image: UIImage
    /// Names the page for enhanced images.
    var enhanceKey: String?
    /// The page's own pixels per pixel of `image`, for "Enhance".
    var sourceScale: CGFloat = 1

    var body: some View {
        StripPageImageLayout(aspectRatio: image.size.height > 0 ? image.size.width / image.size.height : nil) {
            if let enhanceKey {
                EnhancedPageImage(image: image, key: enhanceKey, sourceScale: sourceScale)
            } else {
                Image(uiImage: image).resizable()
            }
        }
        .clipped()
    }
}

private struct StripPageImageLayout: Layout {
    let aspectRatio: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let height = proposal.height ?? StripScrolling.imageFrame(
            aspectRatio: aspectRatio,
            in: CGSize(width: width, height: 0)
        ).height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let frame = StripScrolling.imageFrame(aspectRatio: aspectRatio, in: bounds.size)
        for subview in subviews {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}
