import ExtensionRuntime
import MangaCore
import SwiftUI

/// What the long screenshot screen opens with.
struct LongCaptureRequest: Identifiable {
    let id = UUID()
    /// The chapter's pages (or the one page in paged modes).
    let pages: [ReaderPage]
    let selection: StripSelection
    /// What sits at the screen's top when it opens, so it opens where the reader was.
    let scrollTo: StripAnchor
    let info: ShotInfo
}

/// The original Tachiyomi's long screenshot: the strip without the reader's controls, a
/// selection with handles to drag over it (the strip still scrolls, and dragging a handle to an
/// edge scrolls it along), then the selected parts of the page images stitched at full
/// resolution, to share, save or stylise.
struct LongCaptureView: View {
    let request: LongCaptureRequest
    let source: (any Source)?
    let close: () -> Void

    @Environment(\.palette) private var palette
    @State private var selection: StripSelection
    @State private var holder = ScrollHolder()
    @State private var viewport: CGSize = .zero
    @State private var dragging: Handle?
    /// The finger's height on screen while dragging a handle.
    @State private var fingerY: CGFloat = 0
    @State private var autoscroll: Task<Void, Never>?
    @State private var working = false
    @State private var notice: ExportNotice?
    @State private var stylised: StylisedShotRequest?
    @State private var socialSheet: SocialSheet?

    private enum Handle {
        case top, bottom
    }

    /// The selection never gets thinner than this, in points.
    private static let minHeight: CGFloat = 48

    init(request: LongCaptureRequest, source: (any Source)?, close: @escaping () -> Void) {
        self.request = request
        self.source = source
        self.close = close
        _selection = State(initialValue: request.selection)
    }

    var body: some View {
        let layout = layout
        let origin = origin(layout)
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
                ScrollView(.vertical) {
                    strip(layout)
                        .overlay(alignment: .top) { selectionOverlay(layout) }
                        .padding(.vertical, origin)
                        .background { ScrollViewFinder { holder.scrollView = $0 } }
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: Self.space)
                .onAppear { viewport = geometry.size }
                .onChange(of: geometry.size) { _, size in viewport = size }
            }
            .ignoresSafeArea()
            // The bars float over the strip, inside the safe area, as the reader's menu.
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomBar
            }
        }
        .overlay {
            if working {
                ProgressView().controlSize(.large).tint(.white).frame(width: 84, height: 84).readerBar()
            }
        }
        .exportNotice($notice)
        .foregroundStyle(.white)
        .tint(palette.primary)
        .environment(\.colorScheme, .dark)
        .haptic(.selection, trigger: selection.top.page)
        .haptic(.selection, trigger: selection.bottom.page)
        .task(id: viewport) {
            // After the strip's first layout, so the scroll view knows its content size.
            try? await Task.sleep(for: .milliseconds(60))
            position()
        }
        .sheet(item: $stylised) { StylisedShotSheet(request: $0) }
        .socialSheet($socialSheet)
    }

    nonisolated static let space = "captureViewport"

    // MARK: Layout

    /// Pages full width, at their own aspect (an estimate until loaded).
    private var layout: StripLayout {
        let width = max(viewport.width, 1)
        return StripLayout(heights: request.pages.map { page in page.aspectRatio.map { width / $0 } ?? width * 1.4 })
    }

    /// A strip shorter than the screen (a single page) sits in the middle.
    private func origin(_ layout: StripLayout) -> CGFloat {
        max(0, (viewport.height - layout.totalHeight) / 2)
    }

    private func strip(_ layout: StripLayout) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(request.pages.enumerated()), id: \.element.id) { index, page in
                CapturePage(page: page)
                    .frame(width: viewport.width, height: layout.heights[index])
                    .onGeometryChange(for: Bool.self) { [height = viewport.height] proxy in
                        let frame = proxy.frame(in: .named(Self.space))
                        return frame.maxY > -height && frame.minY < height * 2
                    } action: { near in
                        if near {
                            Task { await page.load(from: source) }
                        }
                    }
            }
        }
    }

    /// The pages outside the selection dimmed, its outline, the handles, and where the image
    /// would stop when the selection is too long.
    private func selectionOverlay(_ layout: StripLayout) -> some View {
        let range = layout.range(of: selection)
        let cut = plan?.truncatedAt.map(layout.y(of:))
        let dim = Color.black.opacity(0.62)
        return ZStack(alignment: .top) {
            dim.frame(height: range.lowerBound)
            dim.frame(height: max(layout.totalHeight - range.upperBound, 0)).offset(y: range.upperBound)
            if let cut, cut < range.upperBound {
                Color.orange.opacity(0.28).frame(height: range.upperBound - cut).offset(y: cut)
                Rectangle()
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .frame(height: 0)
                    .offset(y: cut)
            }
            Rectangle()
                .strokeBorder(palette.primary, lineWidth: 2)
                .frame(height: range.upperBound - range.lowerBound)
                .offset(y: range.lowerBound)
                .allowsHitTesting(false)
            handle(.top).offset(y: range.lowerBound - 22)
            handle(.bottom).offset(y: range.upperBound - 22)
        }
        .frame(width: viewport.width, height: layout.totalHeight, alignment: .top)
    }

    private func handle(_ handle: Handle) -> some View {
        let active = dragging == handle
        return Capsule()
            .fill(palette.primary)
            .frame(width: active ? 64 : 54, height: 22)
            .overlay {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.onPrimary)
            }
            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { drag in
                        dragging = handle
                        fingerY = drag.location.y
                        move()
                        startAutoscroll()
                    }
                    .onEnded { _ in dragging = nil }
            )
            .animation(.snappy(duration: 0.2), value: active)
            .accessibilityLabel(handle == .top ? "Top of the selection" : "Bottom of the selection")
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 10) {
            ReaderControl(systemImage: "xmark", label: "Close", action: close)
            VStack(alignment: .leading, spacing: 2) {
                Text("Long screenshot").font(.headline)
                Text("Drag the handles · scroll to reach further").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 4)
            ReaderControl(systemImage: "rectangle.dashed", label: "Select the screen", action: selectScreen)
        }
        .padding(10)
        .readerBar()
        .padding(.horizontal, 10)
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            readout
            HStack(spacing: 10) {
                if request.info.series != nil, let action = Social.features?.captureAction {
                    CaptureButton(title: action.shortTitle, systemImage: action.systemImage, prominent: false) {
                        run(.social)
                    }
                }
                CaptureButton(title: "Stylise", systemImage: "sparkles", prominent: false) { run(.stylise) }
                CaptureButton(title: "Save", systemImage: "arrow.down.to.line", prominent: false) { run(.save) }
                CaptureButton(title: "Share", systemImage: "square.and.arrow.up", prominent: true) { run(.share) }
            }
            .disabled(working || plan == nil)
        }
        .padding(14)
        .readerBar()
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var readout: some View {
        if let plan {
            let pages = "\(Int(plan.width)) × \(Int(plan.height).formatted()) px · " + pagesLabel(plan)
            if plan.truncated {
                Label(
                    "Too long: the image stops at the orange line (\(Int(StitchPlan.maxHeight).formatted()) px)",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            } else {
                Text(pages).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.8))
            }
        } else {
            Text("Waiting for the pages to load…").font(.caption).foregroundStyle(.white.opacity(0.7))
        }
    }

    // MARK: Selection

    private var plan: StitchPlan? {
        StitchPlan.make(selection: selection, pixelSizes: request.pages.map(\.pixelSize))
    }

    private func pagesLabel(_ plan: StitchPlan) -> String {
        let numbers = plan.slices.map { request.pages[$0.page].index + 1 }
        guard let first = numbers.first, let last = numbers.last else { return "" }
        return first == last ? "Page \(first)" : "Pages \(first)–\(last)"
    }

    /// Where the strip's y is under the finger.
    private var fingerStripY: CGFloat {
        (holder.scrollView?.contentOffset.y ?? 0) + fingerY - origin(layout)
    }

    private func move() {
        guard let dragging else { return }
        let layout = layout
        let range = layout.range(of: selection)
        let y = fingerStripY
        switch dragging {
        case .top:
            selection.top = layout.anchor(at: min(max(y, 0), range.upperBound - Self.minHeight))
        case .bottom:
            selection.bottom = layout.anchor(at: max(min(y, layout.totalHeight), range.lowerBound + Self.minHeight))
        }
    }

    /// While a handle is held near the top or bottom of the screen, the strip scrolls along.
    private func startAutoscroll() {
        guard autoscroll == nil else { return }
        autoscroll = Task { @MainActor in
            while dragging != nil, !Task.isCancelled {
                let speed = Self.autoscrollSpeed(fingerY: fingerY, viewport: viewport.height)
                if speed != 0, let scrollView = holder.scrollView {
                    let lowest = -scrollView.adjustedContentInset.top
                    let highest = max(
                        lowest,
                        scrollView.contentSize.height - scrollView.bounds.height
                            + scrollView.adjustedContentInset.bottom
                    )
                    let target = min(max(scrollView.contentOffset.y + speed, lowest), highest)
                    if target != scrollView.contentOffset.y {
                        scrollView.contentOffset.y = target
                        move()
                    }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
            autoscroll = nil
        }
    }

    /// Points per frame: up to 22 within the top fifth or bottom quarter of the screen (under
    /// the bars), faster closer to the edge.
    nonisolated static func autoscrollSpeed(fingerY: CGFloat, viewport: CGFloat) -> CGFloat {
        guard viewport > 0 else { return 0 }
        let top = viewport * 0.2
        let bottom = viewport * 0.75
        if fingerY < top {
            return -22 * min((top - fingerY) / top, 1)
        }
        if fingerY > bottom {
            return 22 * min((fingerY - bottom) / (viewport - bottom), 1)
        }
        return 0
    }

    /// Scrolls to where the reader was, once the screen's size is known.
    private func position() {
        guard viewport.height > 0, !holder.positioned, let scrollView = holder.scrollView else { return }
        holder.positioned = true
        let y = origin(layout) + layout.y(of: request.scrollTo)
        let highest = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        let offset = min(max(y, 0), highest)
        scrollView.contentOffset.y = offset
        // Both handles start on screen, between the bars, whatever the selection asked for.
        let range = layout.range(of: selection)
        let visibleTop = offset - origin(layout) + viewport.height * 0.18
        let visibleBottom = offset - origin(layout) + viewport.height * 0.8
        selection = layout.selection(
            from: max(range.lowerBound, visibleTop),
            to: min(range.upperBound, visibleBottom),
            minHeight: Self.minHeight
        )
    }

    /// Selects what is on screen between the bars.
    private func selectScreen() {
        let offset = (holder.scrollView?.contentOffset.y ?? 0) - origin(layout)
        withAnimation(.snappy) {
            selection = layout.selection(
                from: offset + viewport.height * 0.18,
                to: offset + viewport.height * 0.8,
                minHeight: Self.minHeight
            )
        }
    }

    // MARK: Output

    private enum Output {
        case share, save, stylise, social
    }

    private func run(_ output: Output) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            guard let shot = await ReaderShot.stitch(pages: request.pages, selection: selection, source: source) else {
                notice = .failed("The pages could not be read")
                return
            }
            var info = request.info
            info.pages = pagesLabel(shot.plan)
            switch output {
            case .share:
                ImageExport.share(shot.image, name: ImageExport.fileName(info.title, suffix: info.pages))
            case .save:
                do {
                    try await ImageExport.saveToPhotos(shot.image)
                    notice = .saved
                } catch {
                    notice = .failed(error.localizedDescription)
                }
            case .stylise:
                stylised = StylisedShotRequest(image: shot.image, info: info)
            case .social:
                if let series = info.series, let social = Social.features {
                    socialSheet = social.captureSheet(image: shot.image, series: series)
                }
            }
        }
    }
}

/// The capture screen's handle on its scroll view, outside SwiftUI's state.
@MainActor
private final class ScrollHolder {
    weak var scrollView: UIScrollView?
    var positioned = false
}

/// A page on the capture screen: the image, or a placeholder while it loads.
private struct CapturePage: View {
    let page: ReaderPage

    var body: some View {
        if let image = page.image {
            Image(uiImage: image).resizable()
        } else {
            Color(white: 0.08).overlay {
                VStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("\(page.index + 1)").font(.caption).foregroundStyle(.gray)
                }
            }
        }
    }
}

/// The capture screen's buttons: icon over caption, the main one in the accent.
private struct CaptureButton: View {
    let title: String
    let systemImage: String
    let prominent: Bool
    let action: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 17, weight: .semibold))
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(prominent ? palette.onPrimary : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                prominent ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.white.opacity(0.14)),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }
}
