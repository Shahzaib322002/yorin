import SwiftUI

/// VoiceOver text built from an item's parts, so every screen says them the same way.
enum AccessibilityText {
    /// Joins the non-empty parts with commas: `["Berserk", "12 unread", nil]` → "Berserk, 12 unread".
    static func join(_ parts: [String?]) -> String {
        parts.compactMap { part in
            guard let part = part?.trimmingCharacters(in: .whitespaces), !part.isEmpty else { return nil }
            return part
        }
        .joined(separator: ", ")
    }

    /// "1 chapter" / "3 chapters".
    static func count(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(count) \(count == 1 ? singular : plural ?? singular + "s")"
    }

    /// A cover card: "Berserk, 12 unread, downloaded, in library".
    static func cover(
        title: String,
        unread: Int = 0,
        showUnread: Bool = true,
        downloaded: Int = 0,
        downloadedMark: Bool = false,
        local: Bool = false,
        inLibrary: Bool = false
    ) -> String {
        join([
            title,
            showUnread && unread > 0 ? "\(unread) unread" : nil,
            downloaded > 0 ? "\(downloaded) downloaded" : downloadedMark ? "downloaded" : nil,
            local ? "local" : nil,
            inLibrary ? "in library" : nil,
        ])
    }

    /// A chapter row: "Chapter 12, unread, bookmarked, 3 pages left, 12 Mar 2024, downloaded".
    /// Read state is said out loud, as the row only shows it by dimming.
    static func chapter(
        title: String,
        read: Bool,
        bookmarked: Bool,
        details: [String] = [],
        download: DownloadIndicator = .none
    ) -> String {
        join([title, read ? "read" : "unread", bookmarked ? "bookmarked" : nil] + details + [download.spoken])
    }
}

extension DownloadIndicator {
    /// The download state as VoiceOver says it, nil when not downloaded.
    var spoken: String? {
        switch self {
        case .none: nil
        case .queued: "download queued"
        case .failed: "download failed"
        case .downloaded: "downloaded"
        case let .downloading(fraction): "downloading, \(Int((fraction * 100).rounded())) percent"
        }
    }

    /// What the download button does in this state, as an action name.
    var actionTitle: String {
        switch self {
        case .none, .failed: "Download"
        case .queued, .downloading: "Cancel download"
        case .downloaded: "Delete download"
        }
    }
}

// MARK: Motion

/// The app's motion vocabulary; every animation goes through Reduce Motion.
enum Motion {
    /// List changes: read state, removal, reordering.
    static let list = Animation.snappy(duration: 0.3)
    /// Things that should feel a little alive: toasts, badges, the finished checkmark.
    static let bouncy = Animation.spring(duration: 0.45, bounce: 0.35)

    /// `animation`, or a short fade with Reduce Motion on.
    static func gated(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : animation
    }

    /// `withAnimation` that respects Reduce Motion (read from UIKit, as actions have no
    /// environment).
    @MainActor
    static func animate<Result>(_ animation: Animation = list, _ body: () throws -> Result) rethrows -> Result {
        try withAnimation(gated(animation, reduceMotion: UIAccessibility.isReduceMotionEnabled), body)
    }
}

private struct MotionAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.gated(animation, reduceMotion: reduceMotion), value: value)
    }
}

/// Numbers that roll when they change; a plain swap with Reduce Motion on.
private struct NumericTransition: ViewModifier {
    let value: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText(value: value))
            .animation(reduceMotion ? nil : .snappy, value: value)
    }
}

/// A toast's entrance: slides from `edge` and fades, or only fades with Reduce Motion on.
private struct ToastTransition: ViewModifier {
    let edge: Edge

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity))
    }
}

extension View {
    /// `.animation(_:value:)` that falls back to a short fade with Reduce Motion on.
    func motionAnimation(_ animation: Animation = Motion.list, value: some Equatable) -> some View {
        modifier(MotionAnimation(animation: animation, value: value))
    }

    /// Rolls the digits of a count when it changes (unread badges, summaries).
    func numericTransition(_ value: Int) -> some View {
        modifier(NumericTransition(value: Double(value)))
    }

    /// The transition for toasts and snackbars sliding in from `edge`.
    func toastTransition(edge: Edge = .bottom) -> some View {
        modifier(ToastTransition(edge: edge))
    }
}

// MARK: Dynamic Type

/// A horizontal row that becomes a leading-aligned column at accessibility text sizes, so
/// labels wrap instead of being squeezed.
struct AdaptiveStack<Content: View>: View {
    var horizontalAlignment: HorizontalAlignment = .leading
    var verticalAlignment: VerticalAlignment = .center
    var spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: horizontalAlignment, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: verticalAlignment, spacing: spacing))
        layout(content)
    }
}

extension View {
    /// One line normally; wraps freely at accessibility text sizes rather than truncating.
    func adaptiveLineLimit(_ limit: Int = 1) -> some View {
        modifier(AdaptiveLineLimit(limit: limit))
    }
}

private struct AdaptiveLineLimit: ViewModifier {
    let limit: Int

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : limit)
    }
}

// MARK: Transparency

extension View {
    /// A frosted background, or `solid` with Reduce Transparency on.
    func glassBackground(
        _ material: Material = .regularMaterial,
        solid: Color = Color(uiColor: .secondarySystemBackground),
        in shape: some InsettableShape
    ) -> some View {
        modifier(GlassBackground(material: material, solid: solid, shape: shape))
    }
}

extension View {
    /// Liquid Glass on iOS 26 (`glassEffect`, like the toolbar's pills), the frosted `glassBackground` before, and a
    /// solid fill with Reduce Transparency on.
    func liquidGlass(
        in shape: some InsettableShape,
        tint: Color? = nil,
        interactive: Bool = false,
        fallback: Material = .thinMaterial
    ) -> some View {
        modifier(LiquidGlass(shape: shape, tint: tint, interactive: interactive, fallback: fallback))
    }
}

private struct LiquidGlass<Fill: InsettableShape>: ViewModifier {
    let shape: Fill
    let tint: Color?
    let interactive: Bool
    let fallback: Material

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(Self.glass(tint: tint, interactive: interactive), in: shape)
        } else {
            content.glassBackground(fallback, in: shape)
        }
    }

    @available(iOS 26.0, *)
    private static func glass(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        return interactive ? glass.interactive() : glass
    }
}

private struct GlassBackground<Fill: InsettableShape>: ViewModifier {
    let material: Material
    let solid: Color
    let shape: Fill

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(solid, in: shape)
        } else {
            content.background(material, in: shape)
        }
    }
}

/// Equal-width columns filled row by row; each row as tall as its tallest cell. For button rows
/// that wrap into a grid at accessibility text sizes.
struct GridRowsLayout: Layout {
    var columns: Int
    var spacing: CGFloat = 8

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    private func rows(_ subviews: Subviews) -> [Subviews.SubSequence] {
        stride(from: 0, to: subviews.count, by: max(columns, 1)).map {
            subviews[$0 ..< min($0 + max(columns, 1), subviews.count)]
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let cell = ProposedViewSize(width: columnWidth(width), height: nil)
        let heights = rows(subviews).map { row in row.map { $0.sizeThatFits(cell).height }.max() ?? 0 }
        let total = heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0))
        return CGSize(width: width, height: total)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let width = columnWidth(bounds.width)
        var y = bounds.minY
        for row in rows(subviews) {
            let cell = ProposedViewSize(width: width, height: nil)
            let height = row.map { $0.sizeThatFits(cell).height }.max() ?? 0
            for (index, subview) in row.enumerated() {
                let x = bounds.minX + CGFloat(index) * (width + spacing)
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
            }
            y += height + spacing
        }
    }
}
