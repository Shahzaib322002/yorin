import NovelCore
import PDFKit
import SwiftUI

/// What the PDF view shows: the look of every PDF, the fit of this book and the search matches.
struct NovelPDFConfig {
    var prefs: PdfReading.ViewPrefs
    var book: PdfReading.BookPrefs
    var matches: [PDFSelection]
    var matchAt: Int
}

/// A `PDFView` that tells its owner when its size changes, so the fit and the spread follow a rotation.
final class NovelPDFHostView: PDFView {
    var onResize: (() -> Void)?
    private var lastSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            lastSize = bounds.size
            onResize?()
        }
    }
}

/// PDFKit's view: one page (or a spread) fitted whole, or continuous scrolling; swipes and edge taps turn pages in
/// the paged layout, a tap in the middle shows the chrome. Text is selectable (PDFKit's own).
struct NovelPDFView: UIViewRepresentable {
    let model: NovelPDFReaderModel
    let document: PDFDocument
    let config: NovelPDFConfig

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> NovelPDFHostView {
        let coordinator = context.coordinator
        let view = NovelPDFHostView()
        view.displayDirection = .vertical
        view.displayMode = .singlePage
        view.autoScales = true
        view.displaysPageBreaks = true
        view.pageShadowsEnabled = false
        view.backgroundColor = .clear
        view.minScaleFactor = CGFloat(PdfReading.minZoom)
        view.maxScaleFactor = CGFloat(PdfReading.maxZoom)
        view.document = document
        coordinator.view = view
        coordinator.config = config
        view.onResize = { [weak coordinator] in coordinator?.apply() }

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = coordinator
        view.addGestureRecognizer(tap)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: coordinator, action: #selector(Coordinator.swiped(_:)))
            swipe.direction = direction
            swipe.delegate = coordinator
            view.addGestureRecognizer(swipe)
        }
        let center = NotificationCenter.default
        center.addObserver(
            coordinator,
            selector: #selector(Coordinator.pageChanged),
            name: .PDFViewPageChanged,
            object: view
        )
        center.addObserver(
            coordinator,
            selector: #selector(Coordinator.scaleChanged),
            name: .PDFViewScaleChanged,
            object: view
        )
        model.goToPage = { [weak coordinator] index in coordinator?.go(to: index) }
        model.step = { [weak coordinator] direction in coordinator?.step(direction) }
        model.reveal = { [weak coordinator] selection in coordinator?.reveal(selection) }
        coordinator.apply()
        // The saved page, once the view has laid out.
        let start = model.initialPage
        if start > 0 {
            DispatchQueue.main.async { coordinator.go(to: start) }
        }
        return view
    }

    func updateUIView(_ view: NovelPDFHostView, context: Context) {
        context.coordinator.config = config
        context.coordinator.apply()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let model: NovelPDFReaderModel
        weak var view: NovelPDFHostView?
        var config: NovelPDFConfig?

        private var applying = false
        private var lastPrefs: PdfReading.ViewPrefs?
        private var lastBook: PdfReading.BookPrefs?
        private var lastSize = CGSize.zero
        private var lastMatches = (count: -1, at: -2)
        private var originals: [Int: CGRect] = [:]
        private var rects: [Int: PdfReading.Rect] = [:]
        private var cropped: Set<Int> = []

        init(model: NovelPDFReaderModel) {
            self.model = model
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        // MARK: Layout

        private var spreadOn: Bool {
            guard let view, let config else { return false }
            return PdfReading.usesSpread(
                config.prefs.spread,
                boxW: view.bounds.width,
                boxH: view.bounds.height,
                total: view.document?.pageCount ?? 0
            )
        }

        func apply() {
            guard let view, let config, view.bounds.width > 1 else { return }
            applying = true
            defer { applying = false }
            let size = view.bounds.size
            let changedLook = lastPrefs != config.prefs || lastSize != size
            let spread = spreadOn
            setDisplayMode(layout: config.prefs.layout, spread: spread)
            if view.displaysAsBook != config.prefs.coverAlone {
                view.displaysAsBook = config.prefs.coverAlone
            }
            for recognizer in view.gestureRecognizers ?? [] where recognizer is UISwipeGestureRecognizer {
                recognizer.isEnabled = config.prefs.layout == .paged
            }
            if lastPrefs?.crop != config.prefs.crop || changedLook {
                applyCrop(enabled: config.prefs.crop)
            }
            if changedLook || lastBook != config.book {
                applyFit(spread: spread)
            }
            applyMatches()
            lastPrefs = config.prefs
            lastBook = config.book
            lastSize = size
            reportPages()
        }

        private func setDisplayMode(layout: PdfReading.Layout, spread: Bool) {
            guard let view else { return }
            let target: PDFDisplayMode = switch (layout, spread) {
            case (.paged, false): .singlePage
            case (.paged, true): .twoUp
            case (.scroll, false): .singlePageContinuous
            case (.scroll, true): .twoUpContinuous
            }
            let anchor = view.currentPage
            if view.displayMode != target {
                view.displayMode = target
                if let anchor {
                    DispatchQueue.main.async { view.go(to: anchor) }
                }
            }
        }

        private func applyFit(spread: Bool) {
            guard let view, let config else { return }
            let book = config.book
            if book.fit == .page, config.prefs.layout == .paged {
                // The whole page (or spread) in the box.
                view.autoScales = true
                return
            }
            let page = view.currentPage ?? view.document?.page(at: 0)
            let size = page?.bounds(for: view.displayBox).size ?? CGSize(width: 612, height: 792)
            let scale = PdfReading.fitScale(
                book.fit,
                zoom: book.zoom,
                page: .init(width: Double(size.width) * (spread ? 2 : 1), height: Double(size.height)),
                box: .init(width: Double(view.bounds.width), height: Double(view.bounds.height))
            )
            view.autoScales = false
            view.scaleFactor = CGFloat(scale)
        }

        // MARK: Margins

        private func applyCrop(enabled: Bool) {
            guard let view, let document = view.document else { return }
            var changed = false
            if enabled {
                let current = view.currentPage.map { document.index(for: $0) } ?? 0
                let range = max(0, current - 2) ... min(document.pageCount - 1, current + 4)
                for index in range {
                    guard let page = document.page(at: index), page.rotation == 0 else { continue }
                    let base = originals[index] ?? page.bounds(for: .cropBox)
                    originals[index] = base
                    let rect = rects[index] ?? measure(page)
                    rects[index] = rect
                    let box = PdfReading.croppedBox(
                        x: Double(base.minX),
                        y: Double(base.minY),
                        width: Double(base.width),
                        height: Double(base.height),
                        rect: rect
                    )
                    let bounds = rect == .full ? base : CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
                    if page.bounds(for: .cropBox) != bounds {
                        page.setBounds(bounds, for: .cropBox)
                        changed = true
                    }
                    if rect == .full {
                        cropped.remove(index)
                    } else {
                        cropped.insert(index)
                    }
                }
            } else {
                for index in cropped {
                    if let page = document.page(at: index), let base = originals[index] {
                        page.setBounds(base, for: .cropBox)
                        changed = true
                    }
                }
                cropped.removeAll()
            }
            if changed {
                view.layoutDocumentView()
            }
        }

        /// The ink area of a page, from a small thumbnail (once per page).
        private func measure(_ page: PDFPage) -> PdfReading.Rect {
            let bounds = page.bounds(for: .cropBox)
            guard bounds.width > 1, bounds.height > 1 else { return .full }
            let width = 160
            let height = max(8, Int((160 * bounds.height / bounds.width).rounded()))
            let image = page.thumbnail(of: CGSize(width: width, height: height), for: .cropBox)
            guard let cgImage = image.cgImage else { return .full }
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            return drawn ? PdfReading.cropRect(rgba: pixels, width: width, height: height) : .full
        }

        // MARK: Search

        private func applyMatches() {
            guard let view, let config else { return }
            let state = (config.matches.count, config.matchAt)
            guard state != (lastMatches.count, lastMatches.at) else { return }
            lastMatches = (state.0, state.1)
            view.highlightedSelections = config.matches.isEmpty ? nil : config.matches
            if config.matches.isEmpty {
                view.clearSelection()
            }
        }

        func reveal(_ selection: PDFSelection) {
            guard let view else { return }
            view.setCurrentSelection(selection, animate: true)
            view.go(to: selection)
        }

        // MARK: Navigation

        func go(to index: Int) {
            guard let view, let page = view.document?.page(at: index) else { return }
            view.go(to: page)
        }

        func step(_ direction: Int) {
            guard let view else { return }
            if direction > 0, view.canGoToNextPage {
                view.goToNextPage(nil)
            } else if direction < 0, view.canGoToPreviousPage {
                view.goToPreviousPage(nil)
            }
        }

        private var zoomedIn: Bool {
            guard let view else { return false }
            return view.scaleFactor > view.scaleFactorForSizeToFit * 1.05 && !view.autoScales
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let x = gesture.location(in: view).x / max(1, view.bounds.width)
            if config?.prefs.layout == .paged, !zoomedIn, x < 0.22 || x > 0.78 {
                step(x < 0.5 ? -1 : 1)
            } else {
                model.chromeVisible.toggle()
            }
        }

        @objc func swiped(_ gesture: UISwipeGestureRecognizer) {
            guard !zoomedIn else { return }
            step(gesture.direction == .left ? 1 : -1)
        }

        @objc func pageChanged() {
            guard let view, let current = view.currentPage, let index = view.document?.index(for: current) else {
                return
            }
            model.pageChanged(to: index)
            reportPages()
            if config?.prefs.crop == true {
                applyCrop(enabled: true)
            }
        }

        private func reportPages() {
            guard let view, let document = view.document, let current = view.currentPage else { return }
            let index = document.index(for: current)
            var shown = [index]
            if view.displayMode == .twoUp {
                shown = view.visiblePages.map { document.index(for: $0) }.sorted()
            }
            model.shown(shown.isEmpty ? [index] : shown)
        }

        @objc func scaleChanged() {
            guard !applying, let view, !view.autoScales else { return }
            model.setFit(.custom, zoom: Double(view.scaleFactor))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
