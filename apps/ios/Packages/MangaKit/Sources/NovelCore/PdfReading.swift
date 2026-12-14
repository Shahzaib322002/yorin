import Foundation

/// The rules around the PDF reader as plain functions. Port of `apps/desktop/src/lib/novels/pdf.ts` (the reference
/// for the look and the numbers): fit and zoom, spreads, margin cropping, themes, the status line and the outline.
/// A PDF is one chapter; the locator is `{"chapter": <id>, "page": <0-based page>}` and the progress
/// `(page + 1) / total`.
public enum PdfReading {
    public static let minZoom = 0.25
    public static let maxZoom = 5.0
    public static let zoomStepFactor = 1.25
    public static let minSearch = 2

    public static func clampPage(_ page: Int, total: Int) -> Int {
        min(max(0, page), max(0, total - 1))
    }

    /// `(page + 1) / total`, 0 for an empty document.
    public static func progress(page: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, Double(clampPage(page, total: total) + 1) / Double(total))
    }

    public static func clampZoom(_ zoom: Double) -> Double {
        min(maxZoom, max(minZoom, zoom))
    }

    /// The saved page index kept inside the document; the first page when the locator has none.
    public static func page(fromLocator locator: String?, total: Int) -> Int {
        var page = 0
        if let data = locator?.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let number = object["page"] as? NSNumber, number.doubleValue.isFinite {
            page = Int(number.doubleValue.rounded(.down))
        }
        return clampPage(page, total: total)
    }

    // MARK: Fit

    public struct Size: Equatable, Sendable {
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    public enum Fit: String, Codable, Sendable, CaseIterable { case width, page, custom }

    /// Points to screen points for a page of `page` size in a `box`.
    public static func fitScale(_ fit: Fit, zoom: Double, page: Size, box: Size) -> Double {
        guard page.width > 0, page.height > 0 else { return 1 }
        if fit == .custom {
            return clampZoom(zoom)
        }
        let width = max(1, box.width) / page.width
        let scale = fit == .width ? width : min(width, max(1, box.height) / page.height)
        return clampZoom(scale)
    }

    /// One zoom step in (`1`) or out (`-1`) from the scale in use; the result is a custom zoom.
    public static func zoomStep(from scale: Double, direction: Int) -> Double {
        let next = direction >= 0 ? scale * zoomStepFactor : scale / zoomStepFactor
        return (clampZoom(next) * 1000).rounded() / 1000
    }

    public static func fitLabel(_ fit: Fit, scale: Double) -> String {
        switch fit {
        case .width: "Fit width"
        case .page: "Fit page"
        case .custom: "\(Int((scale * 100).rounded()))%"
        }
    }

    /// What is remembered for one book: how it fits and the zoom used when the fit is custom.
    public struct BookPrefs: Codable, Equatable, Sendable {
        public var fit: Fit
        public var zoom: Double

        public init(fit: Fit = .page, zoom: Double = 1) {
            self.fit = fit
            self.zoom = clampZoom(zoom)
        }

        /// Whatever was saved (`nil`, bad JSON, odd values) gives a usable value; the default is the whole page.
        public static func decode(_ json: String?) -> BookPrefs {
            guard let data = json?.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return BookPrefs() }
            let fit = (object["fit"] as? String).flatMap(Fit.init(rawValue:)) ?? .page
            let zoomValue = (object["zoom"] as? NSNumber)?.doubleValue
            let zoom = zoomValue.flatMap { $0.isFinite ? $0 : nil } ?? 1
            return BookPrefs(fit: fit, zoom: zoom)
        }

        public var json: String {
            let data = try? JSONEncoder().encode(self)
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
    }

    // MARK: View preferences

    public enum Layout: String, Codable, Sendable, CaseIterable { case paged, scroll }
    public enum Spread: String, Codable, Sendable, CaseIterable { case auto, off, on }

    public enum Theme: String, Codable, Sendable, CaseIterable {
        case paper, sepia, night, black

        /// The desk and ink colours (`#RRGGBB`), the web reader's own.
        public var desk: (bg: String, fg: String) {
            switch self {
            case .paper: ("#FBF8F1", "#1E1F55")
            case .sepia: ("#F2E6CF", "#3B2E1E")
            case .night: ("#17131F", "#E9DFCB")
            case .black: ("#000000", "#C9C6B4")
            }
        }

        /// Night and Black turn the page bitmap inside out and the hue back, so photos stay plausible.
        public var inverts: Bool {
            self == .night || self == .black
        }

        /// How much the page keeps of its own white when inverted (Night keeps a little light: 0.9 of the way).
        public var invertStrength: Double {
            switch self {
            case .night: 0.9
            case .black: 1
            default: 0
            }
        }

        /// Sepia warms the page; strength 0 for the others.
        public var warmth: Double {
            self == .sepia ? 0.38 : 0
        }
    }

    public static let minBrightness = 0.5
    public static let maxBrightness = 1.2

    public static func clampBrightness(_ value: Double) -> Double {
        value.isFinite ? min(maxBrightness, max(minBrightness, value)) : 1
    }

    /// How every PDF is shown (the same for all books).
    public struct ViewPrefs: Codable, Equatable, Sendable {
        public var layout: Layout = .paged
        public var spread: Spread = .auto
        /// Page 1 stays alone, so the pairs fall as in a printed book.
        public var coverAlone = true
        public var theme: Theme = .paper
        /// 0.5 to 1.2; 1 leaves the page as it is.
        public var brightness = 1.0
        /// Trim blank margins.
        public var crop = false

        public init() {}

        public static func decode(_ json: String?) -> ViewPrefs {
            var prefs = ViewPrefs()
            guard let data = json?.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return prefs }
            prefs.layout = (object["layout"] as? String).flatMap(Layout.init(rawValue:)) ?? .paged
            prefs.spread = (object["spread"] as? String).flatMap(Spread.init(rawValue:)) ?? .auto
            prefs.coverAlone = object["coverAlone"] as? Bool ?? true
            prefs.theme = (object["theme"] as? String).flatMap(Theme.init(rawValue:)) ?? .paper
            prefs.brightness = clampBrightness((object["brightness"] as? NSNumber)?.doubleValue ?? 1)
            prefs.crop = object["crop"] as? Bool ?? false
            return prefs
        }

        public var json: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try? encoder.encode(self)
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
    }

    /// Whether two pages show side by side: always, never, or when the box is clearly wider than tall.
    public static func usesSpread(_ mode: Spread, boxW: Double, boxH: Double, total: Int) -> Bool {
        if total < 2 || mode == .off {
            return false
        }
        if mode == .on {
            return true
        }
        return boxW >= 600 && boxW >= boxH * 1.3
    }

    // MARK: Margins

    /// A part of a page as fractions of its width and height, measured from the top left.
    public struct Rect: Equatable, Sendable {
        public var x0: Double
        public var y0: Double
        public var x1: Double
        public var y1: Double

        public init(x0: Double, y0: Double, x1: Double, y1: Double) {
            self.x0 = x0
            self.y0 = y0
            self.x1 = x1
            self.y1 = y1
        }

        public static let full = Rect(x0: 0, y0: 0, x1: 1, y1: 1)
    }

    /// The area of a rendered page (RGBA, 4 bytes a pixel, on white) that holds ink; the rest is blank margin. A row
    /// or column counts when at least two pixels are clearly darker than paper, so a stray speck does not hold the
    /// margin. Blank pages and pages that would lose almost nothing give the whole page. Padded by 1.5%.
    public static func cropRect(rgba data: [UInt8], width: Int, height: Int) -> Rect {
        guard width >= 8, height >= 8, data.count >= width * height * 4 else { return .full }
        var rows = [Int](repeating: 0, count: height)
        var cols = [Int](repeating: 0, count: width)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let base = (y * width + x) * 4
                if data[base + 3] > 16, min(data[base], data[base + 1], data[base + 2]) < 215 {
                    rows[y] += 1
                    cols[x] += 1
                }
            }
        }
        guard let x0 = cols.firstIndex(where: { $0 >= 2 }), let x1 = cols.lastIndex(where: { $0 >= 2 }),
              let y0 = rows.firstIndex(where: { $0 >= 2 }), let y1 = rows.lastIndex(where: { $0 >= 2 }),
              x1 > x0, y1 > y0 else { return .full }
        let pad = 0.015
        let rect = Rect(
            x0: max(0, Double(x0) / Double(width) - pad),
            y0: max(0, Double(y0) / Double(height) - pad),
            x1: min(1, Double(x1 + 1) / Double(width) + pad),
            y1: min(1, Double(y1 + 1) / Double(height) + pad)
        )
        let kept = (rect.x1 - rect.x0) * (rect.y1 - rect.y0)
        // A page that is nearly all ink, or one with a lone mark in a corner, is shown whole.
        if kept > 0.96 || rect.x1 - rect.x0 < 0.2 || rect.y1 - rect.y0 < 0.2 {
            return .full
        }
        return rect
    }

    public struct Box: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
    }

    /// The part of a page (`x`, `y` from the bottom left, as PDF boxes are) that is shown for `rect`.
    public static func croppedBox(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        rect: Rect
    ) -> Box {
        Box(
            x: x + width * rect.x0,
            y: y + height * (1 - rect.y1),
            width: max(1, width * (rect.x1 - rect.x0)),
            height: max(1, height * (rect.y1 - rect.y0))
        )
    }

    // MARK: Status

    /// "p. 12 / 340 · 3%", or "pp. 12–13 / 340 · 3%" when two pages are shown. `pages` are 0-based indexes.
    public static func statusLine(pages: [Int], total: Int) -> String {
        guard total > 0, let first = pages.min(), let last = pages.max() else { return "" }
        let percent = Int((progress(page: last, total: total) * 100).rounded(.down))
        let place = first == last ? "p. \(first + 1)" : "pp. \(first + 1)\u{2013}\(last + 1)"
        return "\(place) / \(total) \u{B7} \(percent)%"
    }

    // MARK: Outline

    /// An outline node as PDFKit gives it: a title, the page it points to (0-based, nil without one), children.
    public struct RawOutline: Sendable {
        public var title: String
        public var page: Int?
        public var children: [RawOutline]

        public init(title: String, page: Int?, children: [RawOutline] = []) {
            self.title = title
            self.page = page
            self.children = children
        }
    }

    public struct OutlineEntry: Equatable, Sendable, Identifiable {
        public var title: String
        /// 0-based page index.
        public var page: Int
        public var depth: Int
        public var id: String

        public init(title: String, page: Int, depth: Int, id: String) {
            self.title = title
            self.page = page
            self.depth = depth
            self.id = id
        }
    }

    /// The outline flattened in reading order with its depth. A node without a title or a page inside the document is
    /// dropped but its children stay, one level up. Titles are trimmed and their blanks folded.
    public static func outlineEntries(_ nodes: [RawOutline], total: Int) -> [OutlineEntry] {
        var out: [OutlineEntry] = []
        func walk(_ list: [RawOutline], depth: Int) {
            for node in list {
                let title = node.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let shown = !title.isEmpty && node.page.map { $0 >= 0 && $0 < total } == true
                if shown, let page = node.page {
                    out.append(OutlineEntry(title: title, page: page, depth: depth, id: "o\(out.count)"))
                }
                walk(node.children, depth: shown ? depth + 1 : depth)
            }
        }
        walk(nodes, depth: 0)
        return out
    }

    /// The entry that holds `page`: the last one at or before it.
    public static func currentEntry(in entries: [OutlineEntry], page: Int) -> OutlineEntry? {
        entries.last { $0.page <= page }
    }

    /// Entries whose title contains `query` (case and accents ignored); all of them for a blank query.
    public static func filter(_ entries: [OutlineEntry], query: String) -> [OutlineEntry] {
        let needle = fold(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else { return entries }
        return entries.filter { fold($0.title).contains(needle) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: Search

    /// The hit after or before `current` (wrapping), or the first/last when there is no current one; -1 for none.
    public static func stepHit(count: Int, current: Int, direction: Int) -> Int {
        guard count > 0 else { return -1 }
        if current < 0 {
            return direction >= 0 ? 0 : count - 1
        }
        return ((current + direction) % count + count) % count
    }

    /// The first hit on or after `page` (so a search starts where the reader is), else the first one.
    public static func firstHit(pages: [Int], from page: Int) -> Int {
        guard !pages.isEmpty else { return -1 }
        return pages.firstIndex { $0 >= page } ?? 0
    }
}
