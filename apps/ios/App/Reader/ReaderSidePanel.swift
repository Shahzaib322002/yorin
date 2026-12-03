import MangaData
import SwiftUI
import UIKit

/// The iPad reader's side panel sizes: dragged between 260 and 420 points, leaving the pages at
/// least 55% of the width; too narrow a window (Split View, Slide Over) has no panel.
enum ReaderPanelLayout {
    static let minWidth: CGFloat = 260
    static let maxWidth: CGFloat = 420
    static let defaultWidth: CGFloat = 320
    /// The pages keep at least this share of the reader's width.
    static let minPagesFraction: CGFloat = 0.55

    /// The widest the panel may be in a reader `total` points wide.
    static func widest(total: CGFloat) -> CGFloat {
        min(maxWidth, (total * (1 - minPagesFraction)).rounded(.down))
    }

    /// Whether a panel fits beside the pages at all.
    static func fits(total: CGFloat) -> Bool {
        widest(total: total) >= minWidth
    }

    /// `proposed` kept within the limits for a reader `total` points wide.
    static func clampedWidth(_ proposed: CGFloat, total: CGFloat) -> CGFloat {
        min(max(proposed.rounded(), minWidth), max(widest(total: total), minWidth))
    }

    /// Whether the panel shows: the setting is on, on an iPad, open, and there is room.
    static func shows(enabled: Bool, pad: Bool, open: Bool, total: CGFloat) -> Bool {
        enabled && pad && open && fits(total: total)
    }

    /// Whether the panel's toggle button is offered.
    static func available(enabled: Bool, pad: Bool, total: CGFloat) -> Bool {
        enabled && pad && fits(total: total)
    }

    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
}

/// The iPad reader's side panel: the quick settings (display, filters, auto-scroll, sleep timer)
/// and the chapter list, beside the pages instead of over them.
struct ReaderSidePanel: View {
    let model: ReaderModel
    let autoScroll: ReaderAutoScroll
    let sleepTimer: ReaderSleepTimer
    let showAll: () -> Void
    let open: (ChapterRecord) -> Void
    let close: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case controls = "Controls"
        case chapters = "Chapters"

        var id: String {
            rawValue
        }
    }

    @State private var tab = Tab.controls
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Panel", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                ReaderControl(systemImage: "sidebar.trailing", label: "Hide panel", action: close)
                    .scaleEffect(0.85)
                    .frame(width: 36, height: 36)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .environment(\.colorScheme, .dark)
            switch tab {
            case .controls:
                ReaderQuickSettings(
                    model: model,
                    autoScroll: autoScroll,
                    sleepTimer: sleepTimer,
                    embedded: true,
                    showAll: showAll,
                    close: close
                )
            case .chapters:
                ReaderChapterList(model: model, open: open)
            }
        }
        .tint(palette.primary)
        .background(Color(white: 0.09).ignoresSafeArea())
        .accessibilityIdentifier("reader-side-panel")
    }
}

/// The line between the pages and the side panel, dragged to resize the panel.
struct ReaderPanelDivider: View {
    let width: CGFloat
    let total: CGFloat
    let resize: (CGFloat) -> Void
    let commit: () -> Void

    @State private var start: CGFloat?

    var body: some View {
        ZStack {
            Color(white: 0.09)
            Rectangle().fill(.white.opacity(0.12)).frame(width: 1)
            Capsule()
                .fill(.white.opacity(start == nil ? 0.35 : 0.7))
                .frame(width: 4, height: 44)
        }
        .frame(width: 12)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .hoverEffect(.highlight)
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let base = start ?? width
                    start = base
                    // Dragging left widens the panel on the right.
                    resize(ReaderPanelLayout.clampedWidth(base - drag.translation.width, total: total))
                }
                .onEnded { _ in
                    start = nil
                    commit()
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Panel width")
        .accessibilityValue("\(Int(width)) points")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = direction == .increment ? 20 : -20
            resize(ReaderPanelLayout.clampedWidth(width + step, total: total))
            commit()
        }
    }
}
