import CoreGraphics

/// J2K's reading modes (`ReadingModeType`); raw values are its preference values, stored in
/// the manga's viewer flags.
enum ReadingMode: Int, CaseIterable, Identifiable {
    case `default` = 0
    case leftToRight = 1
    case rightToLeft = 2
    case vertical = 3
    case webtoon = 4
    case continuousVertical = 5

    var id: Int {
        rawValue
    }

    static let mask = 7

    var title: String {
        switch self {
        case .default: "Default"
        case .leftToRight: "Left to right"
        case .rightToLeft: "Right to left"
        case .vertical: "Vertical"
        case .webtoon: "Long strip"
        case .continuousVertical: "Continuous vertical"
        }
    }

    var systemImage: String {
        switch self {
        case .default: "book"
        case .leftToRight: "arrow.right.square"
        case .rightToLeft: "arrow.left.square"
        case .vertical: "arrow.down.square"
        case .webtoon: "rectangle.portrait.arrowtriangle.2.inward"
        case .continuousVertical: "arrow.down.to.line.compact"
        }
    }

    var isWebtoon: Bool {
        self == .webtoon || self == .continuousVertical
    }

    /// The mode a manga reads in: its own setting, or the app default.
    static func effective(viewerFlags: Int, default fallback: ReadingMode) -> ReadingMode {
        let own = ReadingMode(rawValue: viewerFlags & mask) ?? .default
        return own == .default ? (fallback == .default ? .rightToLeft : fallback) : own
    }
}

/// J2K's tap zones (`viewer/navigation/*Navigation.kt`). Regions are fractions of the screen;
/// anywhere not covered opens the menu.
enum TapNavigation: Int, CaseIterable, Identifiable {
    case `default` = 0
    case lShaped = 1
    case kindlish = 2
    case edge = 3
    case rightAndLeft = 4
    case disabled = 5

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .default: "Default"
        case .lShaped: "L shaped"
        case .kindlish: "Kindle-ish"
        case .edge: "Edge"
        case .rightAndLeft: "Right and left"
        case .disabled: "Disabled"
        }
    }

    enum Region: Equatable {
        case next, previous, left, right, menu
    }

    /// J2K's tapping inversion (`TappingInvertMode`).
    struct Inversion: OptionSet, Hashable {
        let rawValue: Int
        static let horizontal = Inversion(rawValue: 1)
        static let vertical = Inversion(rawValue: 2)
    }

    /// The zones as fractions of the screen, before any inversion. The rest opens the menu.
    var regions: [(CGRect, Region)] {
        switch self {
        case .default, .lShaped:
            [
                (CGRect(x: 0, y: 0.33, width: 0.33, height: 0.33), .previous),
                (CGRect(x: 0, y: 0, width: 1, height: 0.33), .previous),
                (CGRect(x: 0.66, y: 0.33, width: 0.34, height: 0.33), .next),
                (CGRect(x: 0, y: 0.66, width: 1, height: 0.34), .next),
            ]
        case .kindlish:
            [
                (CGRect(x: 0.33, y: 0.33, width: 0.67, height: 0.67), .next),
                (CGRect(x: 0, y: 0.33, width: 0.33, height: 0.67), .previous),
            ]
        case .edge:
            [
                (CGRect(x: 0, y: 0, width: 0.33, height: 1), .next),
                (CGRect(x: 0.33, y: 0.66, width: 0.33, height: 0.34), .previous),
                (CGRect(x: 0.66, y: 0, width: 0.34, height: 1), .next),
            ]
        case .rightAndLeft:
            [
                (CGRect(x: 0, y: 0, width: 0.33, height: 1), .left),
                (CGRect(x: 0.66, y: 0, width: 0.34, height: 1), .right),
            ]
        case .disabled:
            []
        }
    }

    /// What a tap at `point` (0…1 in both axes) does.
    func region(at point: CGPoint, inversion: Inversion = []) -> Region {
        var point = point
        if inversion.contains(.horizontal) {
            point.x = 1 - point.x
        }
        if inversion.contains(.vertical) {
            point.y = 1 - point.y
        }
        return regions.first { $0.0.contains(point) }?.1 ?? .menu
    }

    /// The zones as drawn on screen with `inversion` applied, each with whether it goes
    /// forward (+1) or back (-1) in `mode`, for J2K's tap zones overlay.
    func overlayRegions(inversion: Inversion, mode: ReadingMode) -> [(rect: CGRect, step: Int)] {
        regions.map { rect, region in
            var rect = rect
            if inversion.contains(.horizontal) {
                rect.origin.x = 1 - rect.maxX
            }
            if inversion.contains(.vertical) {
                rect.origin.y = 1 - rect.maxY
            }
            return (rect, Self.step(for: region, mode: mode))
        }
    }

    /// J2K's default per viewer: right-and-left for horizontal pagers, L shaped otherwise.
    static func resolved(_ setting: TapNavigation, mode: ReadingMode) -> TapNavigation {
        guard setting == .default else { return setting }
        return mode == .leftToRight || mode == .rightToLeft ? .rightAndLeft : .lShaped
    }

    /// Turns a region into "go forward" (+1), "go back" (-1) or menu (0) for a reading mode.
    /// Left and right are physical: in right-to-left, left means the next page.
    static func step(for region: Region, mode: ReadingMode) -> Int {
        switch region {
        case .next: 1
        case .previous: -1
        case .left: mode == .rightToLeft ? 1 : -1
        case .right: mode == .rightToLeft ? -1 : 1
        case .menu: 0
        }
    }
}

/// J2K's reader background (`ReaderBackgroundColor`).
enum ReaderBackground: Int, CaseIterable, Identifiable {
    case white = 0
    case black = 1
    case smartPage = 2
    case smartTheme = 3
    case gray = 4

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .white: "White"
        case .black: "Black"
        case .gray: "Gray"
        case .smartPage: "Smart (by page)"
        case .smartTheme: "Smart (by page and theme)"
        }
    }
}

/// Where the reader's page slider sits: J2K's horizontal bar at the bottom, or its vertical
/// seekbar docked on a side of the screen with a tick per page.
enum ReaderSliderPlacement: String, CaseIterable, Identifiable {
    case bottom
    case right
    case left

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .bottom: "Bottom"
        case .right: "Side (right)"
        case .left: "Side (left)"
        }
    }

    var isVertical: Bool {
        self != .bottom
    }
}

/// Long strip scrolling rules: J2K's tap scroll distance and limits on how far a fling carries.
enum StripScrolling {
    /// J2K's `WebtoonViewer.scrollDistance`: three quarters of the screen per tap.
    static let tapFraction: CGFloat = 0.75

    /// The longest a fling may travel, in screen heights. iOS momentum runs much further than
    /// Android's RecyclerView fling, so a quick flick would otherwise skip whole pages.
    static let maxFlingScreens: CGFloat = 2.5

    /// The offset a tap scroll goes to: `fraction` of the viewport forward or back, kept inside
    /// the content. Zoomed in, the screen shows `1 / zoom` of the viewport, and the tap scrolls by
    /// that much less.
    static func tapTarget(
        offset: CGFloat,
        viewport: CGFloat,
        content: CGFloat,
        forward: Bool,
        zoom: CGFloat = 1
    ) -> CGFloat {
        let distance = viewport * tapFraction / max(zoom, 1)
        let maxOffset = max(0, content - viewport)
        return min(max(0, offset + (forward ? distance : -distance)), maxOffset)
    }

    /// Where a fling from `offset` that would end at `proposed` stops instead: no more than
    /// `maxFlingScreens` away, and never carried through a chapter transition. `transitions` are
    /// the transition pages' spans in content coordinates. Going forward, a transition still below
    /// the screen stops the fling with its top at the bottom edge; one already on screen lets the
    /// fling reach the next chapter's first page but no further. Going back mirrors that.
    static func flingTarget(
        offset: CGFloat,
        proposed: CGFloat,
        viewport: CGFloat,
        transitions: [ClosedRange<CGFloat>]
    ) -> CGFloat {
        let limit = viewport * maxFlingScreens
        var target = min(max(proposed, offset - limit), offset + limit)
        if target > offset {
            for span in transitions.sorted(by: { $0.lowerBound < $1.lowerBound }) where span.upperBound > offset + 1 {
                let stop = span.lowerBound > offset + viewport ? span.lowerBound - viewport : span.upperBound
                target = min(target, max(stop, offset))
                break
            }
        } else if target < offset {
            for span in transitions.sorted(by: { $0.upperBound > $1.upperBound }) where span.lowerBound < offset - 1 {
                let stop = span.upperBound <= offset ? span.upperBound : span.lowerBound - viewport
                target = max(target, min(stop, offset))
                break
            }
        }
        return target
    }

    // MARK: Layout

    /// The items' spans down the strip, one after another with `gap` between them.
    static func spans(heights: [CGFloat], gap: CGFloat) -> [ClosedRange<CGFloat>] {
        var top: CGFloat = 0
        return heights.map { height in
            defer { top += height + gap }
            return top ... top + max(height, 0)
        }
    }

    /// A page's height in the strip: from its width over height once known, else a fixed
    /// placeholder, so an unloaded page keeps one height until its image arrives.
    static func pageHeight(aspectRatio: CGFloat?, width: CGFloat, placeholder: CGFloat) -> CGFloat {
        guard let aspectRatio, aspectRatio > 0, width > 0 else { return placeholder }
        return (width / aspectRatio).rounded(.toNearestOrAwayFromZero)
    }

    /// Where a page's image goes in its place in the strip: always the full width, from the top,
    /// at the image's own shape. Never fitted inside the place, which would shrink the page with
    /// black bars beside it whenever the place is a little off (a placeholder height until the
    /// layout catches up, rounding); what does not fit is clipped instead.
    static func imageFrame(aspectRatio: CGFloat?, in size: CGSize) -> CGRect {
        guard let aspectRatio, aspectRatio > 0, aspectRatio.isFinite else { return CGRect(origin: .zero, size: size) }
        return CGRect(x: 0, y: 0, width: size.width, height: size.width / aspectRatio)
    }

    /// The item at content height `y`: the one spanning it, the next one when `y` falls in a gap,
    /// the last one past the end. Nil without items.
    static func index(at y: CGFloat, in spans: [ClosedRange<CGFloat>]) -> Int? {
        guard !spans.isEmpty else { return nil }
        var low = 0
        var high = spans.count - 1
        // The first item ending below `y`.
        while low < high {
            let middle = (low + high) / 2
            if spans[middle].upperBound <= y {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// The item being read: J2K reads the page crossing a line a third of the way down the screen.
    static func currentIndex(offset: CGFloat, viewport: CGFloat, spans: [ClosedRange<CGFloat>]) -> Int? {
        index(at: offset + viewport / 3, in: spans)
    }

    /// What stays put on screen when items change height: the first item whose top is on screen,
    /// else the one covering the whole screen, with its top's distance below the screen's top.
    /// Pages above it growing or shrinking as they load then push the content above, never what
    /// is being read (J2K's RecyclerView keeps its anchor view in place the same way).
    static func anchor(
        offset: CGFloat,
        viewport: CGFloat,
        spans: [ClosedRange<CGFloat>]
    ) -> (index: Int, distance: CGFloat)? {
        guard let top = index(at: offset, in: spans) else { return nil }
        var anchor = top
        if spans[top].lowerBound < offset - 0.5, top + 1 < spans.count,
           spans[top + 1].lowerBound < offset + viewport {
            anchor = top + 1
        }
        return (anchor, spans[anchor].lowerBound - offset)
    }

    /// The offset that puts the anchor back where it was on screen after the items' spans
    /// changed to `spans`.
    static func compensatedOffset(anchor: (index: Int, distance: CGFloat), spans: [ClosedRange<CGFloat>]) -> CGFloat? {
        guard spans.indices.contains(anchor.index) else { return nil }
        return spans[anchor.index].lowerBound - anchor.distance
    }

    /// The offset showing item `index` at the top of the screen, kept inside the content.
    static func jumpOffset(to index: Int, spans: [ClosedRange<CGFloat>], viewport: CGFloat) -> CGFloat {
        guard spans.indices.contains(index), let end = spans.last?.upperBound else { return 0 }
        return max(0, min(spans[index].lowerBound, end - viewport))
    }
}

/// J2K's marquee title (`TextUtils.TruncateAt.MARQUEE`): an overflowing title rests, then
/// scrolls left until its copy comes round, and repeats.
enum Marquee {
    static let gap: CGFloat = 48
    /// Points per second.
    static let speed: CGFloat = 30
    /// Seconds at rest before each pass.
    static let pause: Double = 1.5

    /// The title's horizontal offset `elapsed` seconds in (0 when it fits).
    static func offset(elapsed: Double, textWidth: CGFloat, containerWidth: CGFloat) -> CGFloat {
        guard textWidth > containerWidth, elapsed > 0 else { return 0 }
        let distance = textWidth + gap
        let travel = Double(distance / speed)
        let cycle = elapsed.truncatingRemainder(dividingBy: pause + travel)
        guard cycle > pause else { return 0 }
        return -CGFloat(cycle - pause) * speed
    }
}

/// J2K's `ViewerNavigation.TappingInvertMode`, stored by name.
enum TappingInvert: String, CaseIterable, Identifiable {
    case none = "NONE"
    case horizontal = "HORIZONTAL"
    case vertical = "VERTICAL"
    case both = "BOTH"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .none: "None"
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        case .both: "Both"
        }
    }

    var inversion: TapNavigation.Inversion {
        switch self {
        case .none: []
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .both: [.horizontal, .vertical]
        }
    }
}
