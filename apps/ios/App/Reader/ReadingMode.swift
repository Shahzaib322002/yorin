import Foundation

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
