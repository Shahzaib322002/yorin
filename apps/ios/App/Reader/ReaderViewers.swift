import MangaData
import SwiftUI
import UIKit

/// One page while it loads, once loaded, or after an error (with retry), as J2K's page holder.
/// Loaded pages show with the series' crop, scale and zoom settings; in the paged viewer they
/// zoom (`PageZoomView`), in the long strip the whole strip zooms instead.
struct ReaderPageView: View {
    let page: ReaderPage
    let model: ReaderModel
    var zoomable = true
    let retry: () -> Void

    var body: some View {
        let settings = ReaderSettings.shared
        let display = settings.display(for: model.seriesFlags, mode: model.readingMode)
        let filters = settings.filters(for: model.mangaID)
        switch page.state {
        case .ready:
            if let image = page.displayImage(cropped: display.cropBorders) {
                if zoomable {
                    ZoomablePage(
                        images: [image],
                        display: display,
                        filters: filters,
                        doubleTapDuration: settings.doubleTapSpeed.duration,
                        panelReading: model.panelReading(for: [page], cropped: display.cropBorders)
                    )
                } else {
                    StripPageImage(
                        image: image,
                        enhanceKey: "\(page.id)|\(display.cropBorders)",
                        sourceScale: page.decodeScale
                    )
                    .pageFilters(filters)
                }
            }
        case let .failed(message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                Text(message).font(.footnote).multilineTextAlignment(.center)
                Button("Retry", action: retry).buttonStyle(.borderedProminent)
            }
            .foregroundStyle(.white)
            .padding()
            .frame(maxWidth: .infinity, minHeight: 300)
        case .queued, .loading:
            let placeholder = VStack(spacing: 8) {
                ProgressView().tint(.white)
                Text("\(page.index + 1)").font(.caption).foregroundStyle(.gray)
            }
            if let ratio = page.displayAspectRatio(cropped: display.cropBorders), !zoomable {
                // Seen before: hold the page's real height so the strip does not shift.
                Color.clear.aspectRatio(ratio, contentMode: .fit).overlay { placeholder }
            } else {
                placeholder.frame(maxWidth: .infinity, minHeight: 400)
            }
        }
    }
}

extension View {
    /// J2K's long tap on a page (share, save, screenshots), alongside scrolling, zoom and taps.
    func pageLongPress(_ action: @escaping () -> Void) -> some View {
        simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in action() })
    }
}

/// J2K's chapter transition page (`ReaderTransitionView`): the chapter just finished, the next
/// one, a warning when chapters are missing in between, and whether the next one is loading,
/// downloaded, ready or failed.
struct TransitionView: View {
    let model: ReaderModel
    let from: ChapterRecord
    let to: ChapterRecord?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set when the page shows; the finished mark pops in (once per chapter).
    @State private var celebrating = false
    /// Bumped to fire the burst of dots.
    @State private var burst = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            chapterRow("Finished", from.name, tint: .green) {
                FinishedMark(celebrating: celebrating, burst: burst)
            }
            if let to {
                chapterRow(
                    "Next",
                    to.name,
                    systemImage: model.isDownloaded(to) ? "arrow.down.circle.fill" : "arrow.right.circle.fill",
                    tint: .blue,
                    note: model.isDownloaded(to) ? "Downloaded" : nil
                )
                let missing = ReaderModel.missingChapters(from: from, to: to)
                if missing > 0 {
                    Label(
                        missing == 1 ? "1 chapter may be missing" : "\(missing) chapters may be missing",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                }
                status(of: to)
            } else {
                chapterRow("Next", "There's no next chapter", systemImage: "flag.checkered", tint: .gray)
                QueueNextOffer(manga: model.manga)
            }
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(maxWidth: 480, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: celebrate)
    }

    /// A success tap and the checkmark's pop, the first time this chapter's end is reached.
    private func celebrate() {
        guard model.celebrateFinishing(from) else {
            celebrating = true
            return
        }
        Haptics.play(.success)
        if reduceMotion {
            celebrating = true
        } else {
            withAnimation(Motion.bouncy.delay(0.1)) { celebrating = true }
            burst += 1
        }
    }

    private func chapterRow(
        _ title: String,
        _ name: String,
        systemImage: String,
        tint: Color,
        note: String? = nil
    ) -> some View {
        chapterRow(title, name, tint: tint, note: note) {
            Image(systemName: systemImage).font(.title2)
        }
    }

    private func chapterRow(
        _ title: String,
        _ name: String,
        tint: Color,
        note: String? = nil,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            icon().foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.gray)
                Text(name).font(.headline)
                if let note {
                    Text(note).font(.caption).foregroundStyle(.gray)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func status(of next: ChapterRecord) -> some View {
        if let id = next.id, let message = model.chapterErrors[id] {
            VStack(alignment: .leading, spacing: 10) {
                Text(message).font(.footnote).foregroundStyle(.gray)
                Button("Retry", systemImage: "arrow.clockwise") { model.retryChapter(next) }
                    .buttonStyle(.borderedProminent)
            }
        } else if model.isLoaded(next) {
            Label("Keep swiping to start it", systemImage: "hand.draw")
                .font(.subheadline)
                .foregroundStyle(.gray)
        } else {
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("Loading pages…").font(.subheadline).foregroundStyle(.gray)
            }
        }
    }
}

/// Paged reading on `UIPageViewController`: left to right, right to left or vertical. It reports
/// every page change, swipes included, which progress saving relies on. Each page of the
/// controller is a spread: one item, or two pages side by side in J2K's double page layout.
struct PagedViewer: UIViewControllerRepresentable {
    let model: ReaderModel
    let mode: ReadingMode
    /// The items grouped as shown, in reading order.
    let spreads: [ReaderSpread]
    /// J2K's "invert double pages".
    var invertSpreads = false
    /// Off while the page slider is dragged, so pages follow the finger without sliding.
    var animated = true
    /// Told which scroll view moves the pages, for taps that only stop a swipe.
    var touch: ReaderTouchState?
    @Binding var position: String?

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: mode == .vertical ? .vertical : .horizontal,
            options: [.interPageSpacing: 0]
        )
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        touch?.pagedScrollView = controller.view.subviews.lazy.compactMap { $0 as? UIScrollView }.first
        coordinator.apply(to: controller)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PagedViewer
        var spreads: [ReaderSpread] = []
        var inverted = false

        /// While a swipe is turning the page: the page controller must not be handed pages then,
        /// or the swipe snaps back or lands elsewhere.
        private var turning = false
        /// Changes that arrived during a swipe, applied once it ends.
        private var deferred = false

        init(parent: PagedViewer) {
            self.parent = parent
        }

        /// Shows the reader's position, and hands the page controller new neighbours when the
        /// pages changed (the next chapter arrived, the pairing changed). During a swipe this
        /// waits for the swipe to end.
        @MainActor
        func apply(to controller: UIPageViewController) {
            guard !turning else {
                deferred = true
                return
            }
            deferred = false
            let spreads = parent.spreads
            let shownHost = controller.viewControllers?.first as? PageHost
            // UIPageViewController caches its neighbours, so hand it a page again to make it ask
            // anew. A spread still there goes back in as it is, so a zoomed page stays zoomed.
            let regrouped = spreads != self.spreads || parent.invertSpreads != inverted
            if regrouped {
                self.spreads = spreads
                inverted = parent.invertSpreads
                if let shownHost, spreads.contains(where: { $0.ids == shownHost.ids }) {
                    controller.setViewControllers([shownHost], direction: .forward, animated: false)
                }
            }
            guard let target = parent.position ?? spreads.first?.last,
                  let index = SpreadLayout.index(of: target, in: spreads) else { return }
            let spread = spreads[index]
            if target != spread.last {
                // The later page of a spread is the one being read; report it.
                let parent = parent
                Task { @MainActor in parent.position = spread.last }
            }
            let shown = (controller.viewControllers?.first as? PageHost)?.ids
            guard shown != spread.ids else { return }
            let previous = shown.flatMap(\.first).flatMap { SpreadLayout.index(of: $0, in: spreads) }
            let mode = parent.mode
            // Forward in reading order moves toward the next page, whatever the reading direction.
            let direction: UIPageViewController.NavigationDirection = (previous ?? index) <= index
                ? (mode == .rightToLeft ? .reverse : .forward)
                : (mode == .rightToLeft ? .forward : .reverse)
            controller.setViewControllers(
                [host(at: index)],
                direction: direction,
                animated: parent.animated && previous != nil && !regrouped
            )
        }

        @MainActor
        func host(at index: Int) -> PageHost {
            let spread = parent.spreads[index]
            let model = parent.model
            let items = spread.ids.compactMap { id in model.items.first { $0.id == id } }
            let content: AnyView
            if items.count == 2, case let .page(first) = items[0], case let .page(second) = items[1] {
                let screen = SpreadLayout.screenOrder(
                    spread,
                    rightToLeft: parent.mode == .rightToLeft,
                    inverted: parent.invertSpreads
                )
                let pages = screen.first == first.id ? [first, second] : [second, first]
                content = AnyView(
                    SpreadPageView(pages: pages, model: model)
                        .pageLongPress { model.pressedPage = second }
                )
            } else {
                content = switch items.first {
                case let .page(page)?:
                    AnyView(
                        ReaderPageView(page: page, model: model) { model.retry(page) }
                            .pageLongPress { model.pressedPage = page }
                    )
                case let .transition(from, to)?:
                    AnyView(TransitionView(model: model, from: from, to: to))
                case nil:
                    AnyView(Color.clear)
                }
            }
            return PageHost(ids: spread.ids, content: content)
        }

        /// The spread `screenStep` steps from `controller`'s on screen, mapped to reading order.
        @MainActor
        private func neighbor(of controller: UIViewController, screenStep: Int) -> UIViewController? {
            guard let id = (controller as? PageHost)?.ids.first,
                  let index = SpreadLayout.index(of: id, in: parent.spreads) else { return nil }
            let step = parent.mode == .rightToLeft ? -screenStep : screenStep
            let target = index + step
            return parent.spreads.indices.contains(target) ? host(at: target) : nil
        }

        func pageViewController(
            _: UIPageViewController,
            viewControllerBefore controller: UIViewController
        ) -> UIViewController? {
            MainActor.assumeIsolated { neighbor(of: controller, screenStep: -1) }
        }

        func pageViewController(
            _: UIPageViewController,
            viewControllerAfter controller: UIViewController
        ) -> UIViewController? {
            MainActor.assumeIsolated { neighbor(of: controller, screenStep: 1) }
        }

        func pageViewController(
            _: UIPageViewController,
            willTransitionTo _: [UIViewController]
        ) {
            turning = true
        }

        func pageViewController(
            _ controller: UIPageViewController,
            didFinishAnimating _: Bool,
            previousViewControllers _: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            MainActor.assumeIsolated {
                turning = false
                if completed, let id = (controller.viewControllers?.first as? PageHost)?.ids.last {
                    parent.position = id
                }
                if deferred {
                    apply(to: controller)
                }
            }
        }
    }
}

/// Hosts one spread (one reader item, or two pages) in the page controller.
final class PageHost: UIHostingController<AnyView> {
    /// The spread's items in reading order.
    let ids: [String]

    init(ids: [String], content: AnyView) {
        self.ids = ids
        super.init(rootView: content)
        // The whole screen, as the viewer around it: with the safe area, a page was fitted to a
        // smaller screen that changed as the page moved during a vertical page turn.
        safeAreaRegions = []
        view.backgroundColor = .clear
    }

    @available(*, unavailable)
    @MainActor dynamic required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// The transition page's checkmark: pops in with a small burst of dots when a chapter is
/// finished; with Reduce Motion it simply shows.
struct FinishedMark: View {
    let celebrating: Bool
    let burst: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let dots = 8

    private struct Spark {
        var distance: CGFloat = 0
        var opacity: Double = 0
    }

    var body: some View {
        ZStack {
            if !reduceMotion {
                ForEach(0 ..< Self.dots, id: \.self) { index in
                    let angle = Double(index) / Double(Self.dots) * 2 * .pi
                    Circle()
                        .fill(index.isMultiple(of: 2) ? Color.green : Color.yellow)
                        .frame(width: 4, height: 4)
                        .keyframeAnimator(initialValue: Spark(), trigger: burst) { dot, spark in
                            dot
                                .offset(x: cos(angle) * spark.distance, y: sin(angle) * spark.distance)
                                .opacity(spark.opacity)
                        } keyframes: { _ in
                            KeyframeTrack(\.distance) {
                                LinearKeyframe(0, duration: 0.15)
                                CubicKeyframe(24, duration: 0.5)
                            }
                            KeyframeTrack(\.opacity) {
                                LinearKeyframe(0, duration: 0.15)
                                LinearKeyframe(1, duration: 0.05)
                                LinearKeyframe(0, duration: 0.45)
                            }
                        }
                }
            }
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .scaleEffect(celebrating || reduceMotion ? 1 : 0.4)
                .opacity(celebrating || reduceMotion ? 1 : 0)
        }
    }
}
