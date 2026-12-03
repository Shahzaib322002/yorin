import SwiftUI
import UIKit

/// Panel by panel reading in the paged viewers: next zooms the page to its next panel in reading
/// order, past the last panel the page turns; previous goes back the same way, through the whole
/// page. Panels are found on the device (`PanelDetector`), off the main thread, and kept per page
/// image; until they are found a page reads as a normal page. Remembered per series, in the
/// series' viewer flags.
struct PanelReadingOptions: Equatable {
    /// Manga mode: panels in a row read right to left.
    var rightToLeft: Bool
    /// One per image of the page, left to right on screen; the panels are kept under these.
    var keys: [String]
}

/// The panels found per page image, so a page shown again needs no new detection.
@MainActor
enum PanelCache {
    private static var panels: [String: [CGRect]] = [:]
    private static var order: [String] = []
    private static let limit = 300

    static func panels(for key: String) -> [CGRect]? {
        panels[key]
    }

    static func store(_ found: [CGRect], for key: String) {
        if panels.updateValue(found, forKey: key) == nil {
            order.append(key)
        }
        while order.count > limit {
            panels[order.removeFirst()] = nil
        }
    }
}

/// Where a page is in panel by panel reading.
struct PanelPlayback {
    /// Per image, left to right on screen, in fractions of the image; nil until found.
    var found: [[CGRect]]?
    /// The panel zoomed to; nil shows the whole page.
    var index: Int?
    var detection: Task<Void, Never>?
    var needsDetection = false
}

extension ReaderModel {
    /// Whether this series reads panel by panel now: on for the series, in a paged mode.
    var panelByPanel: Bool {
        seriesFlags.panelByPanel && !readingMode.isWebtoon
    }

    /// What a page of `pages` needs to read panel by panel, nil when it is off.
    func panelReading(for pages: [ReaderPage], cropped: Bool) -> PanelReadingOptions? {
        guard panelByPanel else { return nil }
        return PanelReadingOptions(
            rightToLeft: readingMode == .rightToLeft,
            keys: pages.map { "\($0.id)|\(cropped)" }
        )
    }

    /// Turns panel by panel reading on or off for this series.
    func setPanelByPanel(_ on: Bool, app: AppModel, preferences: AppPreferences) async {
        var flags = seriesFlags
        flags.panelByPanel = on
        await setSeriesFlags(flags, app: app, preferences: preferences)
    }
}

extension PageZoomView {
    /// How long the zoom from panel to panel takes, before `ReaderZoom.animate`'s easing.
    private static let panelDuration: TimeInterval = 0.6

    /// Asks for panels again once laid out (new images, or panel reading turned on or off).
    func panelInputsChanged() {
        panels.detection?.cancel()
        panels.found = nil
        panels.index = nil
        panels.needsDetection = true
        setNeedsLayout()
    }

    /// Finds the page's panels, from the cache or off the main thread.
    func detectPanelsIfNeeded() {
        guard panels.needsDetection else { return }
        panels.needsDetection = false
        guard let options = panelReading, options.keys.count == images.count, !images.isEmpty else { return }
        let keys = options.keys.map { "\($0)|\(options.rightToLeft ? "rtl" : "ltr")" }
        let cached = keys.compactMap(PanelCache.panels(for:))
        if cached.count == keys.count {
            panels.found = cached
            return
        }
        let sources = images
        let rightToLeft = options.rightToLeft
        panels.detection = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                sources.map { image in
                    image.cgImage.map { PanelDetector.panels(of: $0, rightToLeft: rightToLeft) }
                        ?? PanelDetector.wholePage
                }
            }.value
            guard !Task.isCancelled else { return }
            for (key, value) in zip(keys, found) {
                PanelCache.store(value, for: key)
            }
            guard let self, images.elementsEqual(sources, by: ===), panelReading == options else { return }
            panels.found = found
        }
    }

    /// The page's panels in reading order, in the unzoomed page's coordinates.
    private var panelRects: [CGRect] {
        guard let found = panels.found, let options = panelReading, found.count == imageViews.count else { return [] }
        let order = options.rightToLeft ? Array(found.indices.reversed()) : Array(found.indices)
        return order.flatMap { index in
            let frame = imageViews[index].frame
            return found[index].map { rect in
                CGRect(
                    x: frame.minX + rect.minX * frame.width,
                    y: frame.minY + rect.minY * frame.height,
                    width: rect.width * frame.width,
                    height: rect.height * frame.height
                )
            }
        }
    }

    /// Moves to the next (or previous) panel; false when the page should turn instead: panels not
    /// found yet, a page without panels, or past its last (or before the whole page).
    func stepPanel(forward: Bool) -> Bool {
        guard panelReading != nil else { return false }
        let rects = panelRects
        guard rects.count > 1 else { return false }
        let next: Int?
        switch (panels.index, forward) {
        case (nil, true):
            next = 0
        case (nil, false):
            return false
        case let (index?, true):
            guard index + 1 < rects.count else { return false }
            next = index + 1
        case let (index?, false):
            next = index > 0 ? index - 1 : nil
        }
        panels.index = next
        let duration = UIAccessibility.isReduceMotionEnabled ? 0 : Self.panelDuration
        if let next {
            let rect = rects[min(next, rects.count - 1)]
            ReaderZoom.animate(duration) { self.show(panel: rect) }
        } else {
            ReaderZoom.animate(duration) { self.showWholePage() }
        }
        return true
    }

    /// Back to the whole page, as it opened, when the page leaves the screen mid-way through.
    func leavePanels() {
        guard panels.index != nil else { return }
        panels.index = nil
        showWholePage()
    }

    /// Zooms so `panel` fills the screen as far as it can, centred.
    private func show(panel: CGRect) {
        guard panel.width > 0, panel.height > 0 else { return }
        let fit = min(bounds.width / panel.width, bounds.height / panel.height)
        let scale = min(max(fit, minimumZoomScale), maximumZoomScale)
        zoomScale = scale
        let lowerX = -contentInset.left
        let upperX = max(lowerX, contentSize.width - bounds.width + contentInset.right)
        let lowerY = -contentInset.top
        let upperY = max(lowerY, contentSize.height - bounds.height + contentInset.bottom)
        contentOffset = CGPoint(
            x: min(max(panel.midX * scale - bounds.width / 2, lowerX), upperX),
            y: min(max(panel.midY * scale - bounds.height / 2, lowerY), upperY)
        )
    }

    private func showWholePage() {
        zoomScale = minimumZoomScale
        contentOffset = ZoomMath.startOffset(content: contentSize, viewport: bounds.size, start: display.zoomStart)
    }
}
