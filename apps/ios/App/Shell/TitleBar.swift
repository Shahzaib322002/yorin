import SwiftUI

/// How the buttons of a title page's bar draw themselves; `ActionLabel` reads it, so a page's buttons keep their own
/// behaviour and only the look follows the layout.
struct TitleBarContext: Equatable {
    var style: TitleBarStyle
    var iconColor: TitleIconColor
    /// Connected only: the label beside the icon instead of under it.
    var labelBeside = false
}

extension EnvironmentValues {
    @Entry var titleBar: TitleBarContext = .init(style: .tiles, iconColor: .theme)
}

/// The button bar under a title: the layout's buttons in the chosen style. `button` gives the page's own button for
/// an action, or nil when the title has none (no web page, no trailer).
struct TitleActionBar: View {
    let layout: TitlePageLayout
    let available: Set<TitleAction>
    let button: (TitleAction) -> AnyView?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The height of a connected bar and of a compact button.
    static let height: CGFloat = 52

    var body: some View {
        let shown = layout.shownButtons(available: available)
        let buttons = shown.compactMap { action in button(action).map { (action, $0) } }
        if dynamicTypeSize.isAccessibilitySize {
            // Two by two so the captions fit, as tiles.
            GridRowsLayout(columns: 2, spacing: 8) {
                ForEach(buttons, id: \.0) { $0.1 }
            }
            .environment(\.titleBar, TitleBarContext(style: .tiles, iconColor: layout.iconColor))
        } else {
            switch layout.barStyle {
            case .tiles:
                HStack(spacing: 8) { ForEach(buttons, id: \.0) { $0.1 } }
                    .environment(\.titleBar, TitleBarContext(style: .tiles, iconColor: layout.iconColor))
            case .compact:
                HStack(alignment: .top, spacing: 4) { ForEach(buttons, id: \.0) { $0.1 } }
                    .environment(\.titleBar, TitleBarContext(style: .compact, iconColor: layout.iconColor))
            case .connected:
                connected(buttons)
            }
        }
    }

    private func connected(_ buttons: [(TitleAction, AnyView)]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.height / 2, style: .continuous)
        return HStack(spacing: 0) {
            ForEach(Array(buttons.enumerated()), id: \.element.0) { index, pair in
                if index > 0 {
                    Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5, height: 24)
                }
                pair.1
            }
        }
        .frame(height: Self.height)
        .environment(\.titleBar, TitleBarContext(
            style: .connected,
            iconColor: layout.iconColor,
            labelBeside: TitlePageLayout.labelsBeside(count: buttons.count)
        ))
        .liquidGlass(in: shape, fallback: .ultraThinMaterial)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

/// A ⋯ menu entry a page offers: its id (see `TitleMenuItem`) and what it shows.
struct TitleMenuEntry: Identifiable {
    let id: String
    let view: AnyView

    init(_ id: String, @ViewBuilder _ content: () -> some View) {
        self.id = id
        view = AnyView(content())
    }
}

/// The ⋯ menu: first the page's actions that aren't in the bar (so none vanishes: removed from the bar, cut by
/// the style's maximum, or Share with the top right switched off), then its entries as the layout orders and
/// hides them, then "Customize page…", always last.
struct TitleMenu: View {
    let layout: TitlePageLayout
    let entries: [TitleMenuEntry]
    let inBar: [TitleAction]
    /// The menu entry for each bar action the page offers that has no entry of its own in `entries`
    /// (Library, Tracking, WebView, Share, Trailer on pages where they are bar-only).
    var actions: [TitleAction: AnyView] = [:]
    let customize: () -> Void

    var body: some View {
        let byID = Dictionary(entries.map { ($0.id, $0.view) }, uniquingKeysWith: { first, _ in first })
        let ids = layout.menuItems(defaults: entries.map(\.id), inBar: inBar)
        ForEach(TitlePageLayout.pinned(inBar: inBar, topShare: layout.topShare)) { action in
            if let view = actions[action] ?? byID[action.rawValue] {
                view
            }
        }
        ForEach(ids, id: \.self) { id in
            byID[id]
        }
        Divider()
        Button("Customize page\u{2026}", systemImage: "slider.horizontal.3", action: customize)
    }
}

/// The top right: ⋯ with Share next to it in one capsule (the toolbar groups them into one glass pill), the icons in
/// the accent or the text colour.
struct TitleTopRight<Share: View, More: View>: ToolbarContent {
    let layout: TitlePageLayout
    let showShare: Bool
    /// The icons' colour when the layout says Theme, for a mode with its own accent.
    var accent: Color?
    @ViewBuilder let share: () -> Share
    @ViewBuilder let more: () -> More

    var body: some ToolbarContent {
        let tint = layout.iconColor == .white ? Color.primary : accent
        ToolbarItemGroup(placement: .topBarTrailing) {
            if showShare, layout.topShare {
                share().tint(tint)
            }
            more().tint(tint)
        }
    }
}

extension View {
    /// Presents the customization sheet for a kind of page.
    func titlePageEditor(
        _ kind: TitlePageKind,
        isPresented: Binding<Bool>,
        content: @escaping () -> TitlePreviewContent? = { nil }
    ) -> some View {
        sheet(isPresented: isPresented) {
            TitlePageEditorSheet(kind: kind, content: content())
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
    }
}
