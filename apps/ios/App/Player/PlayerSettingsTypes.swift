import MediaCore
import SwiftUI

/// What happens at an opening, ending or recap: nothing, a "Skip …" button, or a skip on its own.
enum SkipMode: Int, CaseIterable, Identifiable {
    case off = 0
    case button = 1
    case auto = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .off: "Off"
        case .button: "Button"
        case .auto: "Auto"
        }
    }
}

/// Streaming over a cellular (or otherwise expensive) connection.
enum CellularPolicy: Int, CaseIterable, Identifiable {
    case ask = 0
    case always = 1
    case never = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .ask: "Ask"
        case .always: "Always"
        case .never: "Never"
        }
    }
}

/// The audio a title starts with: subtitled original, dubbed, or whatever the source lists first.
enum AudioPreference: Int, CaseIterable, Identifiable {
    case original = 0
    case sub = 1
    case dub = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .original: "Original"
        case .sub: "Sub"
        case .dub: "Dub"
        }
    }

    var kind: StreamKind? {
        switch self {
        case .original: nil
        case .sub: .sub
        case .dub: .dub
        }
    }

    init(kind: StreamKind?) {
        switch kind {
        case .sub: self = .sub
        case .dub: self = .dub
        default: self = .original
        }
    }
}

/// The edge drawn around subtitle letters.
enum SubtitleEdge: Int, CaseIterable, Identifiable {
    case none = 0
    case soft = 1
    case outline = 2
    case shadow = 3

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .none: "None"
        case .soft: "Soft"
        case .outline: "Outline"
        case .shadow: "Shadow"
        }
    }
}

enum SubtitleWeight: Int, CaseIterable, Identifiable {
    case regular = 0
    case medium = 1
    case semibold = 2
    case bold = 3
    case heavy = 4

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .regular: "Regular"
        case .medium: "Medium"
        case .semibold: "Semibold"
        case .bold: "Bold"
        case .heavy: "Heavy"
        }
    }

    var font: Font.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }
}

/// Subtitle text colours offered in the style sheet.
enum SubtitleColor: Int, CaseIterable, Identifiable {
    case white = 0
    case yellow = 1
    case cyan = 2
    case green = 3
    case pink = 4
    case gray = 5

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .white: "White"
        case .yellow: "Yellow"
        case .cyan: "Cyan"
        case .green: "Green"
        case .pink: "Pink"
        case .gray: "Gray"
        }
    }

    var color: Color {
        switch self {
        case .white: .white
        case .yellow: Color(red: 1, green: 0.92, blue: 0.3)
        case .cyan: Color(red: 0.45, green: 0.92, blue: 1)
        case .green: Color(red: 0.55, green: 1, blue: 0.55)
        case .pink: Color(red: 1, green: 0.6, blue: 0.85)
        case .gray: Color(white: 0.8)
        }
    }
}

/// Everything the subtitle renderer needs from the settings, so the overlay and the style preview draw alike.
struct SubtitleStyle: Equatable {
    var size: Double = 20
    var weight: SubtitleWeight = .semibold
    var color: SubtitleColor = .white
    /// 0 (no box) … 1 (solid black box).
    var backgroundOpacity: Double = 0
    var edge: SubtitleEdge = .outline
    /// Distance of the bottom lines from the bottom edge, as a fraction of the height (0 … 0.4).
    var verticalOffset: Double = 0.04
}
