import MangaCore
import SwiftUI
import UIKit
import VisionKit

/// Live Text on a reader page: "Select text" in the page's long-press actions (or the capture
/// menu) shows that page on its own with VisionKit's `ImageAnalysisInteraction`, so its text can
/// be selected, copied, looked up and translated. The reader's tap zones and long press stay
/// untouched underneath; Done goes back to them. Works the same for paged and long strip modes,
/// on the page that was pressed.
struct ReaderLiveTextView: View {
    let page: ReaderPage
    let source: (any Source)?
    let done: () -> Void

    @State private var image: UIImage?
    @State private var state = LiveTextState.loading

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                LiveTextImage(image: image, state: $state)
                    .ignoresSafeArea(edges: .bottom)
            } else if state == .failed {
                message("The page has not loaded yet")
            } else {
                ProgressView().tint(.white)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { bar }
        .task(id: page.id) {
            image = await page.fullImage(from: source)
            if image == nil {
                state = .failed
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Page \(page.index + 1)").font(.headline)
                Text(state.hint).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done", action: done)
                .buttonStyle(.borderedProminent)
                .accessibilityHint("Back to reading")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .readerBar()
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.white.opacity(0.8)).padding()
    }
}

/// Where the analysis is, for the hint under the title.
enum LiveTextState: Equatable {
    case loading, analysing, ready, noText, unsupported, failed

    var hint: String {
        switch self {
        case .loading: "Loading the page…"
        case .analysing: "Looking for text…"
        case .ready: "Touch and hold text to select, copy, look up or translate"
        case .noText: "No text found on this page"
        case .unsupported: "Live Text isn't available on this device"
        case .failed: "The page could not be read"
        }
    }
}

/// The page fitted to the width (a tall strip page scrolls), zoomable, with the interaction.
private struct LiveTextImage: UIViewRepresentable {
    let image: UIImage
    @Binding var state: LiveTextState

    func makeUIView(context: Context) -> LiveTextScrollView {
        let view = LiveTextScrollView(image: image)
        context.coordinator.analyse(image, in: view, state: $state)
        return view
    }

    func updateUIView(_: LiveTextScrollView, context _: Context) {}

    static func dismantleUIView(_: LiveTextScrollView, coordinator: Coordinator) {
        coordinator.task?.cancel()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    @MainActor
    final class Coordinator {
        var task: Task<Void, Never>?

        func analyse(_ image: UIImage, in view: LiveTextScrollView, state: Binding<LiveTextState>) {
            guard ImageAnalyzer.isSupported else {
                state.wrappedValue = .unsupported
                return
            }
            state.wrappedValue = .analysing
            task = Task { @MainActor in
                let analyzer = ImageAnalyzer()
                let configuration = ImageAnalyzer.Configuration([.text, .visualLookUp, .machineReadableCode])
                do {
                    let analysis = try await analyzer.analyze(image, configuration: configuration)
                    guard !Task.isCancelled else { return }
                    view.interaction.analysis = analysis
                    view.interaction.preferredInteractionTypes = .automatic
                    state.wrappedValue = analysis.hasResults(for: .text) ? .ready : .noText
                } catch {
                    state.wrappedValue = .failed
                }
            }
        }
    }
}

/// A zooming scroll view holding the page at the screen's width.
final class LiveTextScrollView: UIScrollView, UIScrollViewDelegate {
    let imageView: UIImageView
    let interaction = ImageAnalysisInteraction()
    private var laidOutWidth: CGFloat = 0

    init(image: UIImage) {
        imageView = UIImageView(image: image)
        super.init(frame: .zero)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.addInteraction(interaction)
        addSubview(imageView)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .black
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.width != laidOutWidth else { return }
        laidOutWidth = bounds.width
        zoomScale = 1
        let size = imageView.image?.size ?? .zero
        let height = size.width > 0 ? bounds.width * size.height / size.width : bounds.height
        imageView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        contentSize = imageView.frame.size
        centre()
    }

    func viewForZooming(in _: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_: UIScrollView) {
        centre()
    }

    /// Keeps a page shorter than the screen in the middle.
    private func centre() {
        let vertical = max((bounds.height - contentSize.height) / 2, 0)
        contentInset = UIEdgeInsets(top: vertical, left: 0, bottom: vertical, right: 0)
    }
}

extension View {
    /// Shows the Live Text page over the reader while `capture.liveText` is set.
    func readerLiveText(_ capture: ReaderCapture, source: (any Source)?) -> some View {
        overlay {
            if let page = capture.liveText {
                ReaderLiveTextView(page: page, source: source) { capture.liveText = nil }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: capture.liveText?.id)
    }
}
