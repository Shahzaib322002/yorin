import Foundation

/// How the video fills the screen. Pinch zoom works on top of it.
enum VideoFit: Int, CaseIterable, Identifiable {
    case fit = 0
    case fill = 1
    case stretch = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .stretch: "Stretch"
        }
    }

    var systemImage: String {
        switch self {
        case .fit: "rectangle.arrowtriangle.2.inward"
        case .fill: "rectangle.arrowtriangle.2.outward"
        case .stretch: "arrow.left.and.right.square"
        }
    }

    var next: VideoFit {
        VideoFit(rawValue: (rawValue + 1) % Self.allCases.count) ?? .fit
    }
}
