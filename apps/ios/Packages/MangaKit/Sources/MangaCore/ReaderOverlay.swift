import Foundation

/// How the manga reader's overlay looks. Regular is the bars over the pages; Minimal is small
/// glass controls at the edges. Pure, so the other apps copy the rules and tests cover them.
public enum ReaderOverlayStyle: String, CaseIterable, Sendable {
    case regular
    case minimal
}

/// The elements the "Show on screen" settings switch.
public enum ReaderOverlayElement: String, CaseIterable, Sendable {
    case pageSlider
    case chapterButtons
    case rotationLock
    case cropBorders
    case pageNumber

    /// Whether `style` has this element at all (the setting then applies to it). Regular has no
    /// rotation lock or crop button of its own: they live in its quick settings.
    public func exists(in style: ReaderOverlayStyle) -> Bool {
        switch (self, style) {
        case (.rotationLock, .regular), (.cropBorders, .regular): false
        default: true
        }
    }
}

/// What the "Show on screen" toggles are set to.
public struct ReaderOverlayVisibility: Equatable, Sendable {
    public var pageSlider: Bool
    public var chapterButtons: Bool
    public var rotationLock: Bool
    public var cropBorders: Bool
    public var pageNumber: Bool

    public init(
        pageSlider: Bool = true,
        chapterButtons: Bool = true,
        rotationLock: Bool = true,
        cropBorders: Bool = false,
        pageNumber: Bool = false
    ) {
        self.pageSlider = pageSlider
        self.chapterButtons = chapterButtons
        self.rotationLock = rotationLock
        self.cropBorders = cropBorders
        self.pageNumber = pageNumber
    }

    public func isOn(_ element: ReaderOverlayElement) -> Bool {
        switch element {
        case .pageSlider: pageSlider
        case .chapterButtons: chapterButtons
        case .rotationLock: rotationLock
        case .cropBorders: cropBorders
        case .pageNumber: pageNumber
        }
    }

    /// Whether `element` is drawn in `style`: it exists there and its toggle is on. The page
    /// slider also needs a chapter of more than one page.
    public func shows(_ element: ReaderOverlayElement, in style: ReaderOverlayStyle, pageCount: Int = 2) -> Bool {
        guard element.exists(in: style), isOn(element) else { return false }
        return element != .pageSlider || pageCount > 1
    }
}

/// What a gesture on the shortcuts button does, or an entry of its menu.
public enum ReaderShortcutAction: String, CaseIterable, Sendable {
    case none
    case stylisedScreenshot
    case longScreenshot
    case bookmarkPage
    case autoScroll
    case selectText
    case savePage
    case sharePage
    case chapters
    case readingMode
    case sleepTimer
    case nextChapter
    case previousChapter
    case cropBorders

    /// The actions in the shortcuts menu, in order.
    public static let menuActions: [ReaderShortcutAction] = [
        .stylisedScreenshot, .longScreenshot, .bookmarkPage, .autoScroll, .selectText, .savePage, .sharePage,
        .chapters, .readingMode, .sleepTimer,
    ]

    /// The choices for a gesture: none, the menu's actions, then the extras.
    public static let pickerOrder: [ReaderShortcutAction] =
        [.none] + menuActions + [.nextChapter, .previousChapter, .cropBorders]

    /// Whether the action applies now: the long screenshot only in the long strip, and the page
    /// actions only with a page on screen.
    public func isAvailable(longStrip: Bool, hasPage: Bool) -> Bool {
        switch self {
        case .longScreenshot: longStrip
        case .bookmarkPage, .selectText, .savePage, .sharePage: hasPage
        default: true
        }
    }
}

/// The gestures on the shortcuts button that run a configurable action (a tap opens the menu).
public enum ReaderShortcutGesture: String, CaseIterable, Sendable {
    case longPress
    case doubleTap
    case swipeRight
    case swipeLeft

    /// The caption beside an action in the menu.
    public var hint: String {
        switch self {
        case .longPress: "long press"
        case .doubleTap: "double tap"
        case .swipeRight: "swipe →"
        case .swipeLeft: "swipe ←"
        }
    }

    public var defaultAction: ReaderShortcutAction {
        switch self {
        case .longPress: .stylisedScreenshot
        case .doubleTap: .bookmarkPage
        case .swipeRight: .nextChapter
        case .swipeLeft: .autoScroll
        }
    }

    /// The gesture a horizontal drag of `translation` points is, or nil when too short or more
    /// vertical than horizontal.
    public static func swipe(translationX: Double, translationY: Double, minimum: Double = 24) -> Self? {
        guard abs(translationX) >= minimum, abs(translationX) > abs(translationY) else { return nil }
        return translationX > 0 ? .swipeRight : .swipeLeft
    }
}

/// Which action each gesture runs.
public struct ReaderShortcutMap: Equatable, Sendable {
    public var actions: [ReaderShortcutGesture: ReaderShortcutAction]

    public init(actions: [ReaderShortcutGesture: ReaderShortcutAction] = [:]) {
        var all: [ReaderShortcutGesture: ReaderShortcutAction] = [:]
        for gesture in ReaderShortcutGesture.allCases {
            all[gesture] = actions[gesture] ?? gesture.defaultAction
        }
        self.actions = all
    }

    public static let defaults = ReaderShortcutMap()

    public subscript(gesture: ReaderShortcutGesture) -> ReaderShortcutAction {
        get { actions[gesture] ?? gesture.defaultAction }
        set { actions[gesture] = newValue }
    }

    /// The gesture assigned to `action`, for the menu's caption (the first when several).
    public func gesture(for action: ReaderShortcutAction) -> ReaderShortcutGesture? {
        ReaderShortcutGesture.allCases.first { self[$0] == action }
    }

    /// The map from stored raw values; unknown or missing entries keep their defaults.
    public init(rawValues: [String: String]) {
        var actions: [ReaderShortcutGesture: ReaderShortcutAction] = [:]
        for (key, value) in rawValues {
            if let gesture = ReaderShortcutGesture(rawValue: key), let action = ReaderShortcutAction(rawValue: value) {
                actions[gesture] = action
            }
        }
        self.init(actions: actions)
    }

    public var rawValues: [String: String] {
        Dictionary(uniqueKeysWithValues: actions.map { ($0.key.rawValue, $0.value.rawValue) })
    }
}

public extension ReaderTapDecision {
    /// As `dragHidesMenu(distance:menuVisible:)`, with the "Hide controls when scrolling" setting.
    static func dragHidesMenu(distance: Double, menuVisible: Bool, hideWhenScrolling: Bool) -> Bool {
        hideWhenScrolling && dragHidesMenu(distance: distance, menuVisible: menuVisible)
    }
}
