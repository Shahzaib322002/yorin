import Foundation

/// Where the Minimal overlay's page slider (and the shortcuts/chapter column with it) sits.
/// Setting `reader_minimal_slider_side`.
public enum ReaderMinimalSliderSide: String, CaseIterable, Sendable {
    case left
    case right
    case bottom

    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .left
    }
}

/// How high the side column sits. Setting `reader_minimal_slider_placement`; it only applies to
/// the left and right sides.
public enum ReaderMinimalSliderPlacement: String, CaseIterable, Sendable {
    case low
    case lowerMiddle
    case middle
    case high

    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .low
    }

    /// How far up the free space the column sits: 0 is the bottom, 1 the top. Lower middle is
    /// halfway between low and middle.
    public var fraction: Double {
        switch self {
        case .low: 0
        case .lowerMiddle: 0.25
        case .middle: 0.5
        case .high: 1
        }
    }
}

/// Which edge the settings gear and its buttons sit on. Setting `reader_minimal_buttons_side`,
/// stored only once the reader picks; until then it follows the slider.
public enum ReaderMinimalButtonsSide: String, CaseIterable, Sendable {
    case left
    case right

    /// The stored choice, or nil for an unknown or missing value.
    public init?(stored: String?) {
        guard let stored, let side = Self(rawValue: stored) else { return nil }
        self = side
    }

    /// What the buttons did before the setting existed: opposite the slider (right for a left or
    /// bottom slider, left for a right slider).
    public static func standard(sliderSide: ReaderMinimalSliderSide) -> ReaderMinimalButtonsSide {
        sliderSide == .right ? .left : .right
    }

    /// The side to use: the stored choice, else the standard one.
    public static func resolved(stored: String?, sliderSide: ReaderMinimalSliderSide) -> ReaderMinimalButtonsSide {
        Self(stored: stored) ?? standard(sliderSide: sliderSide)
    }

    /// Whether the buttons and the slider column share an edge (and so stack). With the slider at
    /// the bottom, the shortcuts and chapter column still sits on the left.
    public func sharesEdge(with sliderSide: ReaderMinimalSliderSide) -> Bool {
        self == (sliderSide == .right ? .right : .left)
    }
}

/// Layout maths of the Minimal overlay's columns, in points.
public enum ReaderMinimalLayout {
    /// Height of the gear and `buttonCount` buttons under it (44 each, 8 apart).
    public static func buttonsHeight(buttonCount: Int) -> Double {
        44 + Double(max(buttonCount, 0)) * 52
    }

    /// The side slider's height: a fifth of the container, within what is left after the top bar,
    /// the shortcuts button, chapter buttons, a bottom slider and (when stacked on the same edge)
    /// the buttons above it. Never under 60.
    public static func sliderHeight(
        container: Double,
        showsChapters: Bool,
        bottomSlider: Bool,
        stackedButtonsHeight: Double
    ) -> Double {
        var reserved = 8.0 + 52 + 8 + 44 + 8
        if showsChapters {
            reserved += 88 + 8
        }
        if bottomSlider {
            reserved += 52
        }
        if stackedButtonsHeight > 0 {
            reserved += stackedButtonsHeight + 8
        }
        let fitting = max(container - reserved, 60)
        return min(min(max(container * 0.22, 110), 220), fitting)
    }

    /// The top offset of a column `length` tall in `free` points when sitting at `fraction`
    /// (0 bottom, 1 top).
    public static func topOffset(free: Double, length: Double, fraction: Double) -> Double {
        max(free - length, 0) * (1 - min(max(fraction, 0), 1))
    }
}

/// A button the Minimal overlay can show under the settings gear.
public enum ReaderMinimalButton: String, CaseIterable, Sendable {
    case rotationLock
    case cropBorders
    case bookmarkChapter
    case bookmarkPage
    case readingMode
    case chapters
    case sleepTimer
    case autoScroll
    case sharePage
    case savePage
    case stylisedScreenshot
    case longScreenshot

    /// How many buttons fit under the gear.
    public static let maxCount = 3

    /// The matching shortcut action, for the buttons that reuse one.
    public var shortcutAction: ReaderShortcutAction? {
        switch self {
        case .rotationLock, .bookmarkChapter: nil
        case .cropBorders: .cropBorders
        case .bookmarkPage: .bookmarkPage
        case .readingMode: .readingMode
        case .chapters: .chapters
        case .sleepTimer: .sleepTimer
        case .autoScroll: .autoScroll
        case .sharePage: .sharePage
        case .savePage: .savePage
        case .stylisedScreenshot: .stylisedScreenshot
        case .longScreenshot: .longScreenshot
        }
    }

    /// Whether the button applies now (as `ReaderShortcutAction.isAvailable`; the rest always do).
    public func isAvailable(longStrip: Bool, hasPage: Bool) -> Bool {
        shortcutAction?.isAvailable(longStrip: longStrip, hasPage: hasPage) ?? true
    }

    /// The list from stored ids: unknown ids and repeats dropped, cut to `maxCount`.
    public static func list(rawValues: [String]) -> [ReaderMinimalButton] {
        var seen = Set<ReaderMinimalButton>()
        var result: [ReaderMinimalButton] = []
        for value in rawValues {
            guard let button = ReaderMinimalButton(rawValue: value), seen.insert(button).inserted else { continue }
            result.append(button)
            if result.count == maxCount {
                break
            }
        }
        return result
    }

    /// The list of a reader that never chose one: what the "Show on screen" toggles showed.
    public static func migrated(
        showRotationLock: Bool,
        showCropBorders: Bool,
        rotationLockSupported: Bool
    ) -> [ReaderMinimalButton] {
        var result: [ReaderMinimalButton] = []
        if showRotationLock, rotationLockSupported {
            result.append(.rotationLock)
        }
        if showCropBorders {
            result.append(.cropBorders)
        }
        return result
    }
}

/// The horizontal page slider of the Minimal overlay's bottom position.
public enum ReaderMinimalSlider {
    /// The page under a touch `x` points along a track `width` wide. Left to right, page 1 is at
    /// the left edge; right to left it is at the right edge.
    public static func page(at x: Double, width: Double, count: Int, rightToLeft: Bool, thumb: Double = 22) -> Int {
        guard count > 1 else { return 0 }
        let usable = max(width - thumb, 1)
        var fraction = min(max((x - thumb / 2) / usable, 0), 1)
        if rightToLeft {
            fraction = 1 - fraction
        }
        return Int((fraction * Double(count - 1)).rounded())
    }

    /// How much of the track, measured from the edge page 1 is at, is filled for page `index`.
    public static func fraction(of index: Int, count: Int) -> Double {
        guard count > 1 else { return 0 }
        return Double(min(max(index, 0), count - 1)) / Double(count - 1)
    }
}
